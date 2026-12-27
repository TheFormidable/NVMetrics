/* rusd_xnvg.c: the readings NVML does not give on GeForce (video memory and board temperature), from NVIDIA's
 * user-shared-data block (class 0xde, public cl00de.h), the source the NVMetrics RM agent reads. Speaks the RM to
 * xnu-nvg's XnuNvgRM user client with the same escapes as Linux. Read only; runs as the user, never as root.
 * Built only when NVIDIA's open headers are present (Build.command). */
#include <IOKit/IOKitLib.h>
#include <mach/mach.h>
#include <math.h>
#include <string.h>
#include <unistd.h>
#define RUSD_CUSTOM_INTRINSICS 1
static inline void RusdFenceFunction(void) { __atomic_thread_fence(__ATOMIC_ACQUIRE); }
static inline void RusdCopyFunction(void *d, const void *s, unsigned long long n) { memcpy(d, s, (size_t)n); }
#include "nvtypes.h"
#include "nvos.h"
/* the RM escape numbers live outside the SDK include directory */
#include "../../../../nvidia/arch/nvalloc/unix/include/nv_escape.h"
#include "class/cl0000.h"
#include "class/cl0080.h"
#include "class/cl2080.h"
#include "class/cl00de.h"
#include "ctrl/ctrl0000/ctrl0000gpu.h"

enum { SEL_RM = 1, SEL_INDEX = 2, SEL_MAP = 4 };
#define ESC_CARD_INFO 200u
#define ESC_REGISTER_FD 201u
#define H_DEVICE 0x6e760001u
#define H_SUBDEVICE 0x6e760002u
#define H_RUSD 0x6e760003u

static io_connect_t open_rm(uint32_t type)               /* 0: /dev/nvidiactl, 1: /dev/nvidia0 */
{
    io_service_t s = IOServiceGetMatchingService(MACH_PORT_NULL, IOServiceMatching("XnuNvgRM"));
    io_connect_t c = IO_OBJECT_NULL;
    if (s && IOServiceOpen(s, mach_task_self(), type, &c) != KERN_SUCCESS) c = IO_OBJECT_NULL;
    if (s) IOObjectRelease(s);
    return c;
}
static int esc(io_connect_t c, uint32_t nr, void *arg, size_t size)
{
    uint64_t in[3] = { nr, (uint64_t)(uintptr_t)arg, size }, err = 0;
    uint32_t n = 1;
    return IOConnectCallScalarMethod(c, SEL_RM, in, 3, &err, &n) != KERN_SUCCESS || n != 1 || err;
}
static int alloc_(io_connect_t c, NvHandle root, NvHandle parent, NvHandle *object, NvU32 cls, void *params)
{
    NVOS64_PARAMETERS p;
    memset(&p, 0, sizeof p);
    p.hRoot = root; p.hObjectParent = parent; p.hObjectNew = *object; p.hClass = cls; p.pAllocParms = NV_PTR_TO_NvP64(params);
    if (esc(c, NV_ESC_RM_ALLOC, &p, sizeof p) || p.status) return -1;
    *object = p.hObjectNew;
    return 0;
}
static int control(io_connect_t c, NvHandle client, NvU32 cmd, void *params, NvU32 size)
{
    NVOS54_PARAMETERS p;
    memset(&p, 0, sizeof p);
    p.hClient = client; p.hObject = client; p.cmd = cmd; p.params = NV_PTR_TO_NvP64(params); p.paramsSize = size;
    return esc(c, NV_ESC_RM_CONTROL, &p, sizeof p) || p.status;
}

static NV00DE_SHARED_DATA *map_block(void)
{
    io_connect_t ctl = open_rm(0), gpu, map;
    if (!ctl) return NULL;
    unsigned char card[72] = { 0 };
    if (esc(ctl, ESC_CARD_INFO, card, sizeof card)) return NULL;
    NvHandle client = 0, device = H_DEVICE, sub = H_SUBDEVICE, rusd = H_RUSD;
    if (alloc_(ctl, 0, 0, &client, NV01_ROOT_CLIENT, NULL)) return NULL;
    NV0000_CTRL_GPU_GET_PROBED_IDS_PARAMS probed;
    memset(&probed, 0, sizeof probed);
    if (control(ctl, client, NV0000_CTRL_CMD_GPU_GET_PROBED_IDS, &probed, sizeof probed) ||
        probed.gpuIds[0] == NV0000_CTRL_GPU_INVALID_ID) return NULL;
    NV0000_CTRL_GPU_ATTACH_IDS_PARAMS attach;
    memset(&attach, 0xff, sizeof attach);
    attach.gpuIds[0] = probed.gpuIds[0];
    if (control(ctl, client, NV0000_CTRL_CMD_GPU_ATTACH_IDS, &attach, sizeof attach)) return NULL;
    uint64_t index = 0;
    uint32_t n = 1;
    if (!(gpu = open_rm(1)) || IOConnectCallScalarMethod(ctl, SEL_INDEX, NULL, 0, &index, &n) != KERN_SUCCESS) return NULL;
    int ctl_fd = (int)index;
    if (esc(gpu, ESC_REGISTER_FD, &ctl_fd, sizeof ctl_fd)) return NULL;
    NV0000_CTRL_GPU_GET_ID_INFO_V2_PARAMS info;
    memset(&info, 0, sizeof info);
    info.gpuId = probed.gpuIds[0];
    if (control(ctl, client, NV0000_CTRL_CMD_GPU_GET_ID_INFO_V2, &info, sizeof info)) return NULL;
    NV0080_ALLOC_PARAMETERS dp = { .deviceId = info.deviceInstance, .hClientShare = client };
    NV2080_ALLOC_PARAMETERS sp = { .subDeviceId = info.subDeviceInstance };
    NV00DE_ALLOC_PARAMETERS rp = { .polledDataMask = NV00DE_RUSD_POLL_THERMAL };
    if (alloc_(ctl, client, client, &device, NV01_DEVICE_0, &dp) || alloc_(ctl, client, device, &sub, NV20_SUBDEVICE_0, &sp) ||
        alloc_(ctl, client, sub, &rusd, RM_USER_SHARED_DATA, &rp)) return NULL;
    /* Linux's order: a file of its own for the mapping, named in the RM map escape, then mmap on that file */
    if (!(map = open_rm(0))) return NULL;
    n = 1;
    if (IOConnectCallScalarMethod(map, SEL_INDEX, NULL, 0, &index, &n) != KERN_SUCCESS) return NULL;
    struct { NVOS33_PARAMETERS p; int fd; } m;
    memset(&m, 0, sizeof m);
    m.p.hClient = client; m.p.hDevice = device; m.p.hMemory = rusd; m.p.length = sizeof(NV00DE_SHARED_DATA);
    m.p.flags = DRF_DEF(OS33, _FLAGS, _ACCESS, _READ_ONLY);
    m.fd = (int)index;
    if (esc(ctl, NV_ESC_RM_MAP_MEMORY, &m, sizeof m) || m.p.status) return NULL;
    const uint64_t page = (uint64_t)getpagesize();
    uint64_t in[2] = { (sizeof(NV00DE_SHARED_DATA) + page - 1) / page * page, 1 /* read only */ }, out[2] = { 0, 0 };
    n = 2;
    if (IOConnectCallScalarMethod(map, SEL_MAP, in, 2, out, &n) != KERN_SUCCESS || n != 2 || out[0] || !out[1]) return NULL;
    return (NV00DE_SHARED_DATA *)(uintptr_t)out[1];
}

/* degrees C, NAN where there is no reading; the block is mapped once and lives as long as the process */
void rusd_temps(double *mem, double *board)
{
    static NV00DE_SHARED_DATA *live;
    static int tried;
    *mem = *board = NAN;
    if (!tried) { tried = 1; live = map_block(); if (live) usleep(300 * 1000); }
    if (!live) return;
    const int types[2] = { RUSD_TEMPERATURE_TYPE_MEMORY, RUSD_TEMPERATURE_TYPE_BOARD };
    double *out[2] = { mem, board };
    for (int i = 0; i < 2; i++) {
        RUSD_TEMPERATURE t;
        RUSD_READ_DATA(live, temperatures[types[i]], &t);
        if (RUSD_SEQ_DATA_VALID(t.lastModifiedTimestamp) && t.temperature) *out[i] = t.temperature / 256.0;
    }
}
