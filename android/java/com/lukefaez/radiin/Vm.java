package com.lukefaez.radiin;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

/** Owns the Janet VM. Main thread only, never re-entered. */
final class Vm {
    static final String TAG = "radiin";
    static final Handler MAIN = new Handler(Looper.getMainLooper());

    /** Non-null when Lisp could not boot; the IME then shows a way out. */
    static String bootError;

    private static final int MAX_FAILURES = 5;
    private static int failures;
    private static boolean ready;
    private static boolean busy;

    private Vm() {}

    private static native boolean nativeInit();
    private static native byte[] nativeLoad(byte[] name, byte[] source);
    private static native byte[] nativeDispatch(byte[] request);

    static void boot(Context context) {
        try {
            System.loadLibrary("radiin");
            if (!nativeInit()) throw new IllegalStateException("Janet did not start");
            String[] files = context.getAssets().list("lisp");
            if (files == null || files.length == 0) throw new IllegalStateException("no Lisp in the APK");
            Arrays.sort(files);
            for (String file : files) {
                try (InputStream in = context.getAssets().open("lisp/" + file)) {
                    nativeLoad(file.getBytes(StandardCharsets.UTF_8), readAll(in));
                }
            }
            ready = true;
            send("boot", Host.screenInfo(true));
        } catch (Exception | LinkageError e) {
            ready = false;
            bootError = String.valueOf(e.getMessage());
            Log.e(TAG, "boot failed", e);
        }
    }

    static byte[] readAll(InputStream in) throws java.io.IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] chunk = new byte[16384];
        for (int n; (n = in.read(chunk)) > 0; ) {
            out.write(chunk, 0, n);
            if (out.size() > 8 * 1024 * 1024) throw new java.io.IOException("file is too large");
        }
        return out.toByteArray();
    }

    /**
     * Deliver an event to `on-event`. If Lisp is already running (a host call
     * that synchronously produced another event), the event is queued instead.
     */
    static Object send(String kind, Object... args) {
        if (!ready) return null;
        if (busy || Looper.myLooper() != Looper.getMainLooper()) {
            MAIN.post(() -> send(kind, args));
            return null;
        }
        Object[] message = new Object[args.length + 1];
        message[0] = kind;
        System.arraycopy(args, 0, message, 1, args.length);

        busy = true;
        try {
            Object result = Wire.decode(nativeDispatch(Wire.encode(message)));
            failures = 0;
            return result;
        } catch (RuntimeException e) {
            Log.e(TAG, "event " + kind + " failed: " + e.getMessage());
            // on-event reports its own errors, so getting here means it is broken.
            if (++failures >= MAX_FAILURES) giveUp("Lisp keeps failing: " + e.getMessage());
            return null;
        } finally {
            busy = false;
        }
    }

    private static void giveUp(String why) {
        ready = false;
        bootError = why;
        MAIN.post(() -> {
            if (RadiinIme.live != null) RadiinIme.live.render();
            for (PaneActivity pane : PaneActivity.open.values()) pane.render();
        });
    }

    /** Last resort: set init.janet aside and start over in a fresh process. */
    static void restartWithoutInit(Context context) {
        java.io.File init = new java.io.File(context.getFilesDir(), "user/init.janet");
        if (init.exists() && !init.renameTo(new java.io.File(init.getPath() + ".disabled")))
            Log.e(TAG, "could not set init.janet aside");
        context.startActivity(new android.content.Intent(context, MainActivity.class)
                .addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK | android.content.Intent.FLAG_ACTIVITY_CLEAR_TASK));
        android.os.Process.killProcess(android.os.Process.myPid());
    }

    /** Upcall from C: encoded [op, args...] in, a status byte plus encoded value out. */
    @SuppressWarnings("unused")
    static byte[] host(byte[] request) {
        byte status = 0;
        byte[] body;
        try {
            body = Wire.encode(Host.call(Wire.list(Wire.decode(request))));
        } catch (Exception | LinkageError e) {
            Throwable cause = e.getCause() != null ? e.getCause() : e;
            String text = cause.getClass().getSimpleName() + ": " + cause.getMessage();
            status = 1;
            body = text.getBytes(StandardCharsets.UTF_8);
        }
        byte[] reply = new byte[body.length + 1];
        reply[0] = status;
        System.arraycopy(body, 0, reply, 1, body.length);
        return reply;
    }

    /** Upcall from C: raise a Lisp error whose text is real UTF-8. */
    @SuppressWarnings("unused")
    static void fail(byte[] message) {
        throw new IllegalStateException(new String(message, StandardCharsets.UTF_8));
    }
}
