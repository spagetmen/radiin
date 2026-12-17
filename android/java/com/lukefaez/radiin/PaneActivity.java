package com.lukefaez.radiin;

import android.app.Activity;
import android.content.res.Configuration;
import android.os.Bundle;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.widget.FrameLayout;

import java.util.HashMap;
import java.util.Map;

/** A full-screen pane whose whole content comes from Lisp. Not exported. */
public class PaneActivity extends Activity {
    static final String EXTRA_PANE = "pane";
    static final Map<String, PaneActivity> open = new HashMap<>();

    boolean inFront;
    private String name;
    private FrameLayout root;

    String paneName() {
        String extra = getIntent().getStringExtra(EXTRA_PANE);
        return extra == null ? "settings" : extra;
    }

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        name = paneName();
        root = new FrameLayout(this);
        root.setBackgroundColor(0xff0f1216);
        root.setFocusableInTouchMode(true); // so the first EditText doesn't summon the keyboard
        getWindow().getDecorView().setImportantForAutofill(
                android.view.View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        root.setOnApplyWindowInsetsListener((v, insets) -> {
            android.graphics.Insets i = insets.getInsets(WindowInsets.Type.systemBars()
                    | WindowInsets.Type.displayCutout() | WindowInsets.Type.ime());
            v.setPadding(i.left, i.top, i.right, i.bottom);
            return WindowInsets.CONSUMED;
        });
        setContentView(root);
        // Binding and calibrating are done with thumbs off the screen.
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);

        PaneActivity previous = open.put(name, this);
        if (previous != null && previous != this) previous.finish();
        Vm.send("pane-open", name);
        render();
    }

    void render() {
        if (Vm.bootError != null) {
            android.widget.TextView error = new android.widget.TextView(this);
            error.setText("Radiin stopped:\n" + Vm.bootError);
            error.setTextColor(0xffe6eaf0);
            android.widget.Button repair = new android.widget.Button(this);
            repair.setText("Restart without init.janet");
            repair.setOnClickListener(v -> Vm.restartWithoutInit(this));
            android.widget.LinearLayout column = new android.widget.LinearLayout(this);
            column.setOrientation(android.widget.LinearLayout.VERTICAL);
            column.addView(repair);
            column.addView(error);
            root.removeAllViews();
            root.addView(column);
            return;
        }
        Surfaces.Content content = Surfaces.panes.get(name);
        if (content == null) return;
        Object title = content.spec.get("title");
        if (title != null) setTitle(Wire.show(title));
        Views.render(root, content.tree);
    }

    @Override
    protected void onResume() {
        super.onResume();
        inFront = true;
        Vm.send("pane-open", name); // permissions may have changed while away
    }

    @Override
    protected void onPause() {
        inFront = false;
        Vm.send("pane-hidden", name);
        super.onPause();
    }

    @Override
    protected void onDestroy() {
        if (open.get(name) == this) {
            open.remove(name);
            Vm.send("pane-closed", name);
        }
        super.onDestroy();
    }

    @Override
    public void onConfigurationChanged(Configuration config) {
        super.onConfigurationChanged(config);
        Vm.send("screen", Host.screenInfo(false));
    }

    // Until Radiin is the active keyboard, wizards still need the controller.
    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        if (RadiinIme.live == null && Boolean.TRUE.equals(Pads.key(event))) return true;
        return super.dispatchKeyEvent(event);
    }

    @Override
    public boolean dispatchGenericMotionEvent(MotionEvent event) {
        if (RadiinIme.live == null && Boolean.TRUE.equals(Pads.motion(event))) return true;
        return super.dispatchGenericMotionEvent(event);
    }
}
