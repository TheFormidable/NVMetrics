/* Stand-in NVML for the tune test: an RTX 5050's ranges; every write is printed. */
#include <stdio.h>
int nvmlInit_v2(void) { return 0; }
int nvmlDeviceGetHandleByIndex_v2(unsigned i, void **d) { *d = (void *)1; return (int)i; }
int nvmlDeviceGetPowerManagementLimitConstraints(void *d, unsigned *a, unsigned *b) { (void)d; *a = 110000; *b = 150000; return 0; }
int nvmlDeviceGetPowerManagementDefaultLimit(void *d, unsigned *v) { (void)d; *v = 130000; return 0; }
int nvmlDeviceGetEnforcedPowerLimit(void *d, unsigned *v) { (void)d; *v = 130000; return 0; }
int nvmlDeviceSetPowerManagementLimit(void *d, unsigned v) { (void)d; printf("W power %u\n", v); return 0; }
int nvmlDeviceGetTemperatureThreshold(void *d, int t, unsigned *v) { (void)d; (void)t; *v = 87; return 0; }
int nvmlDeviceSetTemperatureThreshold(void *d, int t, int *v) { (void)d; printf("W temp %d %d\n", t, *v); return 0; }
struct offset { unsigned version; int type, pstate, mhz, min, max; };
int nvmlDeviceGetClockOffsets(void *d, struct offset *o) { (void)d; o->mhz = 0; o->min = -1000; o->max = 1000; return 0; }
int nvmlDeviceSetClockOffsets(void *d, struct offset *o) { (void)d; printf("W offset %d %d\n", o->type, o->mhz); return 0; }
int nvmlDeviceSetGpuLockedClocks(void *d, unsigned a, unsigned b) { (void)d; printf("W lock %u %u\n", a, b); return 0; }
int nvmlDeviceResetGpuLockedClocks(void *d) { (void)d; printf("W unlock\n"); return 0; }
int nvmlDeviceGetMaxClockInfo(void *d, int t, unsigned *v) { (void)d; (void)t; *v = 3090; return 0; }
