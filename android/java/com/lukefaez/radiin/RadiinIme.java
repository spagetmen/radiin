package com.lukefaez.radiin;

import android.content.res.Configuration;
import android.graphics.Rect;
import android.graphics.Region;
import android.inputmethodservice.InputMethodService;
import android.os.SystemClock;
import android.text.InputType;
import android.view.InputDevice;
import android.view.KeyCharacterMap;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputConnection;
import android.view.inputmethod.InputMethodManager;
import android.widget.Button;
import android.widget.FrameLayout;

import java.util.List;
import java.util.Locale;

/**
 * The input method. Android offers every key and joystick event to the active
 * IME before the app sees it, so this needs neither root nor accessibility.
 */
public final class RadiinIme extends InputMethodService {
    static RadiinIme live;

    private FrameLayout root;
    private boolean floating;
    private boolean solid;
    private boolean selfShown;
    private boolean viewStarted;
    private EditorInfo editor;
    private Boolean reportedActive, reportedSecure;

    @Override
    public void onCreate() {
        super.onCreate();
        live = this;
        Vm.send("ime", true);
    }

    @Override
    public void onDestroy() {
        if (live == this) {
            live = null;
            Vm.send("ime", false);
        }
        super.onDestroy();
    }

    // ---- window

    @Override
    public View onCreateInputView() {
        root = new FrameLayout(this);
        root.setLayoutParams(new ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        root.setOnApplyWindowInsetsListener((v, insets) -> {
            android.graphics.Insets bars = insets.getInsets(
                    WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
            if (v.getPaddingLeft() != bars.left || v.getPaddingRight() != bars.right
                    || v.getPaddingBottom() != bars.bottom) {
                v.setPadding(bars.left, 0, bars.right, bars.bottom);
                // Insets can land after the window was sized; without another pass the
                // padding eats the bottom row, which holds the keyboard-switch button.
                v.post(v::requestLayout);
            }
            return insets;
        });
        render();
        return root;
    }

    void render() {
        if (root == null) return;
        Surfaces.Content content = Surfaces.ime;
        if (Vm.bootError != null || content == null) {
            // Whatever state Lisp is in, there is always a touchable way out.
            floating = false;
            root.setAlpha(1);
            root.removeAllViews();
            Button out = new Button(this);
            out.setText(Vm.bootError == null ? "Switch keyboard"
                    : "Radiin stopped. Tap to switch keyboard; open the Radiin app to repair.\n" + Vm.bootError);
            out.setMaxLines(4);
            out.setOnClickListener(v -> switchAway());
            root.addView(out);
            return;
        }
        boolean floatNow = Wire.bool(content.spec.get("float"));
        boolean solidNow = floatNow && Wire.bool(content.spec.get("solid"));
        root.setBackgroundColor(floatNow && !solidNow ? 0 : 0xff0f1216);
        root.setAlpha((float) Wire.num(content.spec.get("alpha"), 1));
        Views.render(root, content.tree);
        if (floatNow != floating || solidNow != solid) {
            floating = floatNow;
            solid = solidNow;
            root.requestLayout();
        }
    }

    @Override
    public void onComputeInsets(Insets out) {
        super.onComputeInsets(out);
        if (!floating || root == null || !isInputViewShown()) return;
        Window window = getWindow().getWindow();
        if (window == null) return;

        // Floating: the app keeps the whole screen and only buttons take touches.
        int height = window.getDecorView().getHeight();
        out.contentTopInsets = height;
        out.visibleTopInsets = height;
        out.touchableInsets = Insets.TOUCHABLE_INSETS_REGION;
        out.touchableRegion.setEmpty();
        if (solid) {
            int[] at = new int[2];
            root.getLocationInWindow(at);
            out.touchableRegion.set(at[0], at[1], at[0] + root.getWidth(), at[1] + root.getHeight());
        } else {
            addTouchable(root, out.touchableRegion);
        }
    }

    private static void addTouchable(View view, Region region) {
        if (view.getVisibility() != View.VISIBLE) return;
        if (view.isClickable()) {
            int[] at = new int[2];
            view.getLocationInWindow(at);
            region.op(new Rect(at[0], at[1], at[0] + view.getWidth(), at[1] + view.getHeight()), Region.Op.UNION);
        } else if (view instanceof ViewGroup) {
            ViewGroup group = (ViewGroup) view;
            for (int i = 0; i < group.getChildCount(); i++) addTouchable(group.getChildAt(i), region);
        }
    }

    @Override
    public boolean onEvaluateFullscreenMode() {
        return false; // landscape is the normal case with this controller
    }

    @Override
    public boolean onEvaluateInputViewShown() {
        super.onEvaluateInputViewShown();
        return true; // a gamepad must not count as a hardware keyboard that hides us
    }

    @Override
    public boolean onShowInputRequested(int flags, boolean configChange) {
        super.onShowInputRequested(flags, configChange);
        return true;
    }

    @Override
    public void onWindowShown() {
        super.onWindowShown();
        Vm.send("shown", true);
    }

    @Override
    public void onWindowHidden() {
        super.onWindowHidden();
        selfShown = false;
        Vm.send("shown", false);
    }

    @Override
    public void onConfigurationChanged(Configuration config) {
        super.onConfigurationChanged(config);
        Vm.send("screen", Host.screenInfo(false));
    }

    void showSelf() {
        selfShown = true;
        requestShowSelf(0);
    }

    void switchAway() {
        if (!switchToPreviousInputMethod()) getSystemService(InputMethodManager.class).showInputMethodPicker();
    }

    // ---- editor tracking

    @Override
    public void onStartInput(EditorInfo info, boolean restarting) {
        super.onStartInput(info, restarting);
        editor = info;
        reportEditor();
    }

    @Override
    public void onStartInputView(EditorInfo info, boolean restarting) {
        super.onStartInputView(info, restarting);
        editor = info;
        viewStarted = true;
        reportEditor();
    }

    @Override
    public void onFinishInputView(boolean finishingInput) {
        super.onFinishInputView(finishingInput);
        viewStarted = false;
        reportEditor();
    }

    @Override
    public void onFinishInput() {
        super.onFinishInput();
        editor = null;
        reportEditor();
    }

    private void reportEditor() {
        EditorInfo info = editor;
        // Terminals declare TYPE_NULL yet ask for a keyboard, so a shown view counts.
        boolean active = info != null
                && (info.inputType != InputType.TYPE_NULL || (viewStarted && !selfShown));
        boolean secure = info != null && isSecret(info.inputType);
        if (Boolean.valueOf(active).equals(reportedActive) && Boolean.valueOf(secure).equals(reportedSecure)) return;
        reportedActive = active;
        reportedSecure = secure;

        Window window = getWindow().getWindow();
        if (window != null)
            window.setFlags(secure ? WindowManager.LayoutParams.FLAG_SECURE : 0, WindowManager.LayoutParams.FLAG_SECURE);
        Vm.send("editor", Wire.of(
                "active", active,
                "secure", secure,
                "package", info == null ? null : info.packageName));
    }

    private static boolean isSecret(int type) {
        int cls = type & InputType.TYPE_MASK_CLASS, variation = type & InputType.TYPE_MASK_VARIATION;
        if (cls == InputType.TYPE_CLASS_NUMBER) return variation == InputType.TYPE_NUMBER_VARIATION_PASSWORD;
        if (cls != InputType.TYPE_CLASS_TEXT) return false;
        if (variation == InputType.TYPE_TEXT_VARIATION_PASSWORD
                || variation == InputType.TYPE_TEXT_VARIATION_WEB_PASSWORD) return true;
        // Terminals use "visible password, no suggestions" just to disable autocorrect.
        return variation == InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
                && (type & InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS) == 0;
    }

    // ---- controller input

    @Override
    public boolean onKeyDown(int code, KeyEvent event) {
        Boolean mine = Pads.key(event);
        return Boolean.TRUE.equals(mine) || super.onKeyDown(code, event);
    }

    @Override
    public boolean onKeyUp(int code, KeyEvent event) {
        Boolean mine = Pads.key(event);
        return Boolean.TRUE.equals(mine) || super.onKeyUp(code, event);
    }

    @Override
    public boolean onGenericMotionEvent(MotionEvent event) {
        Boolean mine = Pads.motion(event);
        return Boolean.TRUE.equals(mine) || super.onGenericMotionEvent(event);
    }

    // ---- output

    boolean commit(String text) {
        InputConnection ic = getCurrentInputConnection();
        return ic != null && ic.commitText(text, 1);
    }

    boolean editAction(String name) {
        InputConnection ic = getCurrentInputConnection();
        if (ic == null) return false;
        switch (name) {
            case "copy": return ic.performContextMenuAction(android.R.id.copy);
            case "cut": return ic.performContextMenuAction(android.R.id.cut);
            case "paste": return ic.performContextMenuAction(android.R.id.paste);
            case "select-all": return ic.performContextMenuAction(android.R.id.selectAll);
            case "undo": return ic.performContextMenuAction(android.R.id.undo);
            case "redo": return ic.performContextMenuAction(android.R.id.redo);
            default: throw new IllegalArgumentException("no edit action " + name);
        }
    }

    boolean key(String name, List<Object> mods) {
        int code = KeyEvent.keyCodeFromString("KEYCODE_" + name.toUpperCase(Locale.ROOT));
        if (code == KeyEvent.KEYCODE_UNKNOWN) throw new IllegalArgumentException("no key named " + name);
        return press(code, meta(mods));
    }

    boolean charKey(String ch, List<Object> mods) {
        KeyEvent[] events = KeyCharacterMap.load(KeyCharacterMap.VIRTUAL_KEYBOARD).getEvents(ch.toCharArray());
        if (events == null) return commit(ch);
        int code = 0, meta = meta(mods);
        for (KeyEvent e : events) {
            if (e.getAction() == KeyEvent.ACTION_DOWN && !KeyEvent.isModifierKey(e.getKeyCode())) {
                code = e.getKeyCode();
                if (e.isShiftPressed()) meta |= KeyEvent.META_SHIFT_ON | KeyEvent.META_SHIFT_LEFT_ON;
                if (e.isAltPressed()) meta |= KeyEvent.META_ALT_ON | KeyEvent.META_ALT_LEFT_ON;
                break;
            }
        }
        return code == 0 ? commit(ch) : press(code, meta);
    }

    private static int meta(List<Object> mods) {
        int meta = 0;
        for (Object mod : mods) {
            switch (Wire.show(mod)) {
                case "ctrl": meta |= KeyEvent.META_CTRL_ON | KeyEvent.META_CTRL_LEFT_ON; break;
                case "alt": meta |= KeyEvent.META_ALT_ON | KeyEvent.META_ALT_LEFT_ON; break;
                case "super": meta |= KeyEvent.META_META_ON | KeyEvent.META_META_LEFT_ON; break;
                case "shift": meta |= KeyEvent.META_SHIFT_ON | KeyEvent.META_SHIFT_LEFT_ON; break;
                default: break;
            }
        }
        return meta;
    }

    private static final int[][] MOD_KEYS = {
            {KeyEvent.META_CTRL_ON, KeyEvent.KEYCODE_CTRL_LEFT, KeyEvent.META_CTRL_LEFT_ON},
            {KeyEvent.META_ALT_ON, KeyEvent.KEYCODE_ALT_LEFT, KeyEvent.META_ALT_LEFT_ON},
            {KeyEvent.META_META_ON, KeyEvent.KEYCODE_META_LEFT, KeyEvent.META_META_LEFT_ON},
            {KeyEvent.META_SHIFT_ON, KeyEvent.KEYCODE_SHIFT_LEFT, KeyEvent.META_SHIFT_LEFT_ON},
    };

    /** Real modifier presses around the key, as terminals and remote desktops expect. */
    private boolean press(int code, int meta) {
        InputConnection ic = getCurrentInputConnection();
        if (ic == null) return false;
        long t = SystemClock.uptimeMillis();
        int held = 0;
        for (int[] mod : MOD_KEYS) {
            if ((meta & mod[0]) == 0) continue;
            held |= mod[0] | mod[2];
            send(ic, t, KeyEvent.ACTION_DOWN, mod[1], held);
        }
        send(ic, t, KeyEvent.ACTION_DOWN, code, meta);
        boolean ok = send(ic, t, KeyEvent.ACTION_UP, code, meta);
        for (int i = MOD_KEYS.length - 1; i >= 0; i--) {
            int[] mod = MOD_KEYS[i];
            if ((meta & mod[0]) == 0) continue;
            held &= ~(mod[0] | mod[2]);
            send(ic, t, KeyEvent.ACTION_UP, mod[1], held);
        }
        return ok;
    }

    private static boolean send(InputConnection ic, long t, int action, int code, int meta) {
        return ic.sendKeyEvent(new KeyEvent(t, SystemClock.uptimeMillis(), action, code, 0, meta,
                KeyCharacterMap.VIRTUAL_KEYBOARD, 0,
                KeyEvent.FLAG_SOFT_KEYBOARD | KeyEvent.FLAG_KEEP_TOUCH_MODE, InputDevice.SOURCE_KEYBOARD));
    }
}
