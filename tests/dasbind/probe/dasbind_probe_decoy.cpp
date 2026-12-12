#include <stdint.h>

#if defined(_WIN32)
#define DASBIND_DECOY_API extern "C" __declspec(dllexport)
#else
#define DASBIND_DECOY_API extern "C" __attribute__((visibility("default")))
#endif

DASBIND_DECOY_API int64_t dasbind_probe_decoy_marker () {
    return 1;
}
