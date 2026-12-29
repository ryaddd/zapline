#include "VLCImages.h"
#include <stdint.h>

void zap_pack10(const void *y, const void *u, const void *v, long yStride, long uvStride,
                void *light, long lightStride, void *color, long colorStride, long width, long height) {
    for (long row = 0; row < height; row++) {
        const uint16_t *restrict from = (const uint16_t *)((const char *)y + row * yStride);
        uint16_t *restrict to = (uint16_t *)((char *)light + row * lightStride);
        for (long x = 0; x < width; x++) to[x] = (uint16_t)(from[x] << 6);
    }
    for (long row = 0; row < height / 2; row++) {
        const uint16_t *restrict blue = (const uint16_t *)((const char *)u + row * uvStride);
        const uint16_t *restrict red = (const uint16_t *)((const char *)v + row * uvStride);
        uint16_t *restrict to = (uint16_t *)((char *)color + row * colorStride);
        for (long x = 0; x < width / 2; x++) {
            to[2 * x] = (uint16_t)(blue[x] << 6);
            to[2 * x + 1] = (uint16_t)(red[x] << 6);
        }
    }
}
