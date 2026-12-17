package com.lukefaez.radiin;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.io.ByteArrayOutputStream;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * The Java half of native/rd_codec.c. Map keys travel as keywords, so Lisp
 * sees {:name ...}; keywords arrive here as plain strings.
 */
final class Wire {
    private static final int NIL = 0, FALSE = 1, TRUE = 2, NUMBER = 3, STRING = 4, KEYWORD = 5, LIST = 6, MAP = 7;
    private static final int MAX_DEPTH = 64;

    private Wire() {}

    static byte[] encode(Object value) {
        ByteArrayOutputStream out = new ByteArrayOutputStream(64);
        put(out, value, 0);
        return out.toByteArray();
    }

    private static void u32(ByteArrayOutputStream out, int v) {
        out.write(v);
        out.write(v >>> 8);
        out.write(v >>> 16);
        out.write(v >>> 24);
    }

    private static void bytes(ByteArrayOutputStream out, int tag, String s) {
        byte[] b = s.getBytes(StandardCharsets.UTF_8);
        out.write(tag);
        u32(out, b.length);
        out.write(b, 0, b.length);
    }

    private static void put(ByteArrayOutputStream out, Object v, int depth) {
        if (depth > MAX_DEPTH) throw new IllegalArgumentException("value is too deep");
        if (v == null) {
            out.write(NIL);
        } else if (v instanceof Boolean) {
            out.write((Boolean) v ? TRUE : FALSE);
        } else if (v instanceof Number) {
            long bits = Double.doubleToLongBits(((Number) v).doubleValue());
            out.write(NUMBER);
            u32(out, (int) bits);
            u32(out, (int) (bits >>> 32));
        } else if (v instanceof CharSequence || v instanceof Character) {
            bytes(out, STRING, v.toString());
        } else if (v instanceof Object[]) {
            Object[] items = (Object[]) v;
            out.write(LIST);
            u32(out, items.length);
            for (Object item : items) put(out, item, depth + 1);
        } else if (v instanceof List) {
            List<?> items = (List<?>) v;
            out.write(LIST);
            u32(out, items.size());
            for (Object item : items) put(out, item, depth + 1);
        } else if (v instanceof Map) {
            Map<?, ?> map = (Map<?, ?>) v;
            out.write(MAP);
            u32(out, map.size());
            for (Map.Entry<?, ?> e : map.entrySet()) {
                bytes(out, KEYWORD, String.valueOf(e.getKey()));
                put(out, e.getValue(), depth + 1);
            }
        } else {
            throw new IllegalArgumentException("cannot send " + v.getClass().getName() + " to Lisp");
        }
    }

    static Object decode(byte[] bytes) {
        return get(ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN), 0);
    }

    private static int count(ByteBuffer in) {
        int n = in.getInt();
        if (n < 0 || n > in.remaining()) throw new IllegalArgumentException("bad length");
        return n;
    }

    private static Object get(ByteBuffer in, int depth) {
        if (depth > MAX_DEPTH) throw new IllegalArgumentException("message is too deep");
        int tag = in.get() & 0xff;
        switch (tag) {
            case NIL: return null;
            case FALSE: return Boolean.FALSE;
            case TRUE: return Boolean.TRUE;
            case NUMBER: return in.getDouble();
            case STRING:
            case KEYWORD: {
                byte[] b = new byte[count(in)];
                in.get(b);
                return new String(b, StandardCharsets.UTF_8);
            }
            case LIST: {
                int n = count(in);
                List<Object> list = new ArrayList<>(n);
                for (int i = 0; i < n; i++) list.add(get(in, depth + 1));
                return list;
            }
            case MAP: {
                int n = count(in);
                Map<String, Object> map = new HashMap<>();
                for (int i = 0; i < n; i++) {
                    Object key = get(in, depth + 1);
                    map.put(show(key), get(in, depth + 1));
                }
                return map;
            }
            default: throw new IllegalArgumentException("unknown tag " + tag);
        }
    }

    // ---- lenient accessors for what Lisp sends

    static String show(Object o) {
        if (o instanceof Double) {
            double d = (Double) o;
            if (d == Math.rint(d) && Math.abs(d) < 1e15) return Long.toString((long) d);
        }
        return o == null ? "" : o.toString();
    }

    static String str(Object o) {
        return o == null ? null : show(o);
    }

    static double num(Object o, double fallback) {
        return o instanceof Number ? ((Number) o).doubleValue() : fallback;
    }

    static int integer(Object o, int fallback) {
        return (int) Math.round(num(o, fallback));
    }

    static boolean bool(Object o) {
        return o != null && !Boolean.FALSE.equals(o);
    }

    @SuppressWarnings("unchecked")
    static List<Object> list(Object o) {
        return o instanceof List ? (List<Object>) o : new ArrayList<>();
    }

    @SuppressWarnings("unchecked")
    static Map<String, Object> map(Object o) {
        return o instanceof Map ? (Map<String, Object>) o : new HashMap<>();
    }

    /** map("a", 1, "b", 2) */
    static Map<String, Object> of(Object... pairs) {
        Map<String, Object> map = new HashMap<>();
        for (int i = 0; i + 1 < pairs.length; i += 2) map.put((String) pairs[i], pairs[i + 1]);
        return map;
    }
}
