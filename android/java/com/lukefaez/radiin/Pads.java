package com.lukefaez.radiin;

import android.os.CombinedVibration;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.os.VibratorManager;
import android.util.SparseArray;
import android.view.InputDevice;
import android.view.KeyEvent;
import android.view.MotionEvent;

import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/** Controllers: normalizes their events for Lisp and drives their motors. */
final class Pads {
    /** Latest raw stick positions, drawn by CanvasView without waking Lisp. */
    static float lx, ly, rx, ry;

    private static final class Pad {
        final InputDevice device;
        final int rightX, rightY;
        final VibratorManager motors;
        final int[] motorIds;

        Pad(InputDevice d) {
            device = d;
            boolean zStick = d.getMotionRange(MotionEvent.AXIS_Z, InputDevice.SOURCE_JOYSTICK) != null
                    && d.getMotionRange(MotionEvent.AXIS_RZ, InputDevice.SOURCE_JOYSTICK) != null;
            rightX = zStick ? MotionEvent.AXIS_Z : MotionEvent.AXIS_RX;
            rightY = zStick ? MotionEvent.AXIS_RZ : MotionEvent.AXIS_RY;
            motors = d.getVibratorManager();
            motorIds = motors.getVibratorIds();
        }
    }

    private static final SparseArray<Pad> pads = new SparseArray<>();
    /** device and scan code -> button, to tell where a fallback key came from. */
    private static final SparseArray<String> sources = new SparseArray<>();
    private static boolean scanned;
    private static int lastDevice = -1;

    private Pads() {}

    private static void scan() {
        scanned = true;
        pads.clear();
        for (int id : InputDevice.getDeviceIds()) {
            InputDevice d = InputDevice.getDevice(id);
            if (d == null || d.isVirtual()) continue;
            if (d.supportsSource(InputDevice.SOURCE_GAMEPAD) || d.supportsSource(InputDevice.SOURCE_JOYSTICK))
                pads.put(id, new Pad(d));
        }
    }

    static List<Object> describe() {
        if (!scanned) scan();
        List<Object> out = new ArrayList<>();
        for (int i = 0; i < pads.size(); i++) {
            Pad p = pads.valueAt(i);
            out.add(Wire.of(
                    "id", p.device.getId(),
                    "name", p.device.getName(),
                    "vid", p.device.getVendorId(),
                    "pid", p.device.getProductId(),
                    "rumble", p.motorIds.length > 0));
        }
        return out;
    }

    static void devicesChanged() {
        scan();
        lx = ly = rx = ry = 0;
        Vm.send("devices", describe());
        CanvasView.moved();
    }

    private static Pad pad(int id) {
        if (!scanned) scan();
        return pads.get(id);
    }

    private static String name(KeyEvent event) {
        int code = event.getKeyCode();
        switch (code) {
            case KeyEvent.KEYCODE_BUTTON_A: return "a";
            case KeyEvent.KEYCODE_BUTTON_B: return "b";
            case KeyEvent.KEYCODE_BUTTON_X: return "x";
            case KeyEvent.KEYCODE_BUTTON_Y: return "y";
            case KeyEvent.KEYCODE_BUTTON_L1: return "l1";
            case KeyEvent.KEYCODE_BUTTON_R1: return "r1";
            case KeyEvent.KEYCODE_BUTTON_THUMBL: return "l3";
            case KeyEvent.KEYCODE_BUTTON_THUMBR: return "r3";
            case KeyEvent.KEYCODE_BUTTON_SELECT: return "select";
            case KeyEvent.KEYCODE_BUTTON_START: return "start";
            case KeyEvent.KEYCODE_BUTTON_MODE: return "guide";
            case KeyEvent.KEYCODE_BUTTON_L2: return "key-l2";
            case KeyEvent.KEYCODE_BUTTON_R2: return "key-r2";
            case KeyEvent.KEYCODE_DPAD_UP: return "key-up";
            case KeyEvent.KEYCODE_DPAD_DOWN: return "key-down";
            case KeyEvent.KEYCODE_DPAD_LEFT: return "key-left";
            case KeyEvent.KEYCODE_DPAD_RIGHT: return "key-right";
            // Anything else (paddles, share, firmware oddities) is still bindable.
            case KeyEvent.KEYCODE_UNKNOWN: return "scan-" + event.getScanCode();
            default: return "key-" + KeyEvent.keyCodeToString(code).replace("KEYCODE_", "").toLowerCase(Locale.ROOT);
        }
    }

    /** @return null if this is not a controller event, else whether it was consumed. */
    static Boolean key(KeyEvent event) {
        Pad p = pad(event.getDeviceId());
        if (p == null) return null;
        boolean down = event.getAction() == KeyEvent.ACTION_DOWN;
        if (!down && event.getAction() != KeyEvent.ACTION_UP) return null;

        int source = event.getDeviceId() << 16 | (event.getScanCode() & 0xffff);
        if ((event.getFlags() & KeyEvent.FLAG_FALLBACK) != 0) {
            // What Android invents when the app ignores a button or stick: L3 becomes
            // DPAD_CENTER, which is Enter to a terminal. These keep the button's scan
            // code; those made from sticks have none. No answer from Lisp means swallow.
            String from = event.getScanCode() == 0 ? "stick" : sources.get(source, "unknown");
            return !Boolean.FALSE.equals(Vm.send("fallback", from, event.getKeyCode(), down));
        }
        String name = name(event);
        sources.put(source, name);
        lastDevice = event.getDeviceId();
        return Boolean.TRUE.equals(Vm.send("key", name, down, event.getEventTime()));
    }

    /** @return null if this is not a controller event, else whether it was consumed. */
    static Boolean motion(MotionEvent e) {
        if (!e.isFromSource(InputDevice.SOURCE_JOYSTICK) || e.getActionMasked() != MotionEvent.ACTION_MOVE)
            return null;
        Pad p = pad(e.getDeviceId());
        if (p == null) return null;
        lastDevice = e.getDeviceId();

        // Batched samples matter: the shape of a fast flick lives in the history.
        for (int h = 0; h < e.getHistorySize(); h++) sample(p, e, h);
        boolean consumed = sample(p, e, -1);
        CanvasView.moved();
        return consumed;
    }

    private static float axis(MotionEvent e, int axis, int h) {
        return h < 0 ? e.getAxisValue(axis) : e.getHistoricalAxisValue(axis, h);
    }

    private static boolean sample(Pad p, MotionEvent e, int h) {
        lx = axis(e, MotionEvent.AXIS_X, h);
        ly = axis(e, MotionEvent.AXIS_Y, h);
        rx = axis(e, p.rightX, h);
        ry = axis(e, p.rightY, h);
        float lt = Math.max(axis(e, MotionEvent.AXIS_LTRIGGER, h), axis(e, MotionEvent.AXIS_BRAKE, h));
        float rt = Math.max(axis(e, MotionEvent.AXIS_RTRIGGER, h), axis(e, MotionEvent.AXIS_GAS, h));
        long t = h < 0 ? e.getEventTime() : e.getHistoricalEventTime(h);
        return Boolean.TRUE.equals(Vm.send("axes", t, lx, ly, rx, ry, lt, rt,
                axis(e, MotionEvent.AXIS_HAT_X, h), axis(e, MotionEvent.AXIS_HAT_Y, h)));
    }

    static void rumble(int ms, double amplitude, String side, boolean phone) {
        int amp = (int) Math.max(1, Math.min(255, Math.round(amplitude * 255)));
        VibrationEffect effect = VibrationEffect.createOneShot(Math.max(1, Math.min(ms, 3000)), amp);

        Pad p = pad(lastDevice);
        if (p == null && pads.size() > 0) p = pads.valueAt(0);
        if (p != null && p.motorIds.length > 0) {
            CombinedVibration.ParallelCombination combo = CombinedVibration.startParallel();
            // XInput order: motor 0 sits in the left grip, motor 1 in the right.
            for (int i = 0; i < p.motorIds.length; i++) {
                boolean wanted = p.motorIds.length < 2 || "both".equals(side)
                        || (i == 0 && "left".equals(side)) || (i == 1 && "right".equals(side));
                if (wanted) combo.addVibrator(p.motorIds[i], effect);
            }
            p.motors.vibrate(combo.combine());
        }
        if (phone) {
            Vibrator vibrator = App.get().getSystemService(VibratorManager.class).getDefaultVibrator();
            if (vibrator.hasVibrator()) vibrator.vibrate(effect);
        }
    }
}
