/* JNI surface: two downcalls, one upcall, all byte arrays. Java only ever calls
 * in on the main thread, so there is no shared state to lock here. */
#include "rd.h"

#include <jni.h>
#include <stdlib.h>
#include <string.h>

#define EXPORT __attribute__((visibility("default")))

static JavaVM *g_jvm;
static jclass g_vm_class;
static jmethodID g_host;

static void throw_utf8(JNIEnv *env, const uint8_t *bytes, int32_t len) {
    /* ThrowNew wants Modified UTF-8, so let Java decode the bytes. */
    jbyteArray data = (*env)->NewByteArray(env, len);
    if (!data) return;
    (*env)->SetByteArrayRegion(env, data, 0, len, (const jbyte *)bytes);
    jmethodID fail = (*env)->GetStaticMethodID(env, g_vm_class, "fail", "([B)V");
    if (fail) (*env)->CallStaticVoidMethod(env, g_vm_class, fail, data);
    (*env)->DeleteLocalRef(env, data);
}

/* Replies start with a status byte: 0 ok, 1 error. */
static bool host_call(void *user, const uint8_t *req, int32_t len, JanetBuffer *reply) {
    JNIEnv *env;
    jbyteArray in, out;
    jsize n;
    jbyte status = 1;
    bool ok = false;

    (void)user;
    if ((*g_jvm)->GetEnv(g_jvm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) {
        janet_buffer_push_cstring(reply, "host called from a foreign thread");
        return false;
    }
    if (!(in = (*env)->NewByteArray(env, len))) {
        (*env)->ExceptionClear(env);
        janet_buffer_push_cstring(reply, "out of memory calling the host");
        return false;
    }
    (*env)->SetByteArrayRegion(env, in, 0, len, (const jbyte *)req);
    out = (jbyteArray)(*env)->CallStaticObjectMethod(env, g_vm_class, g_host, in);
    (*env)->DeleteLocalRef(env, in);

    if ((*env)->ExceptionCheck(env)) {
        (*env)->ExceptionClear(env);
        janet_buffer_push_cstring(reply, "host threw");
        return false;
    }
    if (!out) {
        janet_buffer_push_cstring(reply, "host returned nothing");
        return false;
    }
    n = (*env)->GetArrayLength(env, out);
    if (n < 1 || n > RD_MAX_MESSAGE) {
        janet_buffer_push_cstring(reply, "host reply has a bad size");
    } else {
        janet_buffer_setcount(reply, n - 1);
        (*env)->GetByteArrayRegion(env, out, 0, 1, &status);
        if (n > 1) (*env)->GetByteArrayRegion(env, out, 1, n - 1, (jbyte *)reply->data);
        ok = status == 0;
    }
    (*env)->DeleteLocalRef(env, out);
    return ok;
}

static uint8_t *copy_bytes(JNIEnv *env, jbyteArray array, int32_t *len) {
    uint8_t *buf;
    jsize n;
    if (!array) return NULL;
    n = (*env)->GetArrayLength(env, array);
    if (n > RD_MAX_MESSAGE) return NULL;
    if (!(buf = (uint8_t *)malloc((size_t)n + 1))) return NULL;
    (*env)->GetByteArrayRegion(env, array, 0, n, (jbyte *)buf);
    if ((*env)->ExceptionCheck(env)) {
        free(buf);
        return NULL;
    }
    buf[n] = 0;
    *len = (int32_t)n;
    return buf;
}

static jbyteArray finish(JNIEnv *env, bool ok, const JanetBuffer *result) {
    jbyteArray out = NULL;
    if (!ok) {
        throw_utf8(env, result->data, result->count);
    } else if ((out = (*env)->NewByteArray(env, result->count)) != NULL && result->count) {
        (*env)->SetByteArrayRegion(env, out, 0, result->count, (const jbyte *)result->data);
    }
    return out;
}

static jboolean native_init(JNIEnv *env, jclass cls) {
    (void)env;
    (void)cls;
    return rd_vm_init(host_call, NULL) ? JNI_TRUE : JNI_FALSE;
}

static jbyteArray native_load(JNIEnv *env, jclass cls, jbyteArray name, jbyteArray src) {
    static const char bad[] = "bad or oversized source";
    int32_t name_len = 0, src_len = 0;
    uint8_t *n = copy_bytes(env, name, &name_len);
    uint8_t *s = copy_bytes(env, src, &src_len);
    jbyteArray out = NULL;

    (void)cls;
    if (n && s) {
        JanetBuffer result; /* not GC-managed: must outlive any collection during the call */
        janet_buffer_init(&result, 64);
        out = finish(env, rd_vm_load((const char *)n, s, src_len, &result), &result);
        janet_buffer_deinit(&result);
    } else if (!(*env)->ExceptionCheck(env)) {
        throw_utf8(env, (const uint8_t *)bad, (int32_t)strlen(bad));
    }
    free(n);
    free(s);
    return out;
}

static jbyteArray native_dispatch(JNIEnv *env, jclass cls, jbyteArray req) {
    static const char bad[] = "bad or oversized event";
    int32_t len = 0;
    uint8_t *bytes = copy_bytes(env, req, &len);
    jbyteArray out = NULL;

    (void)cls;
    if (bytes) {
        JanetBuffer result;
        janet_buffer_init(&result, 64);
        out = finish(env, rd_vm_dispatch(bytes, len, &result), &result);
        janet_buffer_deinit(&result);
    } else if (!(*env)->ExceptionCheck(env)) {
        throw_utf8(env, (const uint8_t *)bad, (int32_t)strlen(bad));
    }
    free(bytes);
    return out;
}

EXPORT jint JNI_OnLoad(JavaVM *jvm, void *reserved) {
    JNINativeMethod methods[3];
    JNIEnv *env;
    jclass local;

    (void)reserved;
    g_jvm = jvm;
    if ((*jvm)->GetEnv(jvm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) return JNI_ERR;
    if (!(local = (*env)->FindClass(env, "com/lukefaez/radiin/Vm"))) return JNI_ERR;
    g_vm_class = (jclass)(*env)->NewGlobalRef(env, local);
    (*env)->DeleteLocalRef(env, local);
    if (!g_vm_class) return JNI_ERR;
    if (!(g_host = (*env)->GetStaticMethodID(env, g_vm_class, "host", "([B)[B"))) return JNI_ERR;

    /* ISO C has no function-to-object pointer conversion; JNI requires one. */
    methods[0].name = "nativeInit";
    methods[0].signature = "()Z";
    methods[0].fnPtr = __extension__(void *) native_init;
    methods[1].name = "nativeLoad";
    methods[1].signature = "([B[B)[B";
    methods[1].fnPtr = __extension__(void *) native_load;
    methods[2].name = "nativeDispatch";
    methods[2].signature = "([B)[B";
    methods[2].fnPtr = __extension__(void *) native_dispatch;

    if ((*env)->RegisterNatives(env, g_vm_class, methods, 3) != JNI_OK) return JNI_ERR;
    return JNI_VERSION_1_6;
}
