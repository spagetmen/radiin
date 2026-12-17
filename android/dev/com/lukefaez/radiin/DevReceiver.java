package com.lukefaez.radiin;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.util.Base64;
import android.view.KeyEvent;
import android.view.Window;

import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.IdentityHashMap;
import java.util.List;
import java.util.Set;

/**
 * A REPL over adb, compiled only into `build.sh --dev` builds and guarded by
 * android.permission.DUMP, which adb shell holds and ordinary apps do not.
 */
public final class DevReceiver extends BroadcastReceiver {
    private static final List<String> keys = new ArrayList<>();
    private static final Set<Window.Callback> taps = Collections.newSetFromMap(new IdentityHashMap<>());

    /** Record every key that gets past the IME to the app: what Termux would be handed. */
    private static String startKeyLog() {
        keys.clear();
        for (PaneActivity pane : PaneActivity.open.values()) {
            Window window = pane.getWindow();
            Window.Callback app = window.getCallback();
            if (taps.contains(app)) continue;
            Window.Callback tap = (Window.Callback) Proxy.newProxyInstance(Window.Callback.class.getClassLoader(),
                    new Class<?>[] {Window.Callback.class}, (self, method, args) -> {
                        if (method.getName().equals("dispatchKeyEvent")) {
                            KeyEvent e = (KeyEvent) args[0];
                            if (e.getAction() == KeyEvent.ACTION_DOWN)
                                keys.add(KeyEvent.keyCodeToString(e.getKeyCode()).replace("KEYCODE_", "")
                                        + ((e.getFlags() & KeyEvent.FLAG_FALLBACK) != 0 ? "~" : "")
                                        + (e.isShiftPressed() ? "+S" : ""));
                        }
                        // Set membership hashes by identity; everything else is the activity's.
                        return method.invoke(app, args);
                    });
            taps.add(tap);
            window.setCallback(tap);
        }
        return "ok";
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent.hasExtra("orientation")) {
            for (PaneActivity pane : PaneActivity.open.values())
                pane.setRequestedOrientation(intent.getIntExtra("orientation", -1));
            return;
        }
        String keylog = intent.getStringExtra("keylog");
        if (keylog != null) {
            setResultData(keylog.equals("start") ? startKeyLog() : String.join(",", keys));
            return;
        }
        String encoded = intent.getStringExtra("b64");
        if (encoded == null) return;
        String source = new String(Base64.decode(encoded, Base64.DEFAULT), StandardCharsets.UTF_8);
        setResultData(String.valueOf(Vm.send("eval", source)));
    }
}
