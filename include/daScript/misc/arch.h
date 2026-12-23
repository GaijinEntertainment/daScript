#pragma once

#if defined(__aarch64__) || defined(_M_ARM64) || defined(_M_ARM64EC)
    #define DAS_ARCH_ARM64 1
#elif defined(__x86_64__) || defined(_M_X64) || defined(_M_AMD64)
    #define DAS_ARCH_X64 1
#elif defined(__i386__) || defined(__i386) || defined(_M_IX86)
    #define DAS_ARCH_X86 1
#endif

#if defined(_WIN32) && defined(DAS_ARCH_X64) && !defined(_GAMING_XBOX) && !defined(_DURANGO)
    #define DAS_WIN64 1
#else
    #define DAS_WIN64 0
#endif

#if defined(__linux__) && defined(DAS_ARCH_X64)
    #define DAS_LINUX64 1
#else
    #define DAS_LINUX64 0
#endif
