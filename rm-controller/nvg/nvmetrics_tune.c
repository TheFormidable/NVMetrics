/* SPDX-License-Identifier: GPL-3.0-only */
/* nvmetrics_tune.c: power limit, temperature target, clock offsets and locked clocks through NVIDIA's NVML.
 * NOT INSTALLED AND NOT ACTIVE: NVML writes these only for root, and xnu-nvg admits no root process but Apple's and the
 * fan helper (native/nvg_root.h). Isaac approves the limits before it ever runs on the card. Nothing survives a reboot.
 *   nvmetrics-tune show | power <W> | temp <C> | offsets <core MHz> <mem MHz> | lock <min MHz> <max MHz> | reset */
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* our own limits, narrower than what the card allows */
#define CORE_MIN (-500)
#define CORE_MAX 200
#define MEM_MIN (-500)
#define MEM_MAX 1000
#define TEMP_MIN 65
#define TEMP_MAX 87
#define LOCK_MIN 210
#define ACOUSTIC 5                                       /* NVML_TEMPERATURE_THRESHOLD_ACOUSTIC_CURR */

typedef void *dev_t_;
struct offset { unsigned version; int type, pstate, mhz, min, max; };
static struct {
    int (*Init)(void), (*Handle)(unsigned, dev_t_ *), (*PowerRange)(dev_t_, unsigned *, unsigned *),
        (*PowerDefault)(dev_t_, unsigned *), (*Power)(dev_t_, unsigned *), (*SetPower)(dev_t_, unsigned),
        (*Threshold)(dev_t_, int, unsigned *), (*SetThreshold)(dev_t_, int, int *), (*Offsets)(dev_t_, struct offset *),
        (*SetOffsets)(dev_t_, struct offset *), (*Lock)(dev_t_, unsigned, unsigned), (*Unlock)(dev_t_),
        (*MaxClock)(dev_t_, int, unsigned *);
} n;
static dev_t_ dev;

static int nvml_up(void)
{
    const char *path = getenv("NVMETRICS_NVML");
    if (!path) { fprintf(stderr, "tune: falta NVMETRICS_NVML\n"); return -1; }
    void *h = dlopen(path, RTLD_NOW);
    if (!h) { fprintf(stderr, "tune: sin NVML en %s\n", path); return -1; }
#define SYM(f, name) do { *(void **)&n.f = dlsym(h, name); if (!n.f) { fprintf(stderr, "tune: NVML sin %s\n", name); return -1; } } while (0)
    SYM(Init, "nvmlInit_v2"); SYM(Handle, "nvmlDeviceGetHandleByIndex_v2");
    SYM(PowerRange, "nvmlDeviceGetPowerManagementLimitConstraints");
    SYM(PowerDefault, "nvmlDeviceGetPowerManagementDefaultLimit"); SYM(Power, "nvmlDeviceGetEnforcedPowerLimit");
    SYM(SetPower, "nvmlDeviceSetPowerManagementLimit"); SYM(Threshold, "nvmlDeviceGetTemperatureThreshold");
    SYM(SetThreshold, "nvmlDeviceSetTemperatureThreshold"); SYM(Offsets, "nvmlDeviceGetClockOffsets");
    SYM(SetOffsets, "nvmlDeviceSetClockOffsets"); SYM(Lock, "nvmlDeviceSetGpuLockedClocks");
    SYM(Unlock, "nvmlDeviceResetGpuLockedClocks"); SYM(MaxClock, "nvmlDeviceGetMaxClockInfo");
#undef SYM
    return n.Init() || n.Handle(0, &dev) ? -1 : 0;
}

static int number(const char *s, long low, long high, long *out)
{
    char *end;
    long v = strtol(s, &end, 10);
    if (end == s || *end || v < low || v > high) { fprintf(stderr, "tune: %s fuera de %ld..%ld\n", s, low, high); return -1; }
    *out = v;
    return 0;
}

static int done(const char *what, int rc)
{
    if (rc) fprintf(stderr, "tune: %s: la NVML lo rechaza (%d)\n", what, rc);
    else printf("%s: hecho\n", what);
    return rc != 0;
}

static int offset(int type, int mhz)
{
    struct offset o = { (unsigned)sizeof o | 1u << 24, type, 0, 0, 0, 0 };
    if (n.Offsets(dev, &o)) return -1;
    if (mhz < o.min || mhz > o.max) return -2;
    o.mhz = mhz;
    return n.SetOffsets(dev, &o);
}

static void show(void)
{
    unsigned a = 0, b = 0;
    if (!n.PowerRange(dev, &a, &b)) printf("potencia: %u..%u W\n", a / 1000, b / 1000);
    if (!n.Power(dev, &a)) printf("limite actual: %u W\n", a / 1000);
    if (!n.Threshold(dev, ACOUSTIC, &a)) printf("temperatura objetivo: %u C\n", a);
    for (int type = 0; type <= 2; type += 2) {
        struct offset o = { (unsigned)sizeof o | 1u << 24, type, 0, 0, 0, 0 };
        if (!n.Offsets(dev, &o)) printf("desfase %s: %d MHz\n", type ? "memoria" : "nucleo", o.mhz);
    }
}

int main(int argc, char **argv)
{
    const char *cmd = argc > 1 ? argv[1] : "";
    int args = !strcmp(cmd, "show") || !strcmp(cmd, "reset") ? 0 : !strcmp(cmd, "power") || !strcmp(cmd, "temp") ? 1
             : !strcmp(cmd, "offsets") || !strcmp(cmd, "lock") ? 2 : -1;
    if (args < 0 || argc != args + 2) { fprintf(stderr, "uso: nvmetrics-tune show|power W|temp C|offsets NUCLEO MEM|lock MIN MAX|reset\n"); return 2; }
    if (nvml_up()) return 2;
    long x = 0, y = 0;
    unsigned low = 0, high = 0;
    if (!strcmp(cmd, "show")) { show(); return 0; }
    if (!strcmp(cmd, "power")) {
        if (n.PowerRange(dev, &low, &high) || number(argv[2], low / 1000, high / 1000, &x)) return 1;
        return done("limite de potencia", n.SetPower(dev, (unsigned)x * 1000));
    }
    if (!strcmp(cmd, "temp")) {
        if (number(argv[2], TEMP_MIN, TEMP_MAX, &x)) return 1;
        if (!n.Threshold(dev, ACOUSTIC, &low)) printf("antes: %u C\n", low);
        int c = (int)x;
        return done("temperatura objetivo", n.SetThreshold(dev, ACOUSTIC, &c));
    }
    if (!strcmp(cmd, "offsets")) {
        if (number(argv[2], CORE_MIN, CORE_MAX, &x) || number(argv[3], MEM_MIN, MEM_MAX, &y)) return 1;
        int bad = done("desfase de nucleo", offset(0, (int)x));
        return bad | done("desfase de memoria", offset(2, (int)y));
    }
    if (!strcmp(cmd, "lock")) {
        if (n.MaxClock(dev, 0, &high) || number(argv[2], LOCK_MIN, high, &x) || number(argv[3], x, high, &y)) return 1;
        return done("relojes fijados", n.Lock(dev, (unsigned)x, (unsigned)y));
    }
    int bad = 0;                                         /* reset; the temperature target goes back at the next boot */
    if (!n.PowerDefault(dev, &low)) bad |= done("limite de fabrica", n.SetPower(dev, low));
    bad |= done("desfase de nucleo a 0", offset(0, 0));
    bad |= done("desfase de memoria a 0", offset(2, 0));
    bad |= done("relojes libres", n.Unlock(dev));
    return bad;
}
