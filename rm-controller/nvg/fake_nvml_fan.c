/* Stand-in NVML for the fan guard test: two fans, every write logged to $FAKE_LOG.
 * Files that change behaviour: $FAKE_DIR/temp (degrees), hot (90 C), hang (temperature never returns), notemp (the
 * read fails), setfail (fan 1 refuses), lost (once: the card drops back to AUTO by itself),
 * readonly (every fan write refused, as to a non-root user), stuck (the fans report manual), nopower (the card
 * refuses power and temperature writes). Power limit and temperature target live in $FAKE_DIR/pl and /goal. */
#define _DEFAULT_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
static int policy[2];
static int has(const char *name)
{
    char p[512];
    snprintf(p, sizeof p, "%s/%s", getenv("FAKE_DIR"), name);
    return access(p, F_OK) == 0;
}
static void logf_(const char *what, unsigned fan, unsigned pct)
{
    FILE *f = fopen(getenv("FAKE_LOG"), "a");
    fprintf(f, "%s %u %u\n", what, fan, pct);
    fclose(f);
}
int nvmlInit_v2(void) { return 0; }
int nvmlDeviceGetHandleByIndex_v2(unsigned i, void **d) { *d = (void *)1; return (int)i; }
int nvmlDeviceGetNumFans(void *d, unsigned *n) { (void)d; *n = 2; return 0; }
int nvmlDeviceGetTemperature(void *d, int s, unsigned *v)
{
    (void)d; (void)s;
    while (has("hang")) sleep(1);
    if (has("notemp")) return 999;
    *v = has("hot") ? 90 : 45;
    char p[512];
    snprintf(p, sizeof p, "%s/temp", getenv("FAKE_DIR"));
    FILE *f = fopen(p, "r");
    if (f) { if (fscanf(f, "%u", v) != 1) *v = 45; fclose(f); }
    if (getenv("FAKE_SLOW") && *v == (unsigned)atoi(getenv("FAKE_SLOW"))) usleep(900000);   /* a late tick */
    snprintf(p, sizeof p, "%s/reads", getenv("FAKE_DIR"));
    if ((f = fopen(p, "a"))) { fputc('.', f); fclose(f); }
    return 0;
}
int nvmlDeviceSetFanSpeed_v2(void *d, unsigned fan, unsigned pct)
{
    (void)d;
    if (has("readonly") || (fan == 1 && has("setfail"))) return 4;
    policy[fan] = 1; logf_("set", fan, pct); return 0;
}
int nvmlDeviceSetDefaultFanSpeed_v2(void *d, unsigned fan)
{
    (void)d;
    if (has("readonly")) return 4;
    policy[fan] = 0; logf_("auto", fan, 0); return 0;
}
int nvmlDeviceGetFanControlPolicy_v2(void *d, unsigned fan, unsigned *p)
{
    (void)d;
    if (has("lost")) {
        char path[512];
        snprintf(path, sizeof path, "%s/lost", getenv("FAKE_DIR"));
        unlink(path);
        policy[0] = policy[1] = 0;
    }
    *p = has("stuck") ? 1u : (unsigned)policy[fan];
    return 0;
}
static unsigned value(const char *name, unsigned fallback)
{
    char p[512];
    snprintf(p, sizeof p, "%s/%s", getenv("FAKE_DIR"), name);
    FILE *f = fopen(p, "r");
    if (f) { if (fscanf(f, "%u", &fallback) != 1) fallback = 0; fclose(f); }
    return fallback;
}
static void keep(const char *name, unsigned v)
{
    char p[512];
    snprintf(p, sizeof p, "%s/%s", getenv("FAKE_DIR"), name);
    FILE *f = fopen(p, "w");
    fprintf(f, "%u\n", v);
    fclose(f);
}
int nvmlDeviceGetPowerManagementLimitConstraints(void *d, unsigned *a, unsigned *b) { (void)d; *a = 110000; *b = 150000; return 0; }
int nvmlDeviceGetPowerManagementDefaultLimit(void *d, unsigned *v) { (void)d; *v = 130000; return 0; }
int nvmlDeviceGetPowerManagementLimit(void *d, unsigned *v) { (void)d; *v = value("pl", 130000); return 0; }
int nvmlDeviceSetPowerManagementLimit(void *d, unsigned v)
{
    (void)d;
    if (has("nopower")) return 4;
    keep("pl", v); logf_("power", v / 1000, 0); return 0;
}
int nvmlDeviceGetTemperatureThreshold(void *d, int type, unsigned *v) { (void)d; if (type != 5) return 3; *v = value("goal", 83); return 0; }
int nvmlDeviceSetTemperatureThreshold(void *d, int type, int *v)
{
    (void)d;
    if (type != 5 || has("nopower")) return 4;
    keep("goal", (unsigned)*v); logf_("goal", (unsigned)*v, 0); return 0;
}
