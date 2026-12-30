#include "daScript/misc/platform.h"

#include "daScript/simulate/simulate.h"
#include "daScript/simulate/aot_builtin.h"

#include <string.h>

#if defined(DAS_ARCH_ARM64)
    #if defined(_WIN32)
        #ifndef NOMINMAX
            #define NOMINMAX
        #endif
        #ifndef WIN32_LEAN_AND_MEAN
            #define WIN32_LEAN_AND_MEAN
        #endif
        #include <windows.h>
    #elif defined(__APPLE__)
        #include <sys/sysctl.h>
    #elif defined(__linux__)
        #include <sys/auxv.h>
        #if __has_include(<asm/hwcap.h>)
            #include <asm/hwcap.h>
        #endif
        #ifndef HWCAP_ASIMDDP
            #define HWCAP_ASIMDDP  (1u << 20)
        #endif
        #ifndef HWCAP_ASIMDRDM
            #define HWCAP_ASIMDRDM (1u << 12)
        #endif
        #ifndef HWCAP_ASIMDHP
            #define HWCAP_ASIMDHP  (1u << 10)
        #endif
        #ifndef HWCAP_ATOMICS
            #define HWCAP_ATOMICS  (1u << 8)
        #endif
        #ifndef HWCAP_CRC32
            #define HWCAP_CRC32    (1u << 7)
        #endif
        #ifndef HWCAP_SVE
            #define HWCAP_SVE      (1u << 22)
        #endif
        #ifndef HWCAP_SHA3
            #define HWCAP_SHA3     (1u << 17)
        #endif
        #ifndef HWCAP2_I8MM
            #define HWCAP2_I8MM    (1u << 13)
        #endif
        #ifndef HWCAP2_BF16
            #define HWCAP2_BF16    (1u << 14)
        #endif
    #endif
#endif

#if defined(DAS_ARCH_X64) || defined(DAS_ARCH_X86)
#if defined(_MSC_VER)
#include <intrin.h>
#else
#include <cpuid.h>
#endif
#endif

namespace das {

#if defined(DAS_ARCH_ARM64)
    #if defined(__APPLE__)
        static bool das_sysctl_flag ( const char * name ) {
            int val = 0; size_t sz = sizeof(val);
            return sysctlbyname(name, &val, &sz, nullptr, 0)==0 && val!=0;
        }
    #endif

    // include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#cpu-query
    static bool das_arm64_feature ( const char * f ) {
    #if defined(__APPLE__)
        if ( strcmp(f, "dotprod")==0 )  return das_sysctl_flag("hw.optional.arm.FEAT_DotProd");
        if ( strcmp(f, "i8mm")==0 )     return das_sysctl_flag("hw.optional.arm.FEAT_I8MM");
        if ( strcmp(f, "bf16")==0 )     return das_sysctl_flag("hw.optional.arm.FEAT_BF16");
        if ( strcmp(f, "fullfp16")==0 ) return das_sysctl_flag("hw.optional.arm.FEAT_FP16");
        if ( strcmp(f, "lse")==0 )      return das_sysctl_flag("hw.optional.arm.FEAT_LSE");
        if ( strcmp(f, "rdm")==0 )      return das_sysctl_flag("hw.optional.arm.FEAT_RDM");
        if ( strcmp(f, "sha3")==0 )     return das_sysctl_flag("hw.optional.arm.FEAT_SHA3");
        if ( strcmp(f, "crc")==0 )      return das_sysctl_flag("hw.optional.armv8_crc32");
        if ( strcmp(f, "sve")==0 )      return das_sysctl_flag("hw.optional.arm.FEAT_SVE");
        return false;
    #elif defined(__linux__)
        const unsigned long hw  = getauxval(AT_HWCAP);
        const unsigned long hw2 = getauxval(AT_HWCAP2);
        if ( strcmp(f, "dotprod")==0 )  return (hw  & HWCAP_ASIMDDP) != 0;
        if ( strcmp(f, "i8mm")==0 )     return (hw2 & HWCAP2_I8MM) != 0;
        if ( strcmp(f, "bf16")==0 )     return (hw2 & HWCAP2_BF16) != 0;
        if ( strcmp(f, "fullfp16")==0 ) return (hw  & HWCAP_ASIMDHP) != 0;
        if ( strcmp(f, "lse")==0 )      return (hw  & HWCAP_ATOMICS) != 0;
        if ( strcmp(f, "rdm")==0 )      return (hw  & HWCAP_ASIMDRDM) != 0;
        if ( strcmp(f, "sha3")==0 )     return (hw  & HWCAP_SHA3) != 0;
        if ( strcmp(f, "crc")==0 )      return (hw  & HWCAP_CRC32) != 0;
        if ( strcmp(f, "sve")==0 )      return (hw  & HWCAP_SVE) != 0;
        return false;
    #elif defined(_WIN32)
        #ifdef PF_ARM_V82_DP_INSTRUCTIONS_AVAILABLE
        if ( strcmp(f, "dotprod")==0 )
            return IsProcessorFeaturePresent(PF_ARM_V82_DP_INSTRUCTIONS_AVAILABLE) != 0;
        #endif
        if ( strcmp(f, "crc")==0 )
            return IsProcessorFeaturePresent(PF_ARM_V8_CRC32_INSTRUCTIONS_AVAILABLE) != 0;
        return false;
    #else
        (void)f;
        return false;
    #endif
    }
#endif

#if defined(DAS_ARCH_X64) || defined(DAS_ARCH_X86)
    static void das_cpuidex ( int leaf, int subleaf, int * regs ) {
        #if defined(_MSC_VER)
            __cpuidex(regs, leaf, subleaf);
        #else
            unsigned int a=0, b=0, c=0, d=0;
            __get_cpuid_count(unsigned(leaf), unsigned(subleaf), &a, &b, &c, &d);
            regs[0]=int(a); regs[1]=int(b); regs[2]=int(c); regs[3]=int(d);
        #endif
    }
    static uint64_t das_xgetbv0 () {
        #if defined(_MSC_VER)
            return _xgetbv(0);
        #else
            unsigned int eax, edx;
            __asm__ volatile ( "xgetbv" : "=a"(eax), "=d"(edx) : "c"(0u) );
            return (uint64_t(edx) << 32u) | eax;
        #endif
    }
#endif

    // include/daScript/simulate/ARCHITECTURE_FUSED_MATH.md#cpu-query
    bool das_cpu_supports ( const char * feature ) {
        if ( !feature ) return false;
#if defined(DAS_ARCH_ARM64)
        if ( strcmp(feature, "neon")==0 ) return true;
        if ( strcmp(feature, "fp-armv8")==0 ) return true;
        return das_arm64_feature(feature);
#elif defined(__x86_64__) || defined(_M_X64) || defined(__i386) || defined(_M_IX86)
        int leaf0[4] = {0,0,0,0};
        das_cpuidex(0, 0, leaf0);
        int leaf1[4] = {0,0,0,0};
        if ( leaf0[0] >= 1 ) das_cpuidex(1, 0, leaf1);
        int leaf7[4] = {0,0,0,0};
        if ( leaf0[0] >= 7 ) das_cpuidex(7, 0, leaf7);
        int leaf7_sub1[4] = {0,0,0,0};
        if ( leaf0[0] >= 7 && leaf7[0] >= 1 ) das_cpuidex(7, 1, leaf7_sub1);
        int ext_leaf0[4] = {0,0,0,0};
        das_cpuidex(int(0x80000000u), 0, ext_leaf0);
        int ext_leaf1[4] = {0,0,0,0};
        if ( uint32_t(ext_leaf0[0]) >= 0x80000001u ) das_cpuidex(int(0x80000001u), 0, ext_leaf1);
        const bool osxsave = (leaf1[2] & (1<<27)) != 0;
        const uint64_t xcr0 = osxsave ? das_xgetbv0() : 0;
        const bool os_ymm = (xcr0 & 0x6) == 0x6;
        const bool os_zmm = (xcr0 & 0xE6) == 0xE6;
        const bool os_amx = (xcr0 & 0x60000) == 0x60000;
        if ( strcmp(feature, "sse4.2")==0 )     return (leaf1[2] & (1<<20)) != 0;
        if ( strcmp(feature, "lzcnt")==0 )      return (ext_leaf1[2] & (1<<5)) != 0;
        if ( strcmp(feature, "bmi")==0 )        return (leaf7[1] & (1<<3)) != 0;
        if ( strcmp(feature, "fma")==0 )        return os_ymm && (leaf1[2] & (1<<12)) != 0;
        if ( strcmp(feature, "f16c")==0 )       return os_ymm && (leaf1[2] & (1<<29)) != 0;
        if ( strcmp(feature, "avx")==0 )        return os_ymm && (leaf1[2] & (1<<28)) != 0;
        if ( strcmp(feature, "avx2")==0 )       return os_ymm && (leaf7[1] & (1<<5)) != 0;
        if ( strcmp(feature, "avxvnni")==0 )    return os_ymm && (leaf7_sub1[0] & (1<<4)) != 0;
        if ( strcmp(feature, "avxvnniint8")==0 ) return os_ymm && (leaf7_sub1[3] & (1<<4)) != 0;
        if ( strcmp(feature, "avx512f")==0 )    return os_zmm && (leaf7[1] & (1<<16)) != 0;
        if ( strcmp(feature, "avx512bw")==0 )   return os_zmm && (leaf7[1] & (1<<30)) != 0;
        if ( strcmp(feature, "avx512vl")==0 )   return os_zmm && (leaf7[1] & (1u<<31)) != 0;
        if ( strcmp(feature, "avx512vnni")==0 ) return os_zmm && (leaf7[2] & (1<<11)) != 0;
        if ( strcmp(feature, "avx512vbmi")==0 ) return os_zmm && (leaf7[2] & (1<<1)) != 0;
        if ( strcmp(feature, "avx512bf16")==0 ) return os_zmm && (leaf7_sub1[0] & (1<<5)) != 0;
        if ( strcmp(feature, "amx-tile")==0 )   return os_amx && (leaf7[3] & (1<<24)) != 0;
        if ( strcmp(feature, "amx-int8")==0 )   return os_amx && (leaf7[3] & (1<<24)) != 0 && (leaf7[3] & (1<<25)) != 0;
        if ( strcmp(feature, "amx-bf16")==0 )   return os_amx && (leaf7[3] & (1<<24)) != 0 && (leaf7[3] & (1<<22)) != 0;
        if ( strcmp(feature, "amx-fp16")==0 )   return os_amx && (leaf7[3] & (1<<24)) != 0 && (leaf7_sub1[0] & (1<<21)) != 0;
#elif defined(__wasm_simd128__)
        if ( strcmp(feature, "simd128")==0 ) return true;
#endif
        return false;
    }
}
