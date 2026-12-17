/* One Janet VM, owned by one thread, with a watchdog so that a runaway macro
 * cannot take the system keyboard down with it. */
#define _POSIX_C_SOURCE 200809L

#include "rd.h"

#include <pthread.h>
#include <string.h>
#include <time.h>

#define RUN_BUDGET_MS 2000
#define LOAD_BUDGET_MS 10000

static struct {
    JanetVM *vm;
    JanetTable *env;
    JanetBuffer *errors;
    RdHostFn host;
    void *user;
    pthread_t watchdog;
    pthread_mutex_t lock;
    int64_t deadline; /* guarded by lock */
    bool fired;       /* guarded by lock */
    bool quit;        /* guarded by lock */
    bool watching;
    int depth;
} G;

static int64_t load_budget = LOAD_BUDGET_MS;

void rd_vm_set_load_budget(int64_t ms) { load_budget = ms; }

static int64_t monotonic_ms(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static void *watch(void *unused) {
    (void)unused;
    for (;;) {
        struct timespec nap;
        nap.tv_sec = 0;
        nap.tv_nsec = 100 * 1000000L;
        nanosleep(&nap, NULL);

        pthread_mutex_lock(&G.lock);
        if (G.quit) {
            pthread_mutex_unlock(&G.lock);
            return NULL;
        }
        if (G.deadline && !G.fired && monotonic_ms() > G.deadline) {
            G.fired = true;
            janet_interpreter_interrupt(G.vm);
        }
        pthread_mutex_unlock(&G.lock);
    }
}

static void enter(int64_t budget) {
    if (G.depth++) return;
    pthread_mutex_lock(&G.lock);
    G.deadline = monotonic_ms() + budget;
    G.fired = false;
    pthread_mutex_unlock(&G.lock);
}

static bool leave(void) {
    bool fired;
    if (--G.depth) return false;
    pthread_mutex_lock(&G.lock);
    G.deadline = 0;
    fired = G.fired;
    G.fired = false;
    if (fired) janet_interpreter_interrupt_handled(G.vm);
    pthread_mutex_unlock(&G.lock);
    return fired;
}

static bool fail(JanetBuffer *result, const char *what) {
    result->count = 0;
    janet_buffer_push_cstring(result, what);
    return false;
}

static Janet cfun_host(int32_t argc, Janet *argv) {
    JanetBuffer *req = janet_buffer(128);
    JanetBuffer *reply = janet_buffer(64);
    const char *err;
    Janet out;

    if (!G.host) janet_panic("no host attached");
    janet_buffer_push_u8(req, 6);
    janet_buffer_push_u32(req, (uint32_t)argc);
    for (int32_t i = 0; i < argc; i++)
        if ((err = rd_encode(req, argv[i])) != NULL) janet_panicf("host argument %d: %s", i, err);

    if (!G.host(G.user, req->data, req->count, reply))
        janet_panicv(janet_stringv(reply->data, reply->count));
    if ((err = rd_decode(reply->data, (size_t)reply->count, &out)) != NULL)
        janet_panicf("host reply: %s", err);
    return out;
}

static Janet cfun_monotonic(int32_t argc, Janet *argv) {
    (void)argv;
    janet_fixarity(argc, 0);
    return janet_wrap_number((double)monotonic_ms()); /* same base as SystemClock.uptimeMillis */
}

static Janet cfun_roundtrip(int32_t argc, Janet *argv) {
    JanetBuffer *b = janet_buffer(64);
    const char *err;
    Janet out;
    janet_fixarity(argc, 1);
    if ((err = rd_encode(b, argv[0])) != NULL) janet_panic(err);
    if ((err = rd_decode(b->data, (size_t)b->count, &out)) != NULL) janet_panic(err);
    return out;
}

static Janet cfun_decode(int32_t argc, Janet *argv) {
    JanetByteView view;
    const char *err;
    Janet out;
    janet_fixarity(argc, 1);
    view = janet_getbytes(argv, 0);
    if ((err = rd_decode(view.bytes, (size_t)view.len, &out)) != NULL) janet_panic(err);
    return out;
}

static const JanetReg cfuns[] = {
    {"rd/host", cfun_host, "(rd/host op & args)\n\nRaw host upcall; prefer `host`."},
    {"rd/uptime", cfun_monotonic, "(rd/uptime)\n\nMonotonic milliseconds."},
    {"rd/roundtrip", cfun_roundtrip, "(rd/roundtrip v)\n\nEncode then decode a value."},
    {"rd/decode", cfun_decode, "(rd/decode bytes)\n\nDecode one wire message."},
    {NULL, NULL, NULL},
};

bool rd_vm_init(RdHostFn host, void *user) {
    if (G.env) return true;
    if (janet_init() != 0) return false;

    G.vm = janet_local_vm();
    G.host = host;
    G.user = user;

    /* A child of the core environment, so reloading never damages the core. */
    G.env = janet_table(64);
    G.env->proto = janet_core_env(NULL);
    janet_gcroot(janet_wrap_table(G.env));

    /* Late binding everywhere: redefining any function at runtime takes effect. */
    janet_table_put(G.env, janet_ckeywordv("redef"), janet_wrap_true());

    G.errors = janet_buffer(256);
    janet_gcroot(janet_wrap_buffer(G.errors));
    janet_setdyn("err", janet_wrap_buffer(G.errors));

    janet_cfuns(G.env, NULL, cfuns);
    rd_register_stick(G.env);

    G.quit = false;
    pthread_mutex_init(&G.lock, NULL);
    G.watching = pthread_create(&G.watchdog, NULL, watch, NULL) == 0;
    return true;
}

void rd_vm_shutdown(void) {
    if (!G.env) return;
    if (G.watching) {
        pthread_mutex_lock(&G.lock);
        G.quit = true;
        pthread_mutex_unlock(&G.lock);
        pthread_join(G.watchdog, NULL);
    }
    pthread_mutex_destroy(&G.lock);
    janet_deinit();
    memset(&G, 0, sizeof G);
}

bool rd_vm_load(const char *name, const uint8_t *src, int32_t len, JanetBuffer *result) {
    Janet out;
    int status;
    if (!G.env) return fail(result, "VM is not running");

    G.errors->count = 0;
    enter(load_budget);
    status = janet_dobytes(G.env, src, len, name, &out);
    if (leave()) return fail(result, "Lisp took too long while loading and was interrupted");

    if (status == 0) return true;
    fail(result, name);
    janet_buffer_push_cstring(result, ": ");
    janet_buffer_push_bytes(result, G.errors->data, G.errors->count);
    if (!G.errors->count) janet_buffer_push_string(result, janet_to_string(out));
    return false;
}

/* A request is a list of arguments for the Lisp function `on-event`. */
bool rd_vm_dispatch(const uint8_t *req, int32_t len, JanetBuffer *result) {
    Janet message, handler = janet_wrap_nil(), out = janet_wrap_nil();
    const Janet *args;
    const char *err;
    int32_t argc;
    JanetFiber *fiber;
    JanetSignal signal;
    bool interrupted;

    if (!G.env) return fail(result, "VM is not running");
    if ((err = rd_decode(req, (size_t)len, &message)) != NULL) return fail(result, err);
    if (!janet_indexed_view(message, &args, &argc)) return fail(result, "event must be a list");

    janet_resolve(G.env, janet_csymbol("on-event"), &handler);
    if (!janet_checktype(handler, JANET_FUNCTION)) return fail(result, "on-event is not defined");

    fiber = janet_fiber(janet_unwrap_function(handler), 64, argc, args);
    if (!fiber) return fail(result, "on-event has the wrong arity");
    fiber->env = G.env;

    G.errors->count = 0;
    enter(RUN_BUDGET_MS);
    signal = janet_continue(fiber, janet_wrap_nil(), &out);
    interrupted = leave();

    if (interrupted) return fail(result, "Lisp took too long and was interrupted");
    if (signal != JANET_SIGNAL_OK) {
        janet_stacktrace(fiber, out);
        fail(result, "");
        janet_buffer_push_bytes(result, G.errors->data, G.errors->count);
        return false;
    }
    result->count = 0;
    if ((err = rd_encode(result, out)) != NULL) return fail(result, err);
    return true;
}
