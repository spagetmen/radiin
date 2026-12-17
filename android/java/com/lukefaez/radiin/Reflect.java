package com.lukefaez.radiin;

import android.os.Looper;

import java.lang.reflect.Array;
import java.lang.reflect.Constructor;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.Modifier;
import java.lang.reflect.Proxy;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/**
 * The java/* bridge: the public SDK from Lisp, within this app's permissions.
 * Objects cross as {:java id} and live until released.
 */
final class Reflect {
    private static final Map<Integer, Object> handles = new HashMap<>();
    private static int serial;

    private Reflect() {}

    static Object wrap(Object o) {
        if (o == null || o instanceof Boolean) return o;
        if (o instanceof Number) return ((Number) o).doubleValue();
        if (o instanceof CharSequence || o instanceof Character) return o.toString();
        if (o.getClass().isArray()) {
            List<Object> out = new ArrayList<>();
            for (int i = 0; i < Array.getLength(o); i++) out.add(wrap(Array.get(o, i)));
            return out;
        }
        return handle(o);
    }

    private static Object handle(Object o) {
        handles.put(++serial, o);
        return Wire.of("java", serial);
    }

    private static Object unwrap(Object o) {
        if (o instanceof Map && ((Map<?, ?>) o).containsKey("java")) {
            Object target = handles.get(Wire.integer(((Map<?, ?>) o).get("java"), 0));
            if (target == null) throw new IllegalArgumentException("released or unknown Java handle");
            return target;
        }
        return o;
    }

    static void release(Object o) {
        if (o instanceof Map) handles.remove(Wire.integer(((Map<?, ?>) o).get("java"), 0));
    }

    private static Class<?> box(Class<?> c) {
        if (!c.isPrimitive()) return c;
        if (c == int.class) return Integer.class;
        if (c == long.class) return Long.class;
        if (c == double.class) return Double.class;
        if (c == float.class) return Float.class;
        if (c == boolean.class) return Boolean.class;
        if (c == short.class) return Short.class;
        if (c == byte.class) return Byte.class;
        if (c == char.class) return Character.class;
        return Void.class;
    }

    /** How well a Lisp value fits a parameter type; negative means not at all. */
    private static int fit(Class<?> type, Object v) {
        if (v == null) return type.isPrimitive() ? -1 : 1;
        Class<?> c = box(type);
        if (v instanceof Double) {
            double d = (Double) v;
            boolean whole = d == Math.rint(d);
            if (c == Integer.class) return whole && d >= Integer.MIN_VALUE && d <= Integer.MAX_VALUE ? 8 : -1;
            if (c == Long.class) return whole ? 7 : -1;
            if (c == Double.class) return whole ? 5 : 8;
            if (c == Float.class) return whole ? 4 : 7;
            if (c == Short.class || c == Byte.class) return whole ? 2 : -1;
            return c == Object.class || c == Number.class ? 1 : -1;
        }
        if (v instanceof String) {
            if (c == String.class) return 8;
            if (c == CharSequence.class) return 7;
            if (c == Character.class) return ((String) v).length() == 1 ? 3 : -1;
            return c.isInstance(v) ? 1 : -1;
        }
        if (v instanceof List && c.isArray()) {
            for (Object item : (List<?>) v) if (fit(c.getComponentType(), unwrap(item)) < 0) return -1;
            return 6;
        }
        if (!c.isInstance(v)) return -1;
        return c == v.getClass() ? 8 : c == Object.class ? 1 : 5;
    }

    private static Object coerce(Class<?> type, Object v) {
        if (v == null) return null;
        Class<?> c = box(type);
        if (v instanceof Double) {
            double d = (Double) v;
            if (c == Integer.class) return (int) d;
            if (c == Long.class) return (long) d;
            if (c == Float.class) return (float) d;
            if (c == Short.class) return (short) d;
            if (c == Byte.class) return (byte) d;
            if ((c == Object.class || c == Number.class) && d == Math.rint(d) && Math.abs(d) < Integer.MAX_VALUE)
                return (int) d;
        }
        if (v instanceof String && c == Character.class) return ((String) v).charAt(0);
        if (v instanceof List && c.isArray()) {
            List<?> items = (List<?>) v;
            Object array = Array.newInstance(c.getComponentType(), items.size());
            for (int i = 0; i < items.size(); i++)
                Array.set(array, i, coerce(c.getComponentType(), unwrap(items.get(i))));
            return array;
        }
        return v;
    }

    private static int score(Class<?>[] types, Object[] args) {
        if (types.length != args.length) return -1;
        int total = 0;
        for (int i = 0; i < types.length; i++) {
            int f = fit(types[i], args[i]);
            if (f < 0) return -1;
            total += f;
        }
        return total;
    }

    private static Object[] arguments(List<Object> raw) {
        Object[] out = new Object[raw.size()];
        for (int i = 0; i < out.length; i++) out[i] = unwrap(raw.get(i));
        return out;
    }

    private static Object[] coerceAll(Class<?>[] types, Object[] args) {
        Object[] out = new Object[args.length];
        for (int i = 0; i < out.length; i++) out[i] = coerce(types[i], args[i]);
        return out;
    }

    static Object classHandle(String name) throws ClassNotFoundException {
        return wrap(Class.forName(name));
    }

    static Object create(String className, List<Object> raw) throws ReflectiveOperationException {
        Object[] args = arguments(raw);
        Constructor<?> best = null;
        int bestScore = -1;
        for (Constructor<?> c : Class.forName(className).getConstructors()) {
            int s = score(c.getParameterTypes(), args);
            if (s > bestScore) {
                best = c;
                bestScore = s;
            }
        }
        if (best == null) throw new NoSuchMethodException("no matching constructor for " + className);
        // Always a handle: a StringBuilder must not collapse into a string.
        return handle(best.newInstance(coerceAll(best.getParameterTypes(), args)));
    }

    static Object call(Object target, String name, List<Object> raw) throws ReflectiveOperationException {
        Object self = target instanceof String ? Class.forName((String) target) : unwrap(target);
        if (self == null) throw new IllegalArgumentException("cannot call a method on nil");
        Object[] args = arguments(raw);

        List<Method> candidates = new ArrayList<>();
        if (self instanceof Class)
            for (Method m : ((Class<?>) self).getMethods())
                if (Modifier.isStatic(m.getModifiers())) candidates.add(m);
        if (!(target instanceof String))
            for (Method m : self.getClass().getMethods()) candidates.add(m);

        Method best = null;
        int bestScore = -1;
        for (Method m : candidates) {
            if (!m.getName().equals(name)) continue;
            int s = score(m.getParameterTypes(), args);
            if (s < 0) continue;
            // Prefer a declaration on a public type, which is always callable.
            s = s * 2 + (Modifier.isPublic(m.getDeclaringClass().getModifiers()) ? 1 : 0);
            if (s > bestScore) {
                best = m;
                bestScore = s;
            }
        }
        if (best == null) throw new NoSuchMethodException("no matching method " + name + "/" + args.length);
        if (!Modifier.isPublic(best.getDeclaringClass().getModifiers())) best.setAccessible(true);
        Object receiver = Modifier.isStatic(best.getModifiers()) ? null : self;
        return wrap(best.invoke(receiver, coerceAll(best.getParameterTypes(), args)));
    }

    static Object field(Object target, String name) throws ReflectiveOperationException {
        Object self = target instanceof String ? Class.forName((String) target) : unwrap(target);
        if (self == null) throw new IllegalArgumentException("cannot read a field of nil");
        Class<?> cls = self instanceof Class ? (Class<?>) self : self.getClass();
        Field field = cls.getField(name);
        return wrap(field.get(Modifier.isStatic(field.getModifiers()) ? null : self));
    }

    static Object proxy(String interfaceName, int callback) throws ClassNotFoundException {
        Class<?> iface = Class.forName(interfaceName);
        return wrap(Proxy.newProxyInstance(iface.getClassLoader(), new Class<?>[] {iface}, (self, method, args) -> {
            if (method.getDeclaringClass() == Object.class) {
                switch (method.getName()) {
                    case "equals": return self == args[0];
                    case "hashCode": return System.identityHashCode(self);
                    default: return "radiin proxy " + interfaceName;
                }
            }
            String name = method.getName();
            Class<?> type = method.getReturnType();
            Object result = null;
            if (Looper.myLooper() == Looper.getMainLooper()) {
                result = fire(callback, name, args);
            } else {
                // Lisp lives on the main thread; off-thread callbacks cannot return a value.
                Vm.MAIN.post(() -> fire(callback, name, args));
            }
            if (type == void.class) return null;
            Object value = unwrap(result);
            if (value != null && fit(type, value) >= 0) return coerce(type, value);
            if (!type.isPrimitive()) return null;
            return type == boolean.class ? Boolean.FALSE : type == char.class ? (Object) '\0' : coerce(type, 0.0);
        }));
    }

    private static Object fire(int callback, String method, Object[] args) {
        List<Object> sent = new ArrayList<>();
        if (args != null) for (Object a : args) sent.add(wrap(a));
        return Vm.send("proxy", callback, method, sent);
    }
}
