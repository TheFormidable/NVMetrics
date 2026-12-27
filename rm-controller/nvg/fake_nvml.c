/* Stand-in for libnvidia-ml: fixed readings; FAKE_NVML_NOFANRPM makes the RPM query unsupported. */
#include <stdlib.h>
#include <unistd.h>
#include <string.h>
int nvmlInit_v2(void) { if (getenv("FAKE_NVML_NOISY")) (void)!write(1, "runtime noise\n", 14); return 0; }
int nvmlShutdown(void) { return 0; }
int nvmlDeviceGetHandleByIndex_v2(unsigned i, void **d) { *d = (void *)1; return i ? 2 : 0; }
int nvmlDeviceGetTemperature(void *d, int s, unsigned *v) { (void)d; (void)s; *v = 59; return 0; }
int nvmlDeviceGetPowerUsage(void *d, unsigned *v) { (void)d; *v = 48280; return 0; }
int nvmlDeviceGetEnforcedPowerLimit(void *d, unsigned *v) { (void)d; *v = 130000; return 0; }
int nvmlDeviceGetClockInfo(void *d, int t, unsigned *v) { (void)d; if (t == 1) return 3; *v = t == 0 ? 2500 : t == 2 ? 10000 : 1900; return 0; }
int nvmlDeviceGetPerformanceState(void *d, int *p) { (void)d; *p = 2; return 0; }
struct util { unsigned gpu, memory; };
int nvmlDeviceGetUtilizationRates(void *d, struct util *u) { (void)d; u->gpu = 37; u->memory = 12; return 0; }
int nvmlDeviceGetEncoderUtilization(void *d, unsigned *v, unsigned *p) { (void)d; (void)p; *v = 1; return 0; }
int nvmlDeviceGetDecoderUtilization(void *d, unsigned *v, unsigned *p) { (void)d; (void)v; (void)p; return 3; }
int nvmlDeviceGetCurrentClocksThrottleReasons(void *d, unsigned long long *r) { (void)d; *r = 0x421; return 0; }
struct mem { unsigned long long total, free, used; };
int nvmlDeviceGetMemoryInfo(void *d, struct mem *m) { (void)d; m->total = 8192ull << 20; m->used = 1024ull << 20; m->free = m->total - m->used; return 0; }
int nvmlDeviceGetNumFans(void *d, unsigned *n) { (void)d; *n = 2; return 0; }
struct fan { unsigned version, fan, speed; };
int nvmlDeviceGetFanSpeedRPM(void *d, struct fan *f)
{
    (void)d;
    if (getenv("FAKE_NVML_NOFANRPM")) return 3;
    if (f->version != (sizeof *f | 1u << 24)) return 2;
    f->speed = getenv("FAKE_NVML_STOPPED") ? 0 : f->fan ? 1209 : 1210;
    return 0;
}
struct field { unsigned id, scope; long long ts, latency; unsigned type; int rc; unsigned long long value; };
int nvmlDeviceGetFieldValues(void *d, int n, struct field *f)
{
    (void)d;
    if (n != 1 || (f->id != 82 && f->id != 185 && f->id != 186)) return 2;
    f->type = 1; f->rc = 0; f->value = f->id == 82 ? 80 : f->id == 185 ? 48240 : 51500;   /* NVML_VALUE_TYPE_UNSIGNED_INT */
    if (f->id == 186 && getenv("FAKE_NVML_NOINSTANT")) f->rc = 3;
    return 0;
}
int nvmlDeviceGetFanSpeed_v2(void *d, unsigned f, unsigned *v) { (void)d; (void)f; *v = 30; return 0; }
int nvmlDeviceGetPowerManagementLimitConstraints(void *d, unsigned *a, unsigned *b) { (void)d; *a = 100000; *b = 130000; return 0; }
int nvmlDeviceGetTemperatureThreshold(void *d, int t, unsigned *v) { (void)d; *v = t == 0 ? 92 : t == 1 ? 89 : 87; return 0; }
int nvmlDeviceGetCurrPcieLinkGeneration(void *d, unsigned *v) { (void)d; *v = 4; return 0; }
int nvmlDeviceGetCurrPcieLinkWidth(void *d, unsigned *v) { (void)d; *v = 8; return 0; }
struct offset { unsigned version; int type, pstate, mhz, min, max; };
int nvmlDeviceGetClockOffsets(void *d, struct offset *c)
{
    (void)d;
    if (c->version != (sizeof *c | 1u << 24) || c->pstate) return 2;
    c->mhz = 0; c->min = c->type ? -2000 : -1000; c->max = c->type ? 6000 : 1000;
    return 0;
}
