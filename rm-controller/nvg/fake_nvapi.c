/* Stand-in NvAPI for test.sh: one GPU at 0.925 V. */
#include <stddef.h>
#include <stdint.h>
struct volt_rails { uint32_t version, r0[8], rail, microvolts, r1[8]; };
static int card;
static int init(void) { return 0; }
static int gpus(void **list, uint32_t *count) { list[0] = &card; *count = 1; return 0; }
static int volts(void *gpu, struct volt_rails *v)
{
    if (gpu != &card || v->version != (76u | (1u << 16))) return -9;
    v->microvolts = 925000;
    return 0;
}
void *nvapi_QueryInterface(uint32_t id)
{
    return id == 0x0150e828 ? (void *)init : id == 0xe5ac921f ? (void *)gpus : id == 0x465f9bcf ? (void *)volts : NULL;
}
