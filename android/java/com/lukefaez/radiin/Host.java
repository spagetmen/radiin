package com.lukefaez.radiin;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.content.res.Configuration;
import android.net.Uri;
import android.os.BatteryManager;
import android.provider.Settings;
import android.util.AtomicFile;
import android.util.Log;
import android.view.inputmethod.InputMethodInfo;
import android.view.inputmethod.InputMethodManager;
import android.widget.Toast;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** Every host op Lisp can call, on one switch. Policy belongs in lisp/. */
final class Host {
    private static final Map<Integer, Runnable> timers = new HashMap<>();
    private static final String CHANNEL = "lisp";

    private Host() {}

    static Map<String, Object> screenInfo(boolean withDevices) {
        Configuration c = App.get().getResources().getConfiguration();
        Map<String, Object> info = Wire.of(
                "width", c.screenWidthDp,
                "height", c.screenHeightDp,
                "landscape", c.orientation == Configuration.ORIENTATION_LANDSCAPE);
        if (withDevices) info.put("devices", Pads.describe());
        return info;
    }

    private static Object arg(List<Object> a, int i) {
        return i < a.size() ? a.get(i) : null;
    }

    static Object call(List<Object> a) throws Exception {
        String op = Wire.show(arg(a, 0));
        Object x = arg(a, 1), y = arg(a, 2), z = arg(a, 3);
        App app = App.get();
        RadiinIme ime = RadiinIme.live;

        switch (op) {
            // text and keys
            case "commit": return ime != null && ime.commit(Wire.show(x));
            case "key": return ime != null && ime.key(Wire.show(x), Wire.list(y));
            case "char-key": return ime != null && ime.charKey(Wire.show(x), Wire.list(y));
            case "edit-action": return ime != null && ime.editAction(Wire.show(x));

            // the keyboard itself
            case "show-self":
                // Posted: showing calls straight back into the IME lifecycle.
                Vm.MAIN.post(() -> {
                    if (RadiinIme.live != null) RadiinIme.live.showSelf();
                });
                return null;
            case "switch-ime":
                if (ime != null) ime.switchAway();
                else app.getSystemService(InputMethodManager.class).showInputMethodPicker();
                return null;
            case "pick-ime":
                app.getSystemService(InputMethodManager.class).showInputMethodPicker();
                return null;

            // surfaces
            case "surface": Surfaces.show(Wire.show(x), Wire.map(y), z); return null;
            case "surface-close": Surfaces.close(Wire.show(x)); return null;
            case "pane-visible": return Surfaces.paneVisible();
            case "pane-front": Surfaces.front(Wire.show(x)); return null;

            // time and feel
            case "timer": timer(Wire.integer(x, 0), (long) Math.ceil(Wire.num(y, 0))); return null;
            case "timer-cancel": cancelTimer(Wire.integer(x, 0)); return null;
            case "rumble":
                Pads.rumble(Wire.integer(x, 20), Wire.num(y, 0.5), Wire.show(z), Wire.bool(arg(a, 4)));
                return null;

            // android
            case "toast":
                Toast.makeText(app, Wire.show(x), Wire.bool(y) ? Toast.LENGTH_LONG : Toast.LENGTH_SHORT).show();
                return null;
            case "notify": return notify(Wire.map(x));
            case "notify-cancel":
                app.getSystemService(NotificationManager.class).cancel(Wire.integer(x, 1));
                return null;
            case "clip-get": return clipboard();
            case "clip-set":
                app.getSystemService(ClipboardManager.class).setPrimaryClip(ClipData.newPlainText("Radiin", Wire.show(x)));
                return null;
            case "intent": startIntent(Wire.map(x)); return null;
            case "launch": launch(Wire.show(x)); return null;
            case "apps": return apps();
            case "pick-file":
                relay("pick", new Intent()
                        .putExtra(RelayActivity.CALLBACK, Wire.integer(x, 0))
                        .putExtra(RelayActivity.SAVE, Wire.str(Wire.map(y).get("save")))
                        .putExtra(RelayActivity.TYPE, Wire.show(Wire.map(y).get("type"))));
                return null;
            case "read-uri": return readUri(Wire.show(x));
            case "write-uri": writeUri(Wire.show(x), Wire.show(y)); return null;
            case "permission":
                relay("permission", new Intent().putExtra(RelayActivity.TARGET, Wire.show(x)));
                return null;
            case "can-overlay": return Settings.canDrawOverlays(app);
            case "global": return SystemActions.run(Wire.show(x));
            case "battery":
                return app.getSystemService(BatteryManager.class).getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY);
            case "status": return status();

            // private files
            case "read": return readPrivate(Wire.show(x));
            case "write": writePrivate(Wire.show(x), Wire.show(y)); return null;
            case "log": Log.w(Vm.TAG, Wire.show(x)); return null;

            // reflection
            case "java-context": return Reflect.wrap(app);
            case "java-ime": return Reflect.wrap(ime);
            case "java-class": return Reflect.classHandle(Wire.show(x));
            case "java-new": return Reflect.create(Wire.show(x), Wire.list(y));
            case "java-call": return Reflect.call(x, Wire.show(y), Wire.list(z));
            case "java-get": return Reflect.field(x, Wire.show(y));
            case "java-proxy": return Reflect.proxy(Wire.show(x), Wire.integer(y, 0));
            case "java-release": Reflect.release(x); return null;

            default: throw new IllegalArgumentException("unknown host op " + op);
        }
    }

    private static void timer(int id, long ms) {
        cancelTimer(id);
        Runnable fire = () -> {
            timers.remove(id);
            Vm.send("timer", id);
        };
        timers.put(id, fire);
        Vm.MAIN.postDelayed(fire, Math.max(0, ms));
    }

    private static void cancelTimer(int id) {
        Runnable pending = timers.remove(id);
        if (pending != null) Vm.MAIN.removeCallbacks(pending);
    }

    private static void relay(String op, Intent extras) {
        App.get().startActivity(new Intent(App.get(), RelayActivity.class)
                .putExtras(extras)
                .putExtra(RelayActivity.OP, op)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_MULTIPLE_TASK));
    }

    private static PendingIntent tap(int id, int slot, Object target) {
        Intent intent = new Intent(App.get(), RelayActivity.class)
                .setData(Uri.parse("radiin://tap/" + id + "/" + slot))
                .putExtra(RelayActivity.OP, "tap")
                .putExtra(RelayActivity.TARGET, Wire.show(target))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        return PendingIntent.getActivity(App.get(), 0, intent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }

    private static boolean notify(Map<String, Object> spec) {
        App app = App.get();
        NotificationManager nm = app.getSystemService(NotificationManager.class);
        if (!nm.areNotificationsEnabled()) throw new SecurityException("notification permission has not been granted");
        nm.createNotificationChannel(new NotificationChannel(CHANNEL, "From your Lisp", NotificationManager.IMPORTANCE_DEFAULT));

        int id = Wire.integer(spec.get("id"), 1);
        Notification.Builder b = new Notification.Builder(app, CHANNEL)
                .setSmallIcon(R.drawable.ic_status)
                .setContentTitle(Wire.show(spec.get("title")))
                .setContentText(Wire.show(spec.get("text")))
                .setAutoCancel(true);
        if (spec.get("tap") != null) b.setContentIntent(tap(id, 0, spec.get("tap")));
        int slot = 1;
        for (Object raw : Wire.list(spec.get("actions"))) {
            List<Object> action = Wire.list(raw);
            if (action.size() < 2) continue;
            b.addAction(new Notification.Action.Builder(null, Wire.show(action.get(0)), tap(id, slot++, action.get(1))).build());
        }
        nm.notify(id, b.build());
        return true;
    }

    private static String clipboard() {
        ClipData clip = App.get().getSystemService(ClipboardManager.class).getPrimaryClip();
        if (clip == null || clip.getItemCount() == 0) return null;
        CharSequence text = clip.getItemAt(0).coerceToText(App.get());
        return text == null ? null : text.toString();
    }

    private static void startIntent(Map<String, Object> spec) {
        App app = App.get();
        Intent intent = new Intent();
        String action = Wire.str(spec.get("action")), data = Wire.str(spec.get("data")), type = Wire.str(spec.get("type"));
        String pkg = Wire.str(spec.get("package")), cls = Wire.str(spec.get("class"));
        if (action != null) intent.setAction(action);
        if (data != null && type != null) intent.setDataAndType(Uri.parse(data), type);
        else if (data != null) intent.setData(Uri.parse(data));
        else if (type != null) intent.setType(type);
        if (pkg != null && cls != null) intent.setClassName(pkg, cls);
        else if (pkg != null) intent.setPackage(pkg);
        for (Object category : Wire.list(spec.get("categories"))) intent.addCategory(Wire.show(category));
        for (Map.Entry<String, Object> extra : Wire.map(spec.get("extras")).entrySet()) {
            Object v = extra.getValue();
            if (v instanceof Boolean) {
                intent.putExtra(extra.getKey(), (Boolean) v);
            } else if (v instanceof Double) {
                double d = (Double) v;
                if (d == Math.rint(d) && Math.abs(d) <= Integer.MAX_VALUE) intent.putExtra(extra.getKey(), (int) d);
                else intent.putExtra(extra.getKey(), d);
            } else if (v != null) {
                intent.putExtra(extra.getKey(), Wire.show(v));
            }
        }
        switch (Wire.show(spec.get("kind"))) {
            case "service": app.startService(intent); return;
            case "broadcast": app.sendBroadcast(intent); return;
            default:
                if (Wire.bool(spec.get("chooser"))) intent = Intent.createChooser(intent, null);
                app.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
        }
    }

    private static void launch(String pkg) {
        Intent intent = App.get().getPackageManager().getLaunchIntentForPackage(pkg);
        if (intent == null) throw new IllegalArgumentException("cannot launch " + pkg);
        App.get().startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
    }

    private static List<Object> apps() {
        PackageManager pm = App.get().getPackageManager();
        List<ResolveInfo> found = pm.queryIntentActivities(
                new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0);
        List<Map<String, Object>> rows = new ArrayList<>();
        for (ResolveInfo r : found)
            rows.add(Wire.of("label", r.loadLabel(pm).toString(), "package", r.activityInfo.packageName));
        rows.sort((p, q) -> Wire.show(p.get("label")).compareToIgnoreCase(Wire.show(q.get("label"))));
        return new ArrayList<>(rows);
    }

    private static Uri contentUri(String s) {
        Uri uri = Uri.parse(s);
        // file:// would be a side door into this app's own private storage.
        if (!"content".equals(uri.getScheme())) throw new IllegalArgumentException("expected a content:// uri");
        return uri;
    }

    private static String readUri(String s) throws IOException {
        try (InputStream in = App.get().getContentResolver().openInputStream(contentUri(s))) {
            if (in == null) throw new IOException("cannot open " + s);
            return new String(Vm.readAll(in), StandardCharsets.UTF_8);
        }
    }

    private static void writeUri(String s, String text) throws IOException {
        try (OutputStream out = App.get().getContentResolver().openOutputStream(contentUri(s), "wt")) {
            if (out == null) throw new IOException("cannot open " + s);
            out.write(text.getBytes(StandardCharsets.UTF_8));
        }
    }

    private static AtomicFile privateFile(String name) {
        if (!name.matches("[A-Za-z0-9_][A-Za-z0-9._-]{0,63}"))
            throw new IllegalArgumentException("file names are plain names, without folders");
        File dir = new File(App.get().getFilesDir(), "user");
        if (!dir.isDirectory() && !dir.mkdirs()) throw new IllegalStateException("cannot create the user folder");
        return new AtomicFile(new File(dir, name));
    }

    private static String readPrivate(String name) throws IOException {
        try (InputStream in = privateFile(name).openRead()) {
            return new String(Vm.readAll(in), StandardCharsets.UTF_8);
        } catch (java.io.FileNotFoundException e) {
            return null;
        }
    }

    private static void writePrivate(String name, String text) throws IOException {
        AtomicFile file = privateFile(name);
        FileOutputStream out = file.startWrite();
        try {
            out.write(text.getBytes(StandardCharsets.UTF_8));
            file.finishWrite(out);
        } catch (IOException e) {
            file.failWrite(out);
            throw e;
        }
    }

    private static Map<String, Object> status() {
        App app = App.get();
        boolean enabled = false;
        for (InputMethodInfo info : app.getSystemService(InputMethodManager.class).getEnabledInputMethodList())
            if (info.getPackageName().equals(app.getPackageName())) enabled = true;
        String current = Settings.Secure.getString(app.getContentResolver(), Settings.Secure.DEFAULT_INPUT_METHOD);
        boolean notifications = app.getSystemService(NotificationManager.class).areNotificationsEnabled();
        return Wire.of(
                "package", app.getPackageName(),
                "enabled", enabled,
                "selected", current != null && current.startsWith(app.getPackageName() + "/"),
                "overlay", Settings.canDrawOverlays(app),
                "notifications", notifications,
                "accessibility", SystemActions.live != null);
    }
}
