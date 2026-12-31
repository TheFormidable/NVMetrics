/* nvmetrics_nvml.c: nvmetrics-agent for the xnu-nvg driver. Read only: every number comes from NVIDIA's own NVML
 * (libnvidia-ml.dylib of xnu-nvg), printed as the same JSON line the app already reads (app/Sample.swift). A query
 * NVML does not answer prints null, never a zero that looks like a reading.
 *   nvmetrics-agent watch <ms> [--control]      NVMETRICS_NVML=<path> picks the library */
#define _DEFAULT_SOURCE
#define _GNU_SOURCE   /* dladdr on the Linux test build */
#include <dlfcn.h>
#include <math.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>
#ifdef __APPLE__
#include <mach/mach.h>
#include <sys/sysctl.h>
#endif
#include "../agent/monitor_interval.h"
#ifdef NVG_RUSD
void rusd_temps(double *mem, double *board);         /* rusd_xnvg.c */
#else
static void rusd_temps(double *mem, double *board) { *mem = *board = NAN; }
#endif

typedef void *dev_t_;
struct util { unsigned gpu, memory; };
struct mem { unsigned long long total, free, used; };
struct fan { unsigned version, fan, speed; };                                        /* nvmlFanSpeedInfo_v1_t */
struct field { unsigned id, scope; long long ts, latency; unsigned type; int rc; unsigned long long value; }; /* nvmlFieldValue_t */

static struct {
    int (*Init)(void), (*Handle)(unsigned, dev_t_ *), (*Temp)(dev_t_, int, unsigned *), (*Power)(dev_t_, unsigned *),
        (*Limit)(dev_t_, unsigned *), (*Clock)(dev_t_, int, unsigned *), (*Pstate)(dev_t_, int *),
        (*Util)(dev_t_, struct util *), (*Enc)(dev_t_, unsigned *, unsigned *), (*Dec)(dev_t_, unsigned *, unsigned *),
        (*Reasons)(dev_t_, unsigned long long *), (*Mem)(dev_t_, struct mem *), (*NumFans)(dev_t_, unsigned *),
        (*FanRpm)(dev_t_, struct fan *), (*Fields)(dev_t_, int, struct field *);
} n;
struct offset { unsigned version; int type, pstate, mhz, min, max; };                   /* nvmlClockOffset_v1_t */
/* extra readings: a library without one of these prints null for it, it does not stop the agent */
static struct {
    int (*FanPct)(dev_t_, unsigned, unsigned *), (*LimitRange)(dev_t_, unsigned *, unsigned *),
        (*LimitDefault)(dev_t_, unsigned *), (*Threshold)(dev_t_, int, unsigned *), (*MaxClock)(dev_t_, int, unsigned *),
        (*Offsets)(dev_t_, struct offset *), (*PcieGen)(dev_t_, unsigned *), (*PcieWidth)(dev_t_, unsigned *),
        (*Energy)(dev_t_, unsigned long long *);
} o;
static char fixed[512];           /* what the card allows: asked once, repeated in every line */
static dev_t_ dev;
static FILE *out;                 /* the real stdout: whatever the driver's runtime prints goes to stderr */

static void *open_nvml(void)
{
    const char *e = getenv("NVMETRICS_NVML"), *home = getenv("HOME");
    if (e) return dlopen(e, RTLD_NOW);
    static const char *const dirs[] = { "xnu-nvg/build", "xnu-nvg-work/cuda/build", "xnu-nvg-motores/xnu-nvg/build" };
    for (size_t i = 0; home && i < sizeof dirs / sizeof *dirs; i++) {
        char path[1024];
        snprintf(path, sizeof path, "%s/%s/libnvidia-ml.dylib", home, dirs[i]);
        void *h = dlopen(path, RTLD_NOW);
        if (h) return h;
    }
    return NULL;
}

static void read_fixed(void);
#include "nvmetrics_volt.h"

static int nvml_up(void)
{
    /* the installed driver's runtime, not whatever an older build left beside the NVML library: it matches the loaded
     * kexts and lets the GPU drop to P8 with this reader alive */
    static const char installed[] = "/Library/GPUBundles/NVGMetal.bundle/Contents/MacOS/libnvg_vulkan.dylib";
    if (!access(installed, R_OK)) setenv("NVG_CUDA_RUNTIME", installed, 0);
    void *h = open_nvml();
    if (!h) { fprintf(stderr, "nvmetrics-agent: no encuentro libnvidia-ml.dylib (NVML); ejecuta: xnvg cuda\n"); return -1; }
#define SYM(f, name) do { *(void **)&n.f = dlsym(h, name); \
        if (!n.f) { fprintf(stderr, "nvmetrics-agent: NVML sin %s\n", name); return -1; } } while (0)
    SYM(Init, "nvmlInit_v2"); SYM(Handle, "nvmlDeviceGetHandleByIndex_v2"); SYM(Temp, "nvmlDeviceGetTemperature");
    SYM(Power, "nvmlDeviceGetPowerUsage"); SYM(Limit, "nvmlDeviceGetEnforcedPowerLimit");
    SYM(Clock, "nvmlDeviceGetClockInfo"); SYM(Pstate, "nvmlDeviceGetPerformanceState");
    SYM(Util, "nvmlDeviceGetUtilizationRates"); SYM(Enc, "nvmlDeviceGetEncoderUtilization");
    SYM(Dec, "nvmlDeviceGetDecoderUtilization"); SYM(Reasons, "nvmlDeviceGetCurrentClocksThrottleReasons");
    SYM(Mem, "nvmlDeviceGetMemoryInfo"); SYM(NumFans, "nvmlDeviceGetNumFans");
    SYM(FanRpm, "nvmlDeviceGetFanSpeedRPM"); SYM(Fields, "nvmlDeviceGetFieldValues");
#undef SYM
#define OPT(f, name) *(void **)&o.f = dlsym(h, name)
    OPT(FanPct, "nvmlDeviceGetFanSpeed_v2"); OPT(LimitRange, "nvmlDeviceGetPowerManagementLimitConstraints");
    OPT(LimitDefault, "nvmlDeviceGetPowerManagementDefaultLimit"); OPT(Threshold, "nvmlDeviceGetTemperatureThreshold");
    OPT(MaxClock, "nvmlDeviceGetMaxClockInfo"); OPT(Offsets, "nvmlDeviceGetClockOffsets");
    OPT(PcieGen, "nvmlDeviceGetCurrPcieLinkGeneration"); OPT(PcieWidth, "nvmlDeviceGetCurrPcieLinkWidth");
    OPT(Energy, "nvmlDeviceGetTotalEnergyConsumption");
#undef OPT
    int rc = n.Init();
    if (!rc) rc = n.Handle(0, &dev);
    if (rc) { fprintf(stderr, "nvmetrics-agent: NVML no responde (%d); ¿driver cargado?\n", rc); return -1; }
    read_fixed();
    Dl_info at;
    volt_up(dladdr((void *)(uintptr_t)n.Init, &at) ? at.dli_fname : NULL);
    return 0;
}

static void add(const char *key, int ok, double v)
{
    size_t l = strlen(fixed);
    if (ok) snprintf(fixed + l, sizeof fixed - l, ",\"%s\":%.10g", key, v);
}

/* limits and ranges of the card (read only); missing keys mean the card or the library does not answer */
static void read_fixed(void)
{
    unsigned a = 0, b = 0;
    int ok = o.LimitRange && !o.LimitRange(dev, &a, &b);
    add("power_min_w", ok, a / 1000.0); add("power_max_w", ok, b / 1000.0);
    ok = o.LimitDefault && !o.LimitDefault(dev, &a);
    add("power_default_w", ok, a / 1000.0);
    static const struct { const char *key; int type; } th[] = { { "temp_shutdown_c", 0 }, { "temp_slowdown_c", 1 }, { "temp_max_c", 3 } };
    for (int i = 0; o.Threshold && i < 3; i++) { ok = !o.Threshold(dev, th[i].type, &a); add(th[i].key, ok, a); }
    ok = o.MaxClock && !o.MaxClock(dev, 0, &a); add("clock_gpu_max_mhz", ok, a);
    ok = o.MaxClock && !o.MaxClock(dev, 2, &a); add("clock_mem_max_mhz", ok, a);
    static const struct { const char *now, *min, *max; int type; } of[] = {
        { "offset_gpu_mhz", "offset_gpu_min_mhz", "offset_gpu_max_mhz", 0 },
        { "offset_mem_mhz", "offset_mem_min_mhz", "offset_mem_max_mhz", 2 } };
    for (int i = 0; o.Offsets && i < 2; i++) {
        struct offset c = { (unsigned)sizeof c | 1u << 24, of[i].type, 0, 0, 0, 0 };
        ok = !o.Offsets(dev, &c);
        add(of[i].now, ok, c.mhz); add(of[i].min, ok, c.min); add(of[i].max, ok, c.max);
    }
}

/* the Mac itself: busy share of all CPUs since the previous line, and memory in use; no driver involved */
static void host(void)
{
#ifdef __APPLE__
    static unsigned long long busy0, all0;
    host_t self = mach_host_self();
    host_cpu_load_info_data_t c;
    mach_msg_type_number_t len = HOST_CPU_LOAD_INFO_COUNT;
    if (!host_statistics(self, HOST_CPU_LOAD_INFO, (host_info_t)&c, &len)) {
        unsigned long long all = 0, busy;
        for (int i = 0; i < CPU_STATE_MAX; i++) all += c.cpu_ticks[i];
        busy = all - c.cpu_ticks[CPU_STATE_IDLE];
        if (all0 && all > all0) fprintf(out, ",\"cpu_pct\":%llu", (busy - busy0) * 100 / (all - all0));
        busy0 = busy; all0 = all;
    }
    vm_statistics64_data_t v;
    len = HOST_VM_INFO64_COUNT;
    unsigned long long total = 0;
    size_t size = sizeof total;
    if (!host_statistics64(self, HOST_VM_INFO64, (host_info64_t)&v, &len) && !sysctlbyname("hw.memsize", &total, &size, NULL, 0))
        fprintf(out, ",\"ram_used_mib\":%llu,\"ram_total_mib\":%llu",
                (((unsigned long long)v.internal_page_count - v.purgeable_count + v.wire_count + v.compressor_page_count) *
                 (unsigned long long)vm_kernel_page_size) >> 20, total >> 20);
    mach_port_deallocate(mach_task_self(), self);
#endif
}

static void uint_(const char *key, int rc, unsigned long long v)
{
    if (rc) fprintf(out, ",\"%s\":null", key);
    else fprintf(out, ",\"%s\":%llu", key, v);
}

static void sample(void)
{
    struct timeval tv;
    gettimeofday(&tv, NULL);
    fprintf(out, "{\"t\":%llu", (unsigned long long)tv.tv_sec * 1000 + (unsigned long long)tv.tv_usec / 1000);
    unsigned v = 0, period = 0;
    int rc = n.Temp(dev, 0, &v);              /* the call before v is read: argument order is not defined */
    uint_("temp_gpu_c", rc, v);
    struct field f = { .id = 82 };                                                   /* NVML_FI_DEV_MEMORY_TEMP */
    rc = n.Fields(dev, 1, &f);
    double mem_c, board_c;                            /* GeForce: NVML says "not supported", RUSD has it */
    rusd_temps(&mem_c, &board_c);
    if (!rc && !f.rc && (unsigned)f.value) mem_c = (unsigned)f.value;
    if (isnan(mem_c)) fprintf(out, ",\"temp_mem_c\":null"); else fprintf(out, ",\"temp_mem_c\":%.0f", mem_c);
    if (isnan(board_c)) fprintf(out, ",\"temp_board_c\":null"); else fprintf(out, ",\"temp_board_c\":%.0f", board_c);
    struct field a = { .id = 185 };                                                  /* NVML_FI_DEV_POWER_AVERAGE, mW */
    rc = n.Fields(dev, 1, &a);
    if (rc || a.rc || !(unsigned)a.value) fprintf(out, ",\"power_avg_w\":null");
    else fprintf(out, ",\"power_avg_w\":%.2f", (unsigned)a.value / 1000.0);
    /* GetPowerUsage answers the average on this card; field 186 (POWER_INSTANT) is the instant reading */
    struct field now = { .id = 186 };
    if (!n.Fields(dev, 1, &now) && !now.rc && (unsigned)now.value) fprintf(out, ",\"power_w\":%.2f", (unsigned)now.value / 1000.0);
    else if (!n.Power(dev, &v)) fprintf(out, ",\"power_w\":%.2f", v / 1000.0);
    else fprintf(out, ",\"power_w\":null");
    rc = n.Limit(dev, &v);
    if (rc) fprintf(out, ",\"power_limit_w\":null"); else fprintf(out, ",\"power_limit_w\":%.2f", v / 1000.0);
    static const char *const clocks[4] = { "clock_gpu_mhz", "clock_sm_mhz", "clock_mem_mhz", "clock_video_mhz" };
    for (int i = 0; i < 4; i++) { rc = n.Clock(dev, i, &v); uint_(clocks[i], rc, v); }
    int p = 0;
    rc = n.Pstate(dev, &p);
    uint_("pstate", rc || p < 0 || p > 15, (unsigned)p);
    struct util u = { 0, 0 };
    rc = n.Util(dev, &u);
    uint_("util_gpu_pct", rc, u.gpu); uint_("util_mem_pct", rc, u.memory);
    rc = n.Enc(dev, &v, &period); uint_("util_enc_pct", rc, v);
    rc = n.Dec(dev, &v, &period); uint_("util_dec_pct", rc, v);
    /* NVML's clock event reason bits are RUSD's, so the app's names apply */
    static const char *const why[] = { "idle", "app_clocks", "sw_power_cap", "hw_slowdown", "sync_boost", "sw_thermal",
                                       "hw_thermal", "power_brake", "display_clock", "board_limit", "reliability" };
    unsigned long long r = 0;
    if (n.Reasons(dev, &r)) fprintf(out, ",\"throttle_mask\":null,\"throttle\":null");
    else {
        fprintf(out, ",\"throttle_mask\":%llu,\"throttle\":[", r);
        const char *sep = "";
        for (unsigned i = 0; i < sizeof why / sizeof *why; i++)
            if (r & (1ull << i)) { fprintf(out, "%s\"%s\"", sep, why[i]); sep = ","; }
        fprintf(out, "]");
    }
    /* like the RUSD agent: RPM up to the last fan that turns; all stopped is [] */
    unsigned fans = 0, rpm[16];
    int last = -1;
    rc = n.NumFans(dev, &fans);
    if (fans > 16) fans = 16;
    for (unsigned i = 0; !rc && i < fans; i++) {
        struct fan s = { (unsigned)sizeof s | 1u << 24, i, 0 };
        rc = n.FanRpm(dev, &s);
        rpm[i] = s.speed;
        if (!rc && s.speed) last = (int)i;
    }
    if (rc) fprintf(out, ",\"fan_rpm\":null");
    else {
        fprintf(out, ",\"fan_rpm\":[");
        for (int i = 0; i <= last; i++) fprintf(out, "%s%u", i ? "," : "", rpm[i]);
        fprintf(out, "]");
    }
    struct mem m = { 0, 0, 0 };
    rc = n.Mem(dev, &m);
    uint_("vram_total_mib", rc, m.total >> 20); uint_("vram_used_mib", rc, m.used >> 20);
    unsigned x = 0;
    if (o.FanPct) { rc = o.FanPct(dev, 0, &x); uint_("fan_pct", rc, x); }
    if (o.PcieGen) { rc = o.PcieGen(dev, &x); uint_("pcie_gen", rc, x); }
    if (o.PcieWidth) { rc = o.PcieWidth(dev, &x); uint_("pcie_width", rc, x); }
    unsigned long long mj = 0;                              /* since the driver loaded */
    if (o.Energy && !o.Energy(dev, &mj)) fprintf(out, ",\"energy_total_wh\":%.3f", mj / 3600000.0);
    double mv;
    if (volt_read(&mv)) fprintf(out, ",\"voltage_mv\":%.0f", mv); else fprintf(out, ",\"voltage_mv\":null");
    unsigned goal = 0;                                      /* the temperature target; changes with the helper */
    int got = o.Threshold ? o.Threshold(dev, 5, &goal) : -1;
    if (!got && goal && goal < 200) fprintf(out, ",\"temp_target_c\":%u", goal);
    else fprintf(out, ",\"temp_target_rc\":%d", got);     /* NVML's answer: 3 is "not supported" */
    host();
    fputs(fixed, out);
    fprintf(out, "}\n");
}

/* waits `ms`, taking "interval N" from the app; "boost ..." is accepted and ignored (no boost control here).
   Returns -1 when stdin closed, i.e. the app went away. */
static int wait_control(long *ms)
{
    static char buf[256];
    static size_t len;
    struct timeval start, now;
    gettimeofday(&start, NULL);
    for (;;) {
        gettimeofday(&now, NULL);
        long left = *ms - ((now.tv_sec - start.tv_sec) * 1000 + (now.tv_usec - start.tv_usec) / 1000);
        if (left <= 0) return 0;
        struct pollfd pfd = { .fd = STDIN_FILENO, .events = POLLIN };
        if (poll(&pfd, 1, (int)left) <= 0) continue;
        ssize_t got = read(STDIN_FILENO, buf + len, sizeof buf - 1 - len);
        if (got <= 0) return -1;
        len += (size_t)got;
        buf[len] = 0;
        char *line = buf, *nl;
        while ((nl = strchr(line, '\n'))) {
            *nl = 0;
            if (!nvm_monitor_interval(line, ms) && strncmp(line, "boost ", 6))
                fprintf(stderr, "nvmetrics-agent: orden desconocida \"%.60s\"\n", line);
            line = nl + 1;
        }
        len -= (size_t)(line - buf);
        memmove(buf, line, len);
        if (len == sizeof buf - 1) len = 0;
    }
}

int main(int argc, char **argv)
{
    long ms = argc > 2 ? atol(argv[2]) : 0;
    if (argc < 3 || argc > 4 || strcmp(argv[1], "watch") || ms < 100 || (argc == 4 && strcmp(argv[3], "--control"))) {
        fprintf(stderr, "uso: nvmetrics-agent watch <ms> [--control]  (con xnu-nvg solo hay lectura)\n");
        return 2;
    }
    out = fdopen(dup(STDOUT_FILENO), "w");
    if (!out || dup2(STDERR_FILENO, STDOUT_FILENO) < 0) return 2;
    setvbuf(out, NULL, _IOLBF, 0);
    if (nvml_up()) return 2;
    for (;;) {
        sample();
        if (ferror(out)) return 0;
        if (argc == 4) { if (wait_control(&ms)) return 0; }
        else usleep((useconds_t)ms * 1000);
    }
}
