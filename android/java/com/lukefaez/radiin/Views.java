package com.lukefaez.radiin;

import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.StateListDrawable;
import android.text.Editable;
import android.text.InputType;
import android.text.TextUtils;
import android.text.TextWatcher;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.TextView;

import java.util.List;
import java.util.Map;
import java.util.Objects;

/**
 * Turns Lisp trees into Views, updating in place so that focus, scroll and
 * drags survive a re-render.
 */
final class Views {
    private static final class Node {
        final String tag;
        Map<String, Object> props;
        boolean updating;
        String lastText;

        Node(String tag) {
            this.tag = tag;
        }

        void emit(String prop, Object value) {
            Object id = props == null ? null : props.get(prop);
            if (id != null) Vm.send("ui", id, value);
        }
    }

    private Views() {}

    static int color(Object o, int fallback) {
        if (!(o instanceof String)) return fallback;
        try {
            return Color.parseColor((String) o);
        } catch (IllegalArgumentException e) {
            return fallback;
        }
    }

    static int dp(Context c, double v) {
        return (int) Math.round(v * c.getResources().getDisplayMetrics().density);
    }

    /** Render tree as the only child of root. */
    static void render(FrameLayout root, Object tree) {
        View old = root.getChildCount() > 0 ? root.getChildAt(0) : null;
        View view = build(root.getContext(), old, Wire.list(tree));
        if (view == null) {
            root.removeAllViews();
            return;
        }
        if (view != old) {
            root.removeAllViews();
            boolean fill = Wire.bool(((Node) view.getTag()).props.get("fill"));
            root.addView(view, new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    fill ? ViewGroup.LayoutParams.MATCH_PARENT : ViewGroup.LayoutParams.WRAP_CONTENT));
        }
    }

    private static View build(Context c, View old, List<Object> node) {
        if (node.size() < 3) return null;
        String tag = Wire.show(node.get(0));
        Map<String, Object> props = Wire.map(node.get(1));
        List<Object> kids = Wire.list(node.get(2));

        View view = old;
        if (view == null || !(view.getTag() instanceof Node) || !((Node) view.getTag()).tag.equals(tag))
            view = create(c, tag);

        Node state = (Node) view.getTag();
        Map<String, Object> before = state.props;
        state.props = props;
        state.updating = true;
        try {
            apply(view, state, before, props);
            if (view instanceof LinearLayout) children((LinearLayout) view, props, kids);
            else if (view instanceof ScrollView) scrollChild((ScrollView) view, kids);
        } finally {
            state.updating = false;
        }
        return view;
    }

    private static View create(Context c, String tag) {
        Node node = new Node(tag);
        View view;
        switch (tag) {
            case "col":
            case "row": {
                LinearLayout layout = new LinearLayout(c);
                layout.setOrientation(tag.equals("col") ? LinearLayout.VERTICAL : LinearLayout.HORIZONTAL);
                if (tag.equals("row")) layout.setGravity(Gravity.CENTER_VERTICAL);
                view = layout;
                break;
            }
            case "scroll": {
                ScrollView scroll = new ScrollView(c);
                scroll.setClipToPadding(false);
                view = scroll;
                break;
            }
            case "text":
                view = new TextView(c);
                break;
            case "button": {
                TextView button = new TextView(c);
                button.setClickable(true);
                button.setFocusable(true);
                button.setOnClickListener(v -> node.emit("on-tap", null));
                view = button;
                break;
            }
            case "edit": {
                EditText edit = new EditText(c);
                edit.setHintTextColor(0xff5c6673);
                edit.setBackgroundTintList(ColorStateList.valueOf(0xff5c6673));
                edit.addTextChangedListener(new TextWatcher() {
                    @Override public void beforeTextChanged(CharSequence s, int a, int b, int n) {}
                    @Override public void onTextChanged(CharSequence s, int a, int b, int n) {}
                    @Override public void afterTextChanged(Editable s) {
                        if (node.updating) return;
                        node.lastText = s.toString();
                        node.emit("on-change", node.lastText);
                    }
                });
                view = edit;
                break;
            }
            case "slider": {
                SeekBar bar = new SeekBar(c);
                bar.setProgressTintList(ColorStateList.valueOf(0xffffb454));
                bar.setThumbTintList(ColorStateList.valueOf(0xffffb454));
                bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
                    boolean dragging;

                    @Override public void onStartTrackingTouch(SeekBar b) {
                        dragging = true;
                    }

                    @Override public void onStopTrackingTouch(SeekBar b) {
                        dragging = false;
                        report(b);
                    }

                    @Override public void onProgressChanged(SeekBar b, int progress, boolean fromUser) {
                        // A drag saves once on release; D-pad steps save immediately.
                        if (fromUser && !dragging && !node.updating) report(b);
                    }

                    void report(SeekBar b) {
                        if (node.props == null) return;
                        node.emit("on-change", Wire.num(node.props.get("min"), 0)
                                + b.getProgress() * Wire.num(node.props.get("step"), 1));
                    }
                });
                view = bar;
                break;
            }
            case "canvas":
                view = new CanvasView(c);
                break;
            case "space":
                view = new View(c);
                break;
            case "none":
                view = new View(c);
                view.setVisibility(View.GONE);
                break;
            default: {
                TextView unknown = new TextView(c);
                unknown.setText("unknown node :" + tag);
                view = unknown;
            }
        }
        view.setTag(node);
        return view;
    }

    private static void apply(View view, Node node, Map<String, Object> before, Map<String, Object> p) {
        Context c = view.getContext();

        if (view instanceof CanvasView) {
            ((CanvasView) view).set(Wire.list(p.get("ops")),
                    (float) Wire.num(p.get("vw"), 411), (float) Wire.num(p.get("h"), 100));
            return;
        }
        if (view instanceof SeekBar) {
            SeekBar bar = (SeekBar) view;
            double min = Wire.num(p.get("min"), 0), max = Wire.num(p.get("max"), 1);
            double step = Math.max(1e-6, Wire.num(p.get("step"), 1));
            bar.setMax((int) Math.round((max - min) / step));
            bar.setKeyProgressIncrement(1);
            if (!bar.isPressed()) bar.setProgress((int) Math.round((Wire.num(p.get("value"), min) - min) / step));
            return;
        }

        if (view instanceof EditText) {
            EditText edit = (EditText) view;
            String text = Wire.show(p.get("text"));
            // Only follow Lisp when Lisp changed the text, never mid-typing.
            boolean scratch = Wire.bool(p.get("scratch"));
            if (before == null || (!scratch && !text.equals(node.lastText))) {
                node.lastText = text;
                edit.setText(text);
                edit.setSelection(edit.length());
            }
            if (before == null) {
                boolean code = Wire.bool(p.get("mono"));
                int type = InputType.TYPE_CLASS_TEXT;
                if (Wire.bool(p.get("multiline"))) type |= InputType.TYPE_TEXT_FLAG_MULTI_LINE;
                if (code) type |= InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS;
                if (Wire.bool(p.get("password"))) type |= InputType.TYPE_TEXT_VARIATION_PASSWORD;
                edit.setInputType(type);
            }
            edit.setHint(Wire.show(p.get("hint")));
        } else if (view instanceof TextView) {
            TextView text = (TextView) view;
            String s = Wire.show(p.get("text"));
            if (!s.contentEquals(text.getText())) text.setText(s);
        }

        if (before != null && sameStyle(before, p)) return;

        if (view instanceof TextView) {
            TextView text = (TextView) view;
            text.setTextSize((float) Wire.num(p.get("size"), 15));
            text.setTextColor(color(p.get("color"), 0xffe6eaf0));
            text.setTypeface(Wire.bool(p.get("mono")) ? Typeface.MONOSPACE : Typeface.DEFAULT,
                    Wire.bool(p.get("bold")) ? Typeface.BOLD : Typeface.NORMAL);

            boolean button = node.tag.equals("button");
            String align = Wire.show(p.get("align"));
            int horizontal = align.equals("center") ? Gravity.CENTER_HORIZONTAL
                    : align.equals("left") ? Gravity.START
                    : align.equals("right") ? Gravity.END
                    : button ? Gravity.CENTER_HORIZONTAL : Gravity.START;
            if (!(view instanceof EditText)) text.setGravity(horizontal | Gravity.CENTER_VERTICAL);

            int lines = Wire.integer(p.get("lines"), 0);
            if (lines > 0) {
                text.setMaxLines(lines);
                text.setEllipsize(TextUtils.TruncateAt.END);
            }
            if (button) {
                boolean compact = Wire.bool(p.get("compact"));
                text.setMinHeight(dp(c, compact ? 34 : 46));
                text.setMinWidth(dp(c, compact ? 38 : 60));
                text.setPadding(dp(c, 10), dp(c, 4), dp(c, 10), dp(c, 4));
                text.setBackground(buttonBackground(c, color(p.get("bg"), 0xff222933)));
                return;
            }
        }
        if (view instanceof EditText) return;

        if (p.containsKey("bg")) {
            GradientDrawable bg = new GradientDrawable();
            bg.setColor(color(p.get("bg"), 0));
            bg.setCornerRadius(dp(c, Wire.num(p.get("radius"), 0)));
            view.setBackground(bg);
        } else {
            view.setBackground(null);
        }
        int pad = dp(c, Wire.num(p.get("pad"), 0));
        view.setPadding(pad, pad, pad, pad);
    }

    private static boolean sameStyle(Map<String, Object> a, Map<String, Object> b) {
        for (String k : new String[] {"size", "color", "bg", "bold", "mono", "align", "pad", "compact", "lines", "radius"})
            if (!Objects.equals(a.get(k), b.get(k))) return false;
        return true;
    }

    private static StateListDrawable buttonBackground(Context c, int color) {
        StateListDrawable states = new StateListDrawable();
        // D-pad focus has to be obvious: panes are driven from the controller too.
        states.addState(new int[] {android.R.attr.state_focused}, plate(c, color, true));
        states.addState(new int[] {android.R.attr.state_pressed}, plate(c, 0xff3a4554, false));
        states.addState(new int[0], plate(c, color, false));
        return states;
    }

    private static GradientDrawable plate(Context c, int color, boolean outlined) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(color);
        d.setCornerRadius(dp(c, 8));
        if (outlined) d.setStroke(dp(c, 2), 0xffffb454);
        return d;
    }

    private static void children(LinearLayout parent, Map<String, Object> props, List<Object> kids) {
        Context c = parent.getContext();
        boolean row = parent.getOrientation() == LinearLayout.HORIZONTAL;
        int gap = dp(c, Wire.num(props.get("gap"), 0));
        int index = 0;

        for (Object kid : kids) {
            View old = index < parent.getChildCount() ? parent.getChildAt(index) : null;
            View view = build(c, old, Wire.list(kid));
            if (view == null) continue;
            if (view != old) {
                if (old != null) parent.removeViewAt(index);
                parent.addView(view, index);
            }
            Map<String, Object> p = ((Node) view.getTag()).props;
            float weight = (float) Wire.num(p.get("weight"), 0);
            int wrap = ViewGroup.LayoutParams.WRAP_CONTENT, match = ViewGroup.LayoutParams.MATCH_PARENT;
            int width = row ? (weight > 0 ? 0 : wrap) : match;
            int height = row ? wrap : (weight > 0 ? 0 : wrap);
            int lead = index == 0 ? 0 : gap;
            int left = row ? lead : 0, top = row ? 0 : lead;

            ViewGroup.LayoutParams current = view.getLayoutParams();
            LinearLayout.LayoutParams lp =
                    current instanceof LinearLayout.LayoutParams ? (LinearLayout.LayoutParams) current : null;
            if (lp == null || lp.width != width || lp.height != height || lp.weight != weight
                    || lp.leftMargin != left || lp.topMargin != top) {
                lp = new LinearLayout.LayoutParams(width, height, weight);
                lp.setMargins(left, top, 0, 0);
                view.setLayoutParams(lp);
            }
            index++;
        }
        while (parent.getChildCount() > index) parent.removeViewAt(parent.getChildCount() - 1);
    }

    private static void scrollChild(ScrollView parent, List<Object> kids) {
        View old = parent.getChildCount() > 0 ? parent.getChildAt(0) : null;
        View view = kids.isEmpty() ? null : build(parent.getContext(), old, Wire.list(kids.get(0)));
        if (view == old) return;
        parent.removeAllViews();
        if (view != null)
            parent.addView(view, new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
    }
}
