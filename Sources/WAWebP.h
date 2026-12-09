#ifndef WAWEBP_H
#define WAWEBP_H
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
// Decodes a WebP file (lossy, lossless, with alpha; first frame of animations) to straight (non-premultiplied) RGBA. Free *rgba with free(). Returns 1 on success.
int WAWebPDecode(const uint8_t *data, size_t size, int *w, int *h, uint8_t **rgba);
// Animated WebP: composes every ANMF frame on the canvas (blend + dispose), box-downscales to maxSide and calls cb with straight RGBA (buffer reused). Returns frames delivered (0 = not animated).
typedef void (*WAFrameCB)(void *ctx, const uint8_t *rgba, int w, int h, int durMs);
int WAWebPAnimate(const uint8_t *data, size_t size, int maxSide, int maxFrames, WAFrameCB cb, void *ctx);
#ifdef __cplusplus
}
#endif
#endif
