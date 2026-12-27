/* GPU voltage, read only, through NVIDIA's own libnvidia-api.so.1 (NvAPI) inside the xnu-nvg runtime.
 * The query ids and the structure layout are the ones LACT (MIT) documents for this undocumented call.
 * Nothing is ever set. NVMETRICS_NVAPI=<lib> loads a stand-in that exports nvapi_QueryInterface (tests).
 * A marker file is kept while the vendor library loads: if that ever takes the agent down, the next start
 * leaves voltage out instead of crashing again (delete ~/.nvmetrics-volt-guard to retry). */
#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

struct volt_rails { uint32_t version, r0[8], rail, microvolts, r1[8]; };
_Static_assert(sizeof(struct volt_rails) == 76, "NvAPI volt rails layout");
static int (*volt_get)(void *, struct volt_rails *);
static void *volt_gpu;

static int volt_read(double *mv)
{
    struct volt_rails v = { .version = sizeof v | (1u << 16) };
    if (!volt_get || volt_get(volt_gpu, &v) || !v.microvolts || v.microvolts > 2000000u) return 0;
    *mv = v.microvolts / 1000.0;
    return 1;
}

static void *(*volt_query_of(const char *nvml_path))(uint32_t)
{
    const char *fake = getenv("NVMETRICS_NVAPI");
    if (fake) {
        void *h = dlopen(fake, RTLD_NOW | RTLD_LOCAL);
        return h ? (void *(*)(uint32_t))dlsym(h, "nvapi_QueryInterface") : NULL;
    }
    if (getenv("NVMETRICS_NVML") || !nvml_path) return NULL;   /* a test or a hand-picked NVML: leave the card alone */
    /* the same search as the NVML library's own, so that both use one instance of the runtime */
    char near[1024] = ""; const char *slash = strrchr(nvml_path, '/'), *env = getenv("NVG_CUDA_RUNTIME");
    if (slash) snprintf(near, sizeof near, "%.*s/libnvg_vulkan.dylib", (int)(slash - nvml_path), nvml_path);
    const char *cand[] = { env, near, "/Library/GPUBundles/NVGMetal.bundle/Contents/MacOS/libnvg_vulkan.dylib" };
    void *rt = NULL;
    for (int i = 0; !rt && i < 3; i++) if (cand[i] && *cand[i]) rt = dlopen(cand[i], RTLD_NOW | RTLD_LOCAL);
    if (!rt) return NULL;
    void *(*gopen)(const char *) = (void *(*)(const char *))dlsym(rt, "nvg_backend_guest_dlopen_v1");
    void *(*gsym)(void *, const char *) = (void *(*)(void *, const char *))dlsym(rt, "nvg_backend_guest_dlsym_v1");
    if (!gopen || !gsym) return NULL;
    void *lib = gopen("libnvidia-api.so.1");           /* a driver package without it: no voltage */
    return lib ? (void *(*)(uint32_t))gsym(lib, "nvapi_QueryInterface") : NULL;
}

static void volt_up(const char *nvml_path)
{
    char guard[1024]; const char *home = getenv("HOME");
    if (!home) return;
    snprintf(guard, sizeof guard, "%s/.nvmetrics-volt-guard", home);
    int fd = open(guard, O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (fd < 0) { fprintf(stderr, "nvmetrics-agent: voltaje desactivado (existe %s)\n", guard); return; }
    close(fd);
    void *(*query)(uint32_t) = volt_query_of(nvml_path);
    if (query) {
        int (*init)(void) = (int (*)(void))query(0x0150e828);
        int (*gpus)(void **, uint32_t *) = (int (*)(void **, uint32_t *))query(0xe5ac921f);
        volt_get = (int (*)(void *, struct volt_rails *))query(0x465f9bcf);
        void *list[64] = { 0 }; uint32_t count = 0; double mv;
        if (init && gpus && volt_get && !init() && !gpus(list, &count) && count) volt_gpu = list[0];
        if (!volt_gpu || !volt_read(&mv)) volt_get = NULL;
    }
    unlink(guard);
}
