/* nvmetrics_fan_guard.c: manual fan speed for the xnu-nvg driver through NVIDIA's NVML, always falling back to the
 * card's own control (AUTO). See FAN-GUARD.md for how it is installed and what has been checked.
 *   stdin: "set <30..100>", "auto", "ping". While manual, the app must send a line at least every HEARTBEAT_MS.
 *   --curve (launchd, no stdin): our own curve from its first point up, with hysteresis; AUTO below it and from
 *     TEMP_LIMIT C (until TEMP_RESUME C). The points are CURVE_PATH's when that file is root's alone and valid
 *     ("50:35 55:45 ...", see load_curve), the built-in ones otherwise; read again every CURVE_MS, with the
 *     temperature, over one NVML session.
 *   --curve also applies the power limit and temperature target of POWER_PATH, when that file is root's alone and
 *     valid ("power=W temp=C", either or both; Isaac approved 110..150 W and 65..87 C on 31-dic). No file, a stop
 *     or an uninstall: back to the card's factory values. Nothing else is written; a refusal never affects the fans.
 * AUTO is restored on: end of stdin, silence, a warm card (>= TEMP_LIMIT C or unreadable), any NVML failure, a hung
 * NVML call, SIGINT/TERM/HUP, and the death of either of the two processes (supervisor and worker). */
#define _DEFAULT_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <unistd.h>

#ifndef HEARTBEAT_MS
#define HEARTBEAT_MS 5000
#endif
#ifndef HANG_S
#define HANG_S 5             /* one NVML call longer than this kills the process; the other one restores AUTO */
#endif
#ifndef CURVE_MS
#define CURVE_MS 2000        /* a live reader at 2 s lets the card reach P8 */
#endif
#define TEMP_LIMIT 75
#define TEMP_RESUME 70
#define HYST 5
#define FAN_MIN 30
#define NVML_PATH "/Library/PrivilegedHelperTools/org.nvmetrics.nvg/build/libnvidia-ml.dylib"
#define CURVE_PATH "/Library/PrivilegedHelperTools/org.nvmetrics.nvg.curve"   /* beside the folder a reinstall empties */
#define POWER_PATH "/Library/PrivilegedHelperTools/org.nvmetrics.nvg.power"
#define TUNE_STATE "/var/run/org.nvmetrics.nvg.tune"   /* "we changed something" and the factory target; gone at boot */
#define WATT_MIN 110
#define WATT_MAX 150
#define GOAL_MIN 65
#define GOAL_MAX 87
#define ACOUSTIC 5                                     /* NVML_TEMPERATURE_THRESHOLD_ACOUSTIC_CURR */
#ifndef TUNE_EVERY
#define TUNE_EVERY 15                                  /* ticks between checks that the values still hold (sleep resets them) */
#endif
#define MAX_STEPS 8
struct step { unsigned c, pct; };
static const struct step DEFAULT_CURVE[] = { { 50, 35 }, { 55, 45 }, { 60, 55 }, { 65, 70 }, { 70, 85 } };
static struct step CURVE[MAX_STEPS];
static int STEPS;

/* up to 8 "C:pct" points: C 40..74 rising, pct FAN_MIN..100 never falling, at least 45 % from 65 C and 55 % from
 * 70 C. A file anyone but root could have written, or one wrong point: the built-in curve. */
static int parse_curve(const char *s, struct step *out)
{
    int count = 0;
    for (;;) {
        unsigned c, pct;
        int used = 0;
        while (*s == ' ' || *s == '\n') s++;
        if (!*s) return count;
        if (count == MAX_STEPS || sscanf(s, "%3u:%3u%n", &c, &pct, &used) != 2 || !used) return 0;
        if (s[used] && s[used] != ' ' && s[used] != '\n') return 0;
        if (c < 40 || c >= TEMP_LIMIT || pct < FAN_MIN || pct > 100) return 0;
        if (count && (c <= out[count - 1].c || pct < out[count - 1].pct)) return 0;
        if ((c >= 65 && pct < 45) || (c >= 70 && pct < 55)) return 0;
        out[count].c = c; out[count].pct = pct;
        count++; s += used;
    }
}

/* the text of a file only root can have written, or nothing. env: a test's stand-in path */
static int root_text(const char *path, const char *env, char *text, size_t cap)
{
    uid_t owner = 0;
#ifdef NVG_FAN_TEST
    if (getenv(env)) path = getenv(env);
    owner = getuid();
#else
    (void)env;
#endif
    struct stat st;
    int ok = 0, fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK);
    if (fd < 0) return 0;
    if (!fstat(fd, &st) && S_ISREG(st.st_mode) && st.st_uid == owner && !(st.st_mode & 022) && st.st_size < (off_t)cap) {
        ssize_t got = read(fd, text, cap - 1);
        if (got > 0) { text[got] = 0; ok = 1; }
    }
    close(fd);
    return ok;
}

/* 1 when the curve in use changed */
static int load_curve(void)
{
    struct step next[MAX_STEPS];
    char text[256];
    int count = root_text(CURVE_PATH, "NVMETRICS_CURVE", text, sizeof text) ? parse_curve(text, next) : 0;
    if (!count) { count = (int)(sizeof DEFAULT_CURVE / sizeof *DEFAULT_CURVE); memcpy(next, DEFAULT_CURVE, sizeof DEFAULT_CURVE); }
    if (count == STEPS && !memcmp(next, CURVE, (size_t)count * sizeof *next)) return 0;
    memcpy(CURVE, next, (size_t)count * sizeof *next);
    STEPS = count;
    return 1;
}

typedef void *dev_t_;
static struct {
    int (*Init)(void), (*Handle)(unsigned, dev_t_ *), (*NumFans)(dev_t_, unsigned *), (*Temp)(dev_t_, int, unsigned *),
        (*Set)(dev_t_, unsigned, unsigned), (*Default)(dev_t_, unsigned), (*Policy)(dev_t_, unsigned, unsigned *);
} n;
static dev_t_ dev;
static unsigned fans;
static struct {          /* optional: without them there is no power control, the fans work the same */
    int (*Range)(dev_t_, unsigned *, unsigned *), (*Default)(dev_t_, unsigned *), (*Get)(dev_t_, unsigned *),
        (*Set)(dev_t_, unsigned), (*Goal)(dev_t_, int, unsigned *), (*SetGoal)(dev_t_, int, int *);
} p;

static int nvml_up(void)
{
    const char *path = NVML_PATH;
#ifdef NVG_FAN_TEST   /* a root helper never takes a library path from the environment */
    if (getenv("NVMETRICS_NVML")) path = getenv("NVMETRICS_NVML");
#endif
    void *h = dlopen(path, RTLD_NOW);
    if (!h) { fprintf(stderr, "fan-guard: sin NVML en %s\n", path); return -1; }
#define SYM(f, name) do { *(void **)&n.f = dlsym(h, name); if (!n.f) { fprintf(stderr, "fan-guard: NVML sin %s\n", name); return -1; } } while (0)
    SYM(Init, "nvmlInit_v2"); SYM(Handle, "nvmlDeviceGetHandleByIndex_v2"); SYM(NumFans, "nvmlDeviceGetNumFans");
    SYM(Temp, "nvmlDeviceGetTemperature"); SYM(Set, "nvmlDeviceSetFanSpeed_v2");
    SYM(Default, "nvmlDeviceSetDefaultFanSpeed_v2"); SYM(Policy, "nvmlDeviceGetFanControlPolicy_v2");
#undef SYM
#define OPT(f, name) *(void **)&p.f = dlsym(h, name)
    OPT(Range, "nvmlDeviceGetPowerManagementLimitConstraints"); OPT(Default, "nvmlDeviceGetPowerManagementDefaultLimit");
    OPT(Get, "nvmlDeviceGetPowerManagementLimit"); OPT(Set, "nvmlDeviceSetPowerManagementLimit");
    OPT(Goal, "nvmlDeviceGetTemperatureThreshold"); OPT(SetGoal, "nvmlDeviceSetTemperatureThreshold");
#undef OPT
    if (n.Init() || n.Handle(0, &dev) || n.NumFans(dev, &fans) || !fans || fans > 16) {
        fprintf(stderr, "fan-guard: la NVML no da la GPU o sus ventiladores\n");
        return -1;
    }
    return 0;
}

/* 1 when every fan answers that the card's own curve drives it */
static int all_auto(void)
{
    for (unsigned i = 0; i < fans; i++) {
        unsigned policy = 1;
        alarm(HANG_S);
        if (n.Policy(dev, i, &policy) || policy != 0) { alarm(0); return 0; }
    }
    alarm(0);
    return 1;
}

/* every fan back to the card's own control, read back; 0 when NVIDIA confirms it */
static int restore_auto(void)
{
    int bad = 1;
    for (int attempt = 0; bad && attempt < 3; attempt++) {
        bad = 0;
        for (unsigned i = 0; i < fans; i++) {
            unsigned policy = 1;                               /* 0 is the card's own curve, 1 manual */
            alarm(HANG_S);
            if (n.Default(dev, i) || n.Policy(dev, i, &policy) || policy != 0) bad = 1;
        }
    }
    alarm(0);
    if (bad && !all_auto()) fprintf(stderr, "fan-guard: AUTO NO CONFIRMADO; apaga y enciende el equipo si el ventilador no responde\n");
    return bad;
}

static int warm(void)
{
    unsigned c = 0;
    return n.Temp(dev, 0, &c) || c >= TEMP_LIMIT;
}

static long long now_ms(void)
{
    struct timeval tv;
    gettimeofday(&tv, NULL);
    return (long long)tv.tv_sec * 1000 + tv.tv_usec / 1000;
}

/* 1: keep running; 0: stop (and restore) */
static int command(const char *line, int *manual)
{
    unsigned pct = 0;
    char extra;
    if (!strcmp(line, "ping")) return 1;
    if (!strcmp(line, "auto")) { *manual = 0; return !restore_auto(); }
    if (sscanf(line, "set %u%c", &pct, &extra) != 1 || pct < FAN_MIN || pct > 100) {
        printf("rechazado: %.40s\n", line);
        return 1;
    }
    alarm(HANG_S);
    if (warm()) { printf("rechazado: la GPU esta a %d C o mas\n", TEMP_LIMIT); return !*manual; }
    *manual = 1;                                               /* from here on a failure must restore */
    for (unsigned i = 0; i < fans; i++)
        if (n.Set(dev, i, pct)) { printf("fallo al escribir el ventilador %u\n", i); return 0; }
    printf("manual %u\n", pct);
    return 1;
}

/* "power=W temp=C": either or both, each once, in range. Anything else: nothing is applied. */
static int parse_tune(const char *s, int *watts, int *goal)
{
    int w = 0, t = 0;
    for (;;) {
        int v = 0, used = 0;
        while (*s == ' ' || *s == '\n') s++;
        if (!*s) break;
        if (!w && sscanf(s, "power=%3d%n", &v, &used) == 1 && used && v >= WATT_MIN && v <= WATT_MAX) w = v;
        else if (!t && sscanf(s, "temp=%3d%n", &v, &used) == 1 && used && v >= GOAL_MIN && v <= GOAL_MAX) t = v;
        else return 0;
        if (s[used] && s[used] != ' ' && s[used] != '\n') return 0;
        s += used;
    }
    *watts = w; *goal = t;
    return w || t;
}

static const char *state_path(void)
{
#ifdef NVG_FAN_TEST
    if (getenv("NVMETRICS_TUNE_STATE")) return getenv("NVMETRICS_TUNE_STATE");
#endif
    return TUNE_STATE;
}

static int factory_goal;                               /* the target before our first write; 0 unknown or untouched */

/* the state file: written before the first change, so that any later process can put the factory values back */
static int read_state(int *goal)
{
    char text[64];
    if (!root_text(TUNE_STATE, "NVMETRICS_TUNE_STATE", text, sizeof text)) return 0;
    return sscanf(text, "factory_temp=%d", goal) == 1;
}

static int write_state(int goal)
{
    char text[32];
    int len = snprintf(text, sizeof text, "factory_temp=%d\n", goal);
    int fd = open(state_path(), O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0644);
    if (fd < 0) return 0;
    int ok = write(fd, text, (size_t)len) == len;
    close(fd);
    return ok;
}

static void set_power(unsigned mw)
{
    unsigned now = 0;
    if (!p.Get(dev, &now) && now == mw) return;
    int rc = p.Set(dev, mw);
    if (rc) printf("potencia: la NVML rechaza %u W (%d)\n", mw / 1000, rc);
    else printf("potencia: limite %u W\n", mw / 1000);
}

static void set_goal(int c)
{
    unsigned now = 0;
    if (!p.Goal(dev, ACOUSTIC, &now) && now == (unsigned)c) return;
    int v = c, rc = p.SetGoal(dev, ACOUSTIC, &v);
    if (rc) printf("temperatura: la NVML rechaza %d C (%d)\n", c, rc);
    else printf("temperatura: objetivo %d C\n", c);
}

/* factory values back and the state file gone; nothing at all when we never changed anything */
static void tune_restore(void)
{
    int goal = 0;
    if (!read_state(&goal)) return;
    unsigned mw = 0;
    alarm(HANG_S);
    if (p.Get && p.Set && p.Default && !p.Default(dev, &mw)) set_power(mw);
    if (goal && p.Goal && p.SetGoal) set_goal(goal);
    alarm(0);
    unlink(state_path());
}

/* one tick of the curve: apply POWER_PATH when it changes, and now and then to put back what a sleep undid */
static void tune_tick(void)
{
    static int last_w = -1, last_t = -1, ticks;
    char text[64];
    int w = 0, t = 0;
    if (!p.Get || !p.Set || !p.Default || !p.Range) return;
    if (root_text(POWER_PATH, "NVMETRICS_POWER", text, sizeof text) && !parse_tune(text, &w, &t)) w = t = 0;
    int changed = w != last_w || t != last_t;
    if (!changed && ++ticks < TUNE_EVERY) return;
    ticks = 0; last_w = w; last_t = t;
    if (!w && !t) { tune_restore(); return; }
    if (!read_state(&factory_goal)) {                  /* first change since boot or since the last restore */
        unsigned now = 0;
        factory_goal = p.Goal && !p.Goal(dev, ACOUSTIC, &now) && now < 200 ? (int)now : 0;
        if (!write_state(factory_goal)) { printf("potencia: no puedo anotar el valor de fabrica; no cambio nada\n"); return; }
    }
    unsigned low = 0, high = 0, mw = 0;
    if (w && !p.Range(dev, &low, &high) && (unsigned)w * 1000 >= low && (unsigned)w * 1000 <= high) set_power((unsigned)w * 1000);
    else if (w) printf("potencia: la tarjeta no admite %d W\n", w);
    else if (!p.Default(dev, &mw)) set_power(mw);
    if (factory_goal && p.SetGoal) set_goal(t ? t : factory_goal);
    else if (t) printf("temperatura: la tarjeta no da el objetivo; no se cambia\n");
}

/* 0 stopped cleanly, 1 lost the temperature (start again), 3 the card does not take fan writes (leave it alone) */
static int curve(pid_t supervisor)
{
    int step = -1, hot = 0;                                    /* step -1: NVIDIA's AUTO */
    while (getppid() == supervisor) {
        unsigned c = 0, policy = 1;
        alarm(HANG_S);
        if (n.Temp(dev, 0, &c)) return 1;
        int changed = load_curve(), was = step;
        if (changed) step = -1;                                 /* find the step again on the new points */
        hot = hot ? c > TEMP_RESUME : c >= TEMP_LIMIT;
        if (hot) step = -1;
        else {
            while (step + 1 < STEPS && c >= CURVE[step + 1].c) step++;
            while (step >= 0 && c + HYST <= CURVE[step].c) step--;
        }
        int write = step != was || (changed && step >= 0);
        if (!write && step >= 0 && (n.Policy(dev, 0, &policy) || policy == 0)) write = 1;   /* the card went back by itself */
        if (write && step < 0) {
            if (restore_auto()) return 3;
            printf("curva: %u C -> automatico de NVIDIA\n", c);
        } else if (write) {
            for (unsigned i = 0; i < fans; i++)
                if (n.Set(dev, i, CURVE[step].pct)) { printf("fallo al escribir el ventilador %u\n", i); return 3; }
            printf("curva: %u C -> %u %%\n", c, CURVE[step].pct);
        }
        tune_tick();
        alarm(0);
        usleep(CURVE_MS * 1000);
    }
    return 0;
}

static int worker(pid_t supervisor, int curved)
{
    if (nvml_up()) return 2;
    if (restore_auto()) return all_auto() ? 3 : 1;             /* clears a manual speed a crash may have left */
    printf("listo: %u ventiladores en AUTO\n", fans);
    if (curved) {
        int why = curve(supervisor);
        return restore_auto() && !all_auto() ? 1 : why;
    }
    char buf[256];
    size_t len = 0;
    int manual = 0, run = 1;
    long long heard = now_ms();
    /* no poll(): on macOS it may never report that the writer of a named pipe is gone */
    fcntl(STDIN_FILENO, F_SETFL, fcntl(STDIN_FILENO, F_GETFL) | O_NONBLOCK);
    while (run && getppid() == supervisor) {
        alarm(HANG_S);
        if (manual && (warm() || now_ms() - heard > HEARTBEAT_MS)) break;
        ssize_t got = read(STDIN_FILENO, buf + len, sizeof buf - 1 - len);
        if (got < 0 && (errno == EAGAIN || errno == EINTR)) { usleep(100000); continue; }
        if (got <= 0) break;
        heard = now_ms();
        len += (size_t)got;
        buf[len] = 0;
        char *line = buf, *nl;
        while (run && (nl = strchr(line, '\n'))) {
            *nl = 0;
            run = command(line, &manual);
            line = nl + 1;
        }
        len -= (size_t)(line - buf);
        memmove(buf, line, len);
        if (len == sizeof buf - 1) len = 0;
    }
    return restore_auto();
}

static volatile sig_atomic_t child;
static void stop_child(int sig) { (void)sig; if (child > 0) kill(child, SIGTERM); }

int main(int argc, char **argv)
{
    int curved = argc > 1 && !strcmp(argv[1], "--curve");
#ifndef NVG_FAN_TEST   /* as root, nothing in the environment chooses what the runtime loads */
    static char *none[] = { NULL };
    extern char **environ;
    environ = none;
#endif
    setvbuf(stdout, NULL, _IOLBF, 0);
    signal(SIGPIPE, SIG_IGN);                                  /* a gone app must not kill whoever restores */
    pid_t self = getpid(), pid = fork();                       /* before NVML: each process opens its own */
    if (pid < 0) return 2;
    if (!pid) return worker(self, curved);
    child = pid;
    struct sigaction sa;
    memset(&sa, 0, sizeof sa);
    sa.sa_handler = stop_child;
    sigaction(SIGINT, &sa, NULL); sigaction(SIGTERM, &sa, NULL); sigaction(SIGHUP, &sa, NULL);
    int status = 0;
    while (waitpid(pid, &status, 0) < 0) if (errno != EINTR) break;
    child = 0;
    if (WIFEXITED(status) && WEXITSTATUS(status) == 2) return 2;   /* never got to the card */
    if (nvml_up()) return 1;
    int bad = restore_auto();
    if (curved) tune_restore();                                /* however the worker ended */
    if (bad && !all_auto()) return 1;                          /* maybe left manual: fail, so launchd retries */
    puts(bad ? "la tarjeta no admite escribir; los ventiladores siguen en automatico" : "automatico de NVIDIA confirmado");
    if (!curved) return bad;
    /* launchd relaunches on a non-zero exit: not when the card refuses the write (3) */
    return WIFEXITED(status) && (WEXITSTATUS(status) == 0 || WEXITSTATUS(status) == 3) ? 0 : 1;
}
