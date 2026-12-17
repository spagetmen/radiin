package com.lukefaez.radiin;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.view.View;

import java.util.ArrayList;
import java.util.List;

/**
 * Draws display lists written in Lisp. Ops use virtual units, `vw` of them
 * across the view. Angles are degrees, 0 = up, clockwise.
 */
final class CanvasView extends View {
    private static final List<CanvasView> live = new ArrayList<>();

    private List<Object> ops = new ArrayList<>();
    private float virtualWidth = 411, virtualHeight = 100;
    private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint text = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path path = new Path();
    private final RectF outer = new RectF(), inner = new RectF();

    CanvasView(Context context) {
        super(context);
    }

    /** A stick moved: redraw live dots without a trip through Lisp. */
    static void moved() {
        for (CanvasView view : live) if (view.hasDot()) view.invalidate();
    }

    private boolean hasDot() {
        for (Object op : ops) {
            List<Object> o = Wire.list(op);
            if (!o.isEmpty() && "dot".equals(o.get(0))) return true;
        }
        return false;
    }

    void set(List<Object> newOps, float vw, float vh) {
        boolean resized = vw != virtualWidth || vh != virtualHeight;
        if (!resized && ops.equals(newOps)) return;
        ops = newOps;
        virtualWidth = Math.max(1, vw);
        virtualHeight = Math.max(1, vh);
        if (resized) requestLayout();
        invalidate();
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        live.add(this);
    }

    @Override
    protected void onDetachedFromWindow() {
        live.remove(this);
        super.onDetachedFromWindow();
    }

    @Override
    protected void onMeasure(int widthSpec, int heightSpec) {
        int width = MeasureSpec.getSize(widthSpec);
        setMeasuredDimension(width, Math.round(width * virtualHeight / virtualWidth));
    }

    private static float f(List<Object> op, int i) {
        return i < op.size() ? (float) Wire.num(op.get(i), 0) : 0;
    }

    @Override
    protected void onDraw(Canvas canvas) {
        canvas.save();
        float scale = getWidth() / virtualWidth;
        canvas.scale(scale, scale);

        for (Object raw : ops) {
            List<Object> op = Wire.list(raw);
            if (op.isEmpty()) continue;
            switch (Wire.show(op.get(0))) {
                case "wedge":
                    if (op.size() > 7) wedge(canvas, op);
                    break;
                case "circle":
                    if (op.size() > 4) {
                        fill.setColor(Views.color(op.get(4), 0));
                        canvas.drawCircle(f(op, 1), f(op, 2), f(op, 3), fill);
                    }
                    break;
                case "rect":
                    if (op.size() > 5) {
                        fill.setColor(Views.color(op.get(5), 0));
                        outer.set(f(op, 1), f(op, 2), f(op, 1) + f(op, 3), f(op, 2) + f(op, 4));
                        canvas.drawRoundRect(outer, f(op, 6), f(op, 6), fill);
                    }
                    break;
                case "line":
                    if (op.size() > 6) {
                        fill.setColor(Views.color(op.get(6), 0));
                        fill.setStrokeWidth(f(op, 5));
                        canvas.drawLine(f(op, 1), f(op, 2), f(op, 3), f(op, 4), fill);
                    }
                    break;
                case "text":
                    if (op.size() > 5) text(canvas, op);
                    break;
                case "dot":
                    if (op.size() > 5) dot(canvas, op);
                    break;
                default:
                    break;
            }
        }
        canvas.restore();
    }

    private void wedge(Canvas canvas, List<Object> op) {
        float cx = f(op, 1), cy = f(op, 2), r0 = f(op, 3), r1 = f(op, 4);
        float start = f(op, 5) - 90, sweep = f(op, 6);
        outer.set(cx - r1, cy - r1, cx + r1, cy + r1);
        inner.set(cx - r0, cy - r0, cx + r0, cy + r0);
        path.rewind();
        path.arcTo(outer, start, sweep, true);
        path.arcTo(inner, start + sweep, -sweep, false);
        path.close();
        fill.setColor(Views.color(op.get(7), 0));
        canvas.drawPath(path, fill);
    }

    private void text(Canvas canvas, List<Object> op) {
        String s = Wire.show(op.get(3));
        if (s.isEmpty()) return;
        String align = op.size() > 6 ? Wire.show(op.get(6)) : "center";
        boolean bold = op.size() > 7 && Wire.bool(op.get(7));
        float maxWidth = f(op, 8), size = f(op, 4);

        text.setColor(Views.color(op.get(5), 0));
        text.setTypeface(bold ? Typeface.DEFAULT_BOLD : Typeface.DEFAULT);
        text.setTextAlign("left".equals(align) ? Paint.Align.LEFT
                : "right".equals(align) ? Paint.Align.RIGHT : Paint.Align.CENTER);
        text.setTextSize(size);
        float width = text.measureText(s);
        if (maxWidth > 0 && width > maxWidth) text.setTextSize(size * maxWidth / width);
        canvas.drawText(s, f(op, 1), f(op, 2) - (text.ascent() + text.descent()) / 2, text);
    }

    private void dot(Canvas canvas, List<Object> op) {
        boolean left = "left".equals(op.get(1));
        float x = left ? Pads.lx : Pads.rx, y = left ? Pads.ly : Pads.ry;
        float length = (float) Math.hypot(x, y);
        if (length > 1) {
            x /= length;
            y /= length;
        }
        fill.setColor(Views.color(op.get(5), 0));
        canvas.drawCircle(f(op, 2) + x * f(op, 4), f(op, 3) + y * f(op, 4), 4, fill);
    }
}
