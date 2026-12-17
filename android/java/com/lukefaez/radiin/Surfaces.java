package com.lukefaez.radiin;

import android.content.Intent;
import android.graphics.PixelFormat;
import android.provider.Settings;
import android.view.Gravity;
import android.view.WindowManager;
import android.widget.FrameLayout;

import java.util.HashMap;
import java.util.Map;

/** Where Lisp trees end up: the IME window, pane activities, floating overlays. */
final class Surfaces {
    static final class Content {
        final Map<String, Object> spec;
        final Object tree;

        Content(Map<String, Object> spec, Object tree) {
            this.spec = spec;
            this.tree = tree;
        }
    }

    private static final String PANE = "pane:";

    static Content ime;
    static final Map<String, Content> panes = new HashMap<>();
    private static final Map<String, FrameLayout> overlays = new HashMap<>();

    private Surfaces() {}

    static void show(String id, Map<String, Object> spec, Object tree) {
        Content content = new Content(spec, tree);
        switch (Wire.show(spec.get("kind"))) {
            case "ime":
                ime = content;
                if (RadiinIme.live != null) RadiinIme.live.render();
                break;
            case "pane": {
                String name = id.startsWith(PANE) ? id.substring(PANE.length()) : id;
                panes.put(name, content);
                PaneActivity open = PaneActivity.open.get(name);
                if (open != null) open.render();
                break;
            }
            case "overlay":
                overlay(id, content);
                break;
            default:
                throw new IllegalArgumentException("surface :kind is :ime, :pane or :overlay");
        }
    }

    static boolean paneVisible() {
        for (PaneActivity pane : PaneActivity.open.values()) if (pane.inFront) return true;
        return false;
    }

    static void front(String name) {
        PaneActivity open = PaneActivity.open.get(name);
        if (open != null && open.inFront) return;
        App.get().startActivity(new Intent(App.get(), PaneActivity.class)
                .putExtra(PaneActivity.EXTRA_PANE, name)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
    }

    static void close(String id) {
        if (id.startsWith(PANE)) {
            String name = id.substring(PANE.length());
            panes.remove(name);
            PaneActivity open = PaneActivity.open.get(name);
            if (open != null) open.finish();
            return;
        }
        FrameLayout root = overlays.remove(id);
        if (root != null) App.get().getSystemService(WindowManager.class).removeView(root);
    }

    private static void overlay(String id, Content content) {
        App app = App.get();
        if (!Settings.canDrawOverlays(app)) throw new SecurityException("overlay permission has not been granted");

        FrameLayout root = overlays.get(id);
        boolean fresh = root == null;
        if (fresh) root = new FrameLayout(app);
        Views.render(root, content.tree);

        boolean touch = Wire.bool(content.spec.get("touch"));
        int flags = WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
                | (touch ? WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL
                         : WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE);
        int width = Math.min(app.getResources().getDisplayMetrics().widthPixels - Views.dp(app, 32), Views.dp(app, 420));
        WindowManager.LayoutParams lp = new WindowManager.LayoutParams(width,
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY, flags, PixelFormat.TRANSLUCENT);
        String gravity = Wire.show(content.spec.get("gravity"));
        lp.gravity = Gravity.CENTER_HORIZONTAL
                | (gravity.equals("top") ? Gravity.TOP : gravity.equals("bottom") ? Gravity.BOTTOM : Gravity.CENTER_VERTICAL);
        // Android blocks touches passing through anything more opaque than this.
        if (!touch) lp.alpha = 0.8f;

        WindowManager wm = app.getSystemService(WindowManager.class);
        if (fresh) {
            wm.addView(root, lp);
            overlays.put(id, root);
        } else {
            wm.updateViewLayout(root, lp);
        }
    }
}
