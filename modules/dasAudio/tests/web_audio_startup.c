#define MINIAUDIO_IMPLEMENTATION
#define MA_NO_DECODING
#define MA_NO_ENCODING
#define MA_NO_RESOURCE_MANAGER
#define MA_NO_NODE_GRAPH
#define MA_NO_ENGINE
#include "miniaudio.h"
#include <emscripten.h>
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

static ma_context context;
static ma_device device;
static atomic_uint calls;
static atomic_uint nonfinite;

/* every byte miniaudio allocates starts as 0xFF, so a float read before it is written is NaN */
static void* poisoned_malloc(size_t size, void* user)
{
    (void)user;
    void* p = malloc(size);
    if (p != NULL) memset(p, 0xFF, size);
    return p;
}

static void* plain_realloc(void* p, size_t size, void* user)
{
    (void)user;
    return realloc(p, size);
}

static void plain_free(void* p, void* user)
{
    (void)user;
    free(p);
}

static void on_data(ma_device* d, void* out, const void* in, ma_uint32 frames)
{
    atomic_fetch_add(&calls, 1);
    for (unsigned i = 0; in != NULL && i < frames * d->capture.channels; i++) {
        if (!isfinite(((const float*)in)[i])) atomic_fetch_add(&nonfinite, 1);
    }
    for (unsigned i = 0; out != NULL && i < frames * d->playback.channels; i++) {
        ((float*)out)[i] = 0;
    }
}

EMSCRIPTEN_KEEPALIVE int start_probe(int channels, int type)
{
    ma_context_config ccfg = ma_context_config_init();
    ccfg.allocationCallbacks.onMalloc = poisoned_malloc;
    ccfg.allocationCallbacks.onRealloc = plain_realloc;
    ccfg.allocationCallbacks.onFree = plain_free;
    ma_result result = ma_context_init(NULL, 0, &ccfg, &context);
    if (result != MA_SUCCESS) return result;
    ma_device_config cfg = ma_device_config_init((ma_device_type)type);
    cfg.capture.format = ma_format_f32;
    cfg.capture.channels = (ma_uint32)channels;
    cfg.playback.format = ma_format_f32;
    cfg.playback.channels = (ma_uint32)channels;
    cfg.sampleRate = 48000;
    cfg.dataCallback = on_data;
    result = ma_device_init(&context, &cfg, &device);
    if (result != MA_SUCCESS) return result;
    return ma_device_start(&device);
}

EMSCRIPTEN_KEEPALIVE int callback_count(void)
{
    return (int)atomic_load(&calls);
}

EMSCRIPTEN_KEEPALIVE int nonfinite_count(void)
{
    return (int)atomic_load(&nonfinite);
}

int main(void)
{
    return 0;
}
