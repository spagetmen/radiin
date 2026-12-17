#include "rd.h"

#include <math.h>
#include <string.h>

#define RD_DEGREES_PER_RADIAN 57.295779513082320876798
#define RD_MIN_SEPARATION 15.0

static double angular_distance(double a, double b) {
    double d = fmod(fabs(a - b), 360.0);
    return d > 180.0 ? 360.0 - d : d;
}

int rd_stick_nearest(const RdStickConfig *cfg, double degrees) {
    int best = 0;
    double best_d = 361.0;
    for (int i = 0; i < cfg->n; i++) {
        double d = angular_distance(degrees, cfg->center[i]);
        if (d < best_d) {
            best_d = d;
            best = i;
        }
    }
    return best;
}

void rd_stick_reset(RdStick *s) {
    s->sector = RD_NONE;
    s->pending = RD_NONE;
    s->engaged_at = 0.0;
    s->pending_at = 0.0;
    s->released_at = -1e12;
    s->deadline = -1.0;
    s->x = s->y = 0.0;
}

void rd_stick_init(RdStick *s) {
    RdStickConfig *c = &s->cfg;
    memset(s, 0, sizeof *s);
    c->n = RD_MAX_SECTORS;
    for (int i = 0; i < c->n; i++) c->center[i] = i * 360.0 / c->n;
    c->engage = 0.60;
    c->release = 0.35;
    c->hysteresis = 4.0;
    c->flick_ms = 70.0;
    c->settle_ms = 25.0;
    c->rebound_ms = 45.0;
    c->rebound_radius = 0.90;
    c->scale = 1.0;
    rd_stick_reset(s);
}

/* Written as positive assertions so that NaN fails every one of them. */
bool rd_stick_configure(RdStick *s, const RdStickConfig *c) {
    if (c->n < RD_MIN_SECTORS || c->n > RD_MAX_SECTORS) return false;
    if (!(c->release > 0.0 && c->release < c->engage && c->engage <= 1.0)) return false;
    if (!(c->scale >= 0.2 && c->scale <= 2.0)) return false;
    if (!(fabs(c->cx) < 0.5 && fabs(c->cy) < 0.5)) return false;
    if (!(c->hysteresis >= 0.0 && c->hysteresis <= 20.0)) return false;
    if (!(c->flick_ms >= 0.0 && c->settle_ms >= 0.0 && c->rebound_ms >= 0.0)) return false;
    if (!(c->rebound_radius >= 0.0 && c->rebound_radius <= 2.0)) return false;
    for (int i = 0; i < c->n; i++) {
        if (!isfinite(c->center[i])) return false;
        for (int j = 0; j < i; j++)
            if (angular_distance(c->center[i], c->center[j]) < RD_MIN_SEPARATION) return false;
    }
    s->cfg = *c;
    rd_stick_reset(s);
    return true;
}

static int update(RdStick *s, double now) {
    const RdStickConfig *c = &s->cfg;
    double x = (s->x - c->cx) / c->scale;
    double y = (s->y - c->cy) / c->scale;
    double r = sqrt(x * x + y * y);

    s->deadline = -1.0;

    if (r < c->release) {
        if (s->sector != RD_NONE) s->released_at = now;
        s->sector = RD_NONE;
        s->pending = RD_NONE;
        return s->sector;
    }
    /* Between the radii the sector is latched: the angle of a stick that is
     * springing back is noise, and following it would corrupt the chord. */
    if (r < c->engage) {
        s->pending = RD_NONE;
        return s->sector;
    }

    double deg = atan2(x, -y) * RD_DEGREES_PER_RADIAN;
    int near = rd_stick_nearest(c, deg);

    if (s->sector == RD_NONE) {
        double unlock = s->released_at + c->rebound_ms;
        if (now < unlock && r < c->rebound_radius) {
            s->deadline = unlock;
            return s->sector;
        }
        s->sector = near;
        s->pending = RD_NONE;
        s->engaged_at = now;
        return s->sector;
    }

    /* Moving a boundary by h changes the difference of distances by 2h. */
    if (near == s->sector ||
        angular_distance(deg, c->center[s->sector]) - angular_distance(deg, c->center[near]) <
            2.0 * c->hysteresis) {
        s->pending = RD_NONE;
        return s->sector;
    }

    /* A flick toward a diagonal often crosses a cardinal on the way out. */
    if (now - s->engaged_at < c->flick_ms) {
        s->sector = near;
        s->pending = RD_NONE;
        return s->sector;
    }

    if (near != s->pending) {
        s->pending = near;
        s->pending_at = now;
    }
    if (now >= s->pending_at + c->settle_ms) {
        s->sector = near;
        s->pending = RD_NONE;
    } else {
        /* A stick held still sends no more events, so someone must call tick. */
        s->deadline = s->pending_at + c->settle_ms;
    }
    return s->sector;
}

int rd_stick_feed(RdStick *s, double x, double y, double now_ms) {
    if (!isfinite(x) || !isfinite(y) || !isfinite(now_ms)) return s->sector;
    s->x = x;
    s->y = y;
    return update(s, now_ms);
}

int rd_stick_tick(RdStick *s, double now_ms) {
    return isfinite(now_ms) ? update(s, now_ms) : s->sector;
}

/* ---- Janet bindings ---- */

static const JanetAbstractType stick_type = {"rd/stick", JANET_ATEND_NAME};

static RdStick *get_stick(const Janet *argv, int32_t n) {
    return (RdStick *)janet_getabstract(argv, n, &stick_type);
}

static Janet sector_value(int sector) {
    return sector == RD_NONE ? janet_wrap_nil() : janet_wrap_number((double)sector);
}

static double option(Janet dict, const char *key, double fallback) {
    Janet v = janet_get(dict, janet_ckeywordv(key));
    if (janet_checktype(v, JANET_NIL)) return fallback;
    if (!janet_checktype(v, JANET_NUMBER)) janet_panicf("stick option :%s must be a number", key);
    return janet_unwrap_number(v);
}

static Janet cfun_stick(int32_t argc, Janet *argv) {
    (void)argv;
    janet_fixarity(argc, 0);
    RdStick *s = (RdStick *)janet_abstract(&stick_type, sizeof(RdStick));
    rd_stick_init(s);
    return janet_wrap_abstract(s);
}

static Janet cfun_configure(int32_t argc, Janet *argv) {
    janet_fixarity(argc, 2);
    RdStick *s = get_stick(argv, 0);
    Janet d = argv[1];
    RdStickConfig c = s->cfg;
    const Janet *list = NULL;
    int32_t n = 0;

    (void)janet_getdictionary(argv, 1);
    if (!janet_indexed_view(janet_get(d, janet_ckeywordv("centers")), &list, &n) ||
        n < RD_MIN_SECTORS || n > RD_MAX_SECTORS)
        janet_panicf("a stick needs %d to %d :centers", RD_MIN_SECTORS, RD_MAX_SECTORS);

    c.n = (int)n;
    for (int32_t i = 0; i < n; i++) {
        if (!janet_checktype(list[i], JANET_NUMBER)) janet_panic(":centers must be numbers");
        c.center[i] = janet_unwrap_number(list[i]);
    }
    c.engage = option(d, "engage", c.engage);
    c.release = option(d, "release", c.release);
    c.hysteresis = option(d, "hysteresis", c.hysteresis);
    c.flick_ms = option(d, "flick-ms", c.flick_ms);
    c.settle_ms = option(d, "settle-ms", c.settle_ms);
    c.rebound_ms = option(d, "rebound-ms", c.rebound_ms);
    c.rebound_radius = option(d, "rebound-radius", c.rebound_radius);
    c.cx = option(d, "cx", c.cx);
    c.cy = option(d, "cy", c.cy);
    c.scale = option(d, "scale", c.scale);

    if (!rd_stick_configure(s, &c))
        janet_panicf("invalid stick tuning (release < engage, centers %d+ degrees apart)",
                     (int)RD_MIN_SEPARATION);
    return argv[0];
}

static Janet cfun_feed(int32_t argc, Janet *argv) {
    janet_fixarity(argc, 4);
    return sector_value(rd_stick_feed(get_stick(argv, 0), janet_getnumber(argv, 1),
                                      janet_getnumber(argv, 2), janet_getnumber(argv, 3)));
}

static Janet cfun_tick(int32_t argc, Janet *argv) {
    janet_fixarity(argc, 2);
    return sector_value(rd_stick_tick(get_stick(argv, 0), janet_getnumber(argv, 1)));
}

static Janet cfun_deadline(int32_t argc, Janet *argv) {
    janet_fixarity(argc, 1);
    RdStick *s = get_stick(argv, 0);
    return s->deadline < 0.0 ? janet_wrap_nil() : janet_wrap_number(s->deadline);
}

static Janet cfun_reset(int32_t argc, Janet *argv) {
    janet_fixarity(argc, 1);
    rd_stick_reset(get_stick(argv, 0));
    return janet_wrap_nil();
}

static const JanetReg cfuns[] = {
    {"rd/stick", cfun_stick, "(rd/stick)\n\nCreate a stick recognizer."},
    {"rd/stick-config", cfun_configure,
     "(rd/stick-config stick opts)\n\nSet :centers (4-8 angles, 0 = up, clockwise) and tuning."},
    {"rd/stick-feed", cfun_feed, "(rd/stick-feed stick x y ms)\n\nReturn the latched sector, or nil."},
    {"rd/stick-tick", cfun_tick, "(rd/stick-tick stick ms)\n\nAdvance time without a new sample."},
    {"rd/stick-deadline", cfun_deadline,
     "(rd/stick-deadline stick)\n\nWhen rd/stick-tick must next be called, or nil."},
    {"rd/stick-reset", cfun_reset, "(rd/stick-reset stick)\n\nReturn to neutral."},
    {NULL, NULL, NULL},
};

void rd_register_stick(JanetTable *env) { janet_cfuns(env, NULL, cfuns); }
