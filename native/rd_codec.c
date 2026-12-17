/* Tagged little-endian values:
 *   0 nil   1 false   2 true   3 f64   4 string   5 keyword   6 list   7 map
 * Functions never cross; Lisp hands out integer callback ids instead. */
#include "rd.h"

#include <string.h>

enum { T_NIL, T_FALSE, T_TRUE, T_NUMBER, T_STRING, T_KEYWORD, T_LIST, T_MAP };

static void put_bytes(JanetBuffer *out, uint8_t tag, const uint8_t *bytes, int32_t len) {
    janet_buffer_push_u8(out, tag);
    janet_buffer_push_u32(out, (uint32_t)len);
    if (len > 0) janet_buffer_push_bytes(out, bytes, len);
}

static const char *encode(JanetBuffer *out, Janet v, int depth) {
    const char *err;
    const uint8_t *bytes;
    const Janet *items;
    const JanetKV *kvs;
    int32_t len, cap;

    if (depth > RD_MAX_DEPTH) return "value is too deep or cyclic";
    if (out->count > RD_MAX_MESSAGE) return "message is too large";

    switch (janet_type(v)) {
    case JANET_NIL:
        janet_buffer_push_u8(out, T_NIL);
        return NULL;
    case JANET_BOOLEAN:
        janet_buffer_push_u8(out, janet_unwrap_boolean(v) ? T_TRUE : T_FALSE);
        return NULL;
    case JANET_NUMBER: {
        double d = janet_unwrap_number(v);
        uint64_t bits;
        memcpy(&bits, &d, sizeof bits);
        janet_buffer_push_u8(out, T_NUMBER);
        janet_buffer_push_u64(out, bits);
        return NULL;
    }
    case JANET_STRING:
    case JANET_SYMBOL:
    case JANET_KEYWORD:
    case JANET_BUFFER:
        janet_bytes_view(v, &bytes, &len);
        if (len > RD_MAX_MESSAGE - out->count) return "message is too large";
        put_bytes(out, janet_checktype(v, JANET_KEYWORD) ? T_KEYWORD : T_STRING, bytes, len);
        return NULL;
    case JANET_ARRAY:
    case JANET_TUPLE:
        janet_indexed_view(v, &items, &len);
        janet_buffer_push_u8(out, T_LIST);
        janet_buffer_push_u32(out, (uint32_t)len);
        for (int32_t i = 0; i < len; i++)
            if ((err = encode(out, items[i], depth + 1)) != NULL) return err;
        return NULL;
    case JANET_TABLE:
    case JANET_STRUCT:
        janet_dictionary_view(v, &kvs, &len, &cap);
        janet_buffer_push_u8(out, T_MAP);
        janet_buffer_push_u32(out, (uint32_t)len);
        for (const JanetKV *kv = NULL; (kv = janet_dictionary_next(kvs, cap, kv)) != NULL;) {
            if ((err = encode(out, kv->key, depth + 1)) != NULL) return err;
            if ((err = encode(out, kv->value, depth + 1)) != NULL) return err;
        }
        return NULL;
    default:
        return "only data can cross to the host (register functions with `callback`)";
    }
}

const char *rd_encode(JanetBuffer *out, Janet value) { return encode(out, value, 0); }

typedef struct {
    const uint8_t *p;
    size_t left;
} Reader;

static bool read_u32(Reader *r, uint32_t *v) {
    if (r->left < 4) return false;
    *v = (uint32_t)r->p[0] | (uint32_t)r->p[1] << 8 | (uint32_t)r->p[2] << 16 |
         (uint32_t)r->p[3] << 24;
    r->p += 4;
    r->left -= 4;
    return true;
}

static const char *decode(Reader *r, Janet *out, int depth) {
    const char *err;
    uint32_t n;
    uint8_t tag;

    if (depth > RD_MAX_DEPTH) return "message is too deep";
    if (r->left < 1) return "message is truncated";
    tag = *r->p++;
    r->left--;

    switch (tag) {
    case T_NIL:
        *out = janet_wrap_nil();
        return NULL;
    case T_FALSE:
    case T_TRUE:
        *out = janet_wrap_boolean(tag == T_TRUE);
        return NULL;
    case T_NUMBER: {
        uint64_t bits = 0;
        double d;
        if (r->left < 8) return "message is truncated";
        for (int i = 7; i >= 0; i--) bits = bits << 8 | r->p[i];
        r->p += 8;
        r->left -= 8;
        memcpy(&d, &bits, sizeof d);
        *out = janet_wrap_number_safe(d); /* arbitrary NaN bits would forge a pointer */
        return NULL;
    }
    case T_STRING:
    case T_KEYWORD:
        if (!read_u32(r, &n) || n > r->left) return "message is truncated";
        *out = tag == T_STRING ? janet_stringv(r->p, (int32_t)n) : janet_keywordv(r->p, (int32_t)n);
        r->p += n;
        r->left -= n;
        return NULL;
    case T_LIST: {
        /* Every element takes at least a byte, which bounds the allocation. */
        if (!read_u32(r, &n) || n > r->left) return "bad list length";
        JanetArray *a = janet_array((int32_t)n);
        for (uint32_t i = 0; i < n; i++) {
            Janet item;
            if ((err = decode(r, &item, depth + 1)) != NULL) return err;
            janet_array_push(a, item);
        }
        *out = janet_wrap_array(a);
        return NULL;
    }
    case T_MAP: {
        if (!read_u32(r, &n) || n > r->left / 2) return "bad map length";
        JanetTable *t = janet_table((int32_t)n);
        for (uint32_t i = 0; i < n; i++) {
            Janet k, v;
            if ((err = decode(r, &k, depth + 1)) != NULL) return err;
            if ((err = decode(r, &v, depth + 1)) != NULL) return err;
            if (!janet_checktype(k, JANET_NIL)) janet_table_put(t, k, v);
        }
        *out = janet_wrap_table(t);
        return NULL;
    }
    default:
        return "unknown tag";
    }
}

const char *rd_decode(const uint8_t *bytes, size_t len, Janet *out) {
    Reader r;
    const char *err;
    if (len > RD_MAX_MESSAGE) return "message is too large";
    r.p = bytes;
    r.left = len;
    if ((err = decode(&r, out, 0)) != NULL) return err;
    return r.left ? "message has trailing bytes" : NULL;
}
