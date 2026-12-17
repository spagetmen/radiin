/* Radiin native core: everything that is not policy. Policy lives in lisp/. */
#ifndef RD_H
#define RD_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "janet.h"

/* ---- stick: turns raw deflection into a stable sector ---- */

#define RD_MAX_SECTORS 8
#define RD_MIN_SECTORS 4
#define RD_NONE (-1)

typedef struct {
    int n;
    double center[RD_MAX_SECTORS]; /* degrees, 0 = up, clockwise */
    double engage;                 /* radius that enters a sector */
    double release;                /* radius that leaves it */
    double hysteresis;             /* degrees past a boundary before switching */
    double flick_ms;               /* sector changes are immediate this long after engage */
    double settle_ms;              /* afterwards a new sector must persist this long */
    double rebound_ms;             /* spring-back lockout after release */
    double rebound_radius;         /* ...unless the deflection is at least this large */
    double cx, cy;                 /* rest position */
    double scale;                  /* radius at full physical deflection */
} RdStickConfig;

typedef struct {
    RdStickConfig cfg;
    int sector;
    int pending;
    double engaged_at;
    double pending_at;
    double released_at;
    double deadline; /* when time alone will change the answer, or < 0 */
    double x, y;
} RdStick;

void rd_stick_init(RdStick *s);
void rd_stick_reset(RdStick *s);
bool rd_stick_configure(RdStick *s, const RdStickConfig *cfg);
int rd_stick_feed(RdStick *s, double x, double y, double now_ms);
int rd_stick_tick(RdStick *s, double now_ms);
int rd_stick_nearest(const RdStickConfig *cfg, double degrees);

/* ---- codec: the only data format that crosses the language boundary ---- */

#define RD_MAX_DEPTH 64
#define RD_MAX_MESSAGE (16 * 1024 * 1024)

const char *rd_encode(JanetBuffer *out, Janet value);
const char *rd_decode(const uint8_t *bytes, size_t len, Janet *out);

/* ---- vm ---- */

/* Host upcall: append the encoded reply to `reply`; on failure return false
 * and append a UTF-8 message instead. */
typedef bool (*RdHostFn)(void *user, const uint8_t *req, int32_t len, JanetBuffer *reply);

bool rd_vm_init(RdHostFn host, void *user);
void rd_vm_shutdown(void);
void rd_vm_set_load_budget(int64_t ms);

/* Results are appended to `result` with the same convention as RdHostFn. */
bool rd_vm_load(const char *name, const uint8_t *src, int32_t len, JanetBuffer *result);
bool rd_vm_dispatch(const uint8_t *req, int32_t len, JanetBuffer *result);

void rd_register_stick(JanetTable *env);

#endif
