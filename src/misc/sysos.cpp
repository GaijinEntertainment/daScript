#include "daScript/misc/platform.h"

#include "daScript/misc/sysos.h"
#include "daScript/misc/das_root.h"

#if defined(__linux__)
    #include "cgroup_memory.h"
#endif

#if !defined(DAS_NO_FILEIO) && !defined(_EMSCRIPTEN_VER) && (defined(__linux__) || defined(__APPLE__) || defined(__HAIKU__))
    #include <filesystem>
    #define DAS_ROOT_STD_FILESYSTEM 1
#else
    #define DAS_ROOT_STD_FILESYSTEM 0
#endif

#if defined(_WIN32) && !defined(_GAMING_XBOX) && !defined(_DURANGO)
    #include <filesystem>
// All Windows toolchains use the same <windows.h> Win32 API for executable
// path, dynamic loader, and hardware breakpoints. The old _MSC_VER gate sent
// clang-mingw / gcc-mingw to the platform-fallback branch, which fatally
// throws on getExecutablePathName().
    #define WIN32_LEAN_AND_MEAN
    #include <windows.h>
    #include <shellapi.h>
    #if defined(_MSC_VER)
        #pragma comment(lib, "shell32.lib")
    #endif
    namespace das {

        int runMainWithUtf8Arguments ( int (*entry)(int, char **), int argc, char * argv[] ) {
            int wargc = 0;
            wchar_t ** wargv = CommandLineToArgvW(GetCommandLineW(), &wargc);
            if ( !wargv ) return entry(argc, argv);
            vector<string> utf8(wargc);
            vector<char *> uargv(wargc + 1, nullptr);
            for ( int i=0; i < wargc; ++i ) {
                int n = WideCharToMultiByte(CP_UTF8, 0, wargv[i], -1, nullptr, 0, nullptr, nullptr);
                if ( n > 0 ) {
                    utf8[i].resize(n);
                    if ( WideCharToMultiByte(CP_UTF8, 0, wargv[i], -1, &utf8[i][0], n, nullptr, nullptr) != n ) {
                        utf8[i].clear();
                    }
                }
                uargv[i] = const_cast<char *>(utf8[i].c_str());
            }
            LocalFree(wargv);
            return entry(wargc, uargv.data());
        }

        __forceinline void setBits ( DWORD64 & dw, int lowBit, int bits, int newValue ) {
            DWORD64 mask = (DWORD64(1) << bits) - 1;
            dw = (dw & ~(mask << lowBit)) | (DWORD64(newValue) << lowBit);
        }

        __forceinline void setBits ( DWORD & dw, int lowBit, int bits, int newValue ) {
            DWORD mask = (DWORD(1) << bits) - 1;
            dw = (dw & ~(mask << lowBit)) | (DWORD(newValue) << lowBit);
        }

#if !defined(_M_ARM64)
        int GetLogicalProcessorCountInWindows() {
            DWORD returnLength = 0;
            vector<unsigned char> buffer;
            PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX info = nullptr;
            // First, call to get the size of the data needed.
            GetLogicalProcessorInformationEx(RelationAll, NULL, &returnLength);
            buffer.resize(returnLength);
            // Now retrieve the data.
            if (GetLogicalProcessorInformationEx(RelationAll, reinterpret_cast<SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX *>(buffer.data()), &returnLength)) {
                int logicalProcessorCount = 0;
                DWORD offset = 0;
                // Parse the returned buffer for processor information
                while (offset < returnLength) {
                    info = reinterpret_cast<SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX *>(buffer.data() + offset);
                    if (info->Relationship == RelationProcessorCore) {
                        // For each core, count the number of set bits in the GroupMask
                        for (int i = 0; i < info->Processor.GroupCount; ++i) {
                            auto mask = info->Processor.GroupMask[i].Mask;
                            // Count bits set to 1 in the processor mask
                            while (mask) {
                                logicalProcessorCount += (mask & 1);
                                mask >>= 1;
                            }
                        }
                    }
                    offset += info->Size;
                }
                return logicalProcessorCount;
            }
            return 0;
        }

        int GetPhysicalCoreCountInWindows() {
            DWORD returnLength = 0;
            vector<unsigned char> buffer;
            PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX info = nullptr;
            GetLogicalProcessorInformationEx(RelationProcessorCore, NULL, &returnLength);
            buffer.resize(returnLength);
            if (GetLogicalProcessorInformationEx(RelationProcessorCore, reinterpret_cast<SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX *>(buffer.data()), &returnLength)) {
                int coreCount = 0;
                DWORD offset = 0;
                while (offset < returnLength) {
                    info = reinterpret_cast<SYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX *>(buffer.data() + offset);
                    if (info->Relationship == RelationProcessorCore) {
                        coreCount++;    // one record per physical core, SMT siblings collapsed
                    }
                    offset += info->Size;
                }
                return coreCount;
            }
            return 0;
        }

        bool g_isVHSet = false;
        void ( * g_HwBpHandler ) ( int, void * ) = nullptr;

        LONG NTAPI VEH_handler ( struct _EXCEPTION_POINTERS* ExceptionInfo ) {
            if ( ExceptionInfo->ContextRecord->Dr6 & 0x0f ) {
                if ( g_HwBpHandler ) {
                    if ( ExceptionInfo->ContextRecord->Dr6 & 1 ) g_HwBpHandler(0, (void *) ExceptionInfo->ContextRecord->Dr0 );
                    if ( ExceptionInfo->ContextRecord->Dr6 & 2 ) g_HwBpHandler(1, (void *) ExceptionInfo->ContextRecord->Dr1 );
                    if ( ExceptionInfo->ContextRecord->Dr6 & 4 ) g_HwBpHandler(2, (void *) ExceptionInfo->ContextRecord->Dr2 );
                    if ( ExceptionInfo->ContextRecord->Dr6 & 8 ) g_HwBpHandler(3, (void *) ExceptionInfo->ContextRecord->Dr3 );
                }
                return EXCEPTION_CONTINUE_EXECUTION;
            }
            return EXCEPTION_CONTINUE_SEARCH;
        }

        void hwSetBreakpointHandler ( void (* handler ) ( int, void * ) ) {
            g_HwBpHandler = handler;
        }

        int hwBreakpointSet ( void * address, int len, int when ) {
            if ( !g_isVHSet ) {
                g_isVHSet = true;
                AddVectoredExceptionHandler(1, VEH_handler);
            }
            CONTEXT cxt;
            HANDLE thisThread = GetCurrentThread();
            cxt.ContextFlags = CONTEXT_DEBUG_REGISTERS;
            if ( !GetThreadContext(thisThread, &cxt) ) return -1;
            int bp_index = 0;
            for ( bp_index=0; bp_index!=4; ++bp_index ) {
                uint32_t mask = uint32_t(1) << (bp_index*2);
                if ( (uint32_t(cxt.Dr7) & mask) == 0u ) {
                    break;
                }
            }
            switch ( bp_index ) {
            case 0:     cxt.Dr0 = intptr_t(address); break;
            case 1:     cxt.Dr1 = intptr_t(address); break;
            case 2:     cxt.Dr2 = intptr_t(address); break;
            case 3:     cxt.Dr3 = intptr_t(address); break;
            default:    return -1;
            }
            setBits(cxt.Dr7, 16 + (bp_index*4), 2, when);
            setBits(cxt.Dr7, 18 + (bp_index*4), 2, len);
            setBits(cxt.Dr7, bp_index*2,        1, 1);
            if ( !SetThreadContext(thisThread, &cxt) ) return -1;
            return bp_index;
        }

        bool hwBreakpointClear ( int bp_index ) {
            if ( bp_index==-1 ) return false;
            CONTEXT cxt;
            HANDLE thisThread = GetCurrentThread();
            cxt.ContextFlags = CONTEXT_DEBUG_REGISTERS;
            if (!GetThreadContext(thisThread, &cxt)) return false;
            setBits(cxt.Dr7, bp_index*2, 1, 0);
            if (!SetThreadContext(thisThread, &cxt)) return false;
            return true;
        }
#else
        void hwSetBreakpointHandler(void (*) (int, void *)) {}
        int hwBreakpointSet(void *, int, int) { return -1; }
        bool hwBreakpointClear(int) { return false; }
#endif

        static string module_file_name_utf8 ( HMODULE module ) {
            wchar_t wide[4096];
            DWORD len = GetModuleFileNameW(module, wide, 4096);
            if ( !len || len >= 4096 ) return "";
            return das_wide_to_utf8(std::wstring(wide, len).c_str());
        }
        size_t getExecutablePathName(char* pathName, size_t pathNameCapacity) {
            string utf8 = module_file_name_utf8(NULL);
            if ( utf8.empty() || utf8.size() + 1 > pathNameCapacity ) {
                if ( pathNameCapacity ) pathName[0] = '\0';
                return 0;
            }
            memcpy(pathName, utf8.data(), utf8.size() + 1);
            return utf8.size();
        }
        string getModuleFileNameOf ( const void * address ) {
            HMODULE module = NULL;
            if ( !GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT, (LPCWSTR)address, &module) ) return "";
            return module_file_name_utf8(module);
        }
        string getExecutablePathUtf8() {
            return module_file_name_utf8(NULL);
        }
        void * loadDynamicLibrary ( const char * fileName ) {
            // src/misc/ARCHITECTURE.md#bare-library-name
            std::wstring wideName = das_utf8_to_wide(fileName);
            const wchar_t * loadPath = wideName.c_str();
            wchar_t fullPath[MAX_PATH];
            const bool hasPath = fileName && (strchr(fileName, '/') || strchr(fileName, '\\'));
            if ( !hasPath ) {
                return LoadLibraryW(loadPath);
            }
            DWORD got = GetFullPathNameW(loadPath, MAX_PATH, fullPath, nullptr);
            if ( got > 0 && got < MAX_PATH ) loadPath = fullPath;
            // LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR  — also search the loaded DLL's own dir
            //                                     for its imports (lets bundles ship a
            //                                     module's native deps colocated under
            //                                     <bundle>/modules/<X>/).
            // LOAD_LIBRARY_SEARCH_APPLICATION_DIR — preserves the legacy behavior
            //                                       (deps next to the .exe still resolve).
            // LOAD_LIBRARY_SEARCH_DEFAULT_DIRS — system32 / safe defaults.
            return LoadLibraryExW(loadPath, NULL,
                LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR |
                LOAD_LIBRARY_SEARCH_APPLICATION_DIR |
                LOAD_LIBRARY_SEARCH_USER_DIRS |
                LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
        }
        void * getFunctionAddress ( void * module, const char * func ) {
            return (void*)GetProcAddress(HMODULE(module),func);
        }
        void * getLibraryHandle ( const char * moduleName ) {
            return GetModuleHandleA(moduleName);
        }
        string getDynamicLibraryError ( void ) {
            DWORD err = GetLastError();
            if ( err == 0 ) return "";
            LPSTR buf = nullptr;
            DWORD n = FormatMessageA(
                FORMAT_MESSAGE_ALLOCATE_BUFFER | FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS,
                nullptr, err, MAKELANGID(LANG_NEUTRAL, SUBLANG_DEFAULT),
                (LPSTR)&buf, 0, nullptr);
            string msg = (n && buf) ? string(buf, n) : ("error code " + to_string(err));
            if ( buf ) LocalFree(buf);
            while ( !msg.empty() && (msg.back()=='\r' || msg.back()=='\n') ) msg.pop_back();
            return msg;
        }
        string normalizeFileName ( const char * fileName ) {
            // das strings are UTF-8; the ANSI variant misreads non-ANSI names, so go wide
            wchar_t wideName[MAX_PATH];
            if ( !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, fileName ? fileName : "", -1, wideName, MAX_PATH) )
                return "";
            wchar_t buffer[MAX_PATH];
            auto ret = GetFullPathNameW(wideName, MAX_PATH, buffer, nullptr);
            if ( !ret || ret >= MAX_PATH ) return "";
            char utf8[MAX_PATH * 4];
            if ( !WideCharToMultiByte(CP_UTF8, 0, buffer, -1, utf8, int(sizeof(utf8)), nullptr, nullptr) )
                return "";
            string result = utf8;
            // GetFullPathNameW may leave a trailing backslash for directory
            // paths (e.g. "./" -> "D:\foo\"). Trim it for consistency.
            if ( result.size()>3 && (result.back()=='\\' || result.back()=='/') )
                result.pop_back();
            return result;
        }
        bool closeLibrary ( void * module ) {
            return FreeLibrary(HMODULE(module));
        }
    }
#elif defined(__linux__) || defined(_EMSCRIPTEN_VER)
    #include <unistd.h>
    #include <dlfcn.h>
    namespace das {
        void hwSetBreakpointHandler ( void (*) ( int, void * ) ) { }
        int hwBreakpointSet ( void *, int, int ) {
            return -1;
        }
        bool hwBreakpointClear ( int ) {
            return false;
        }
        size_t getExecutablePathName(char* pathName, size_t pathNameCapacity) {
#if defined(_EMSCRIPTEN_VER)
            // wasm-standalone has no /proc/self/exe; readlink would import
            // env::__syscall_readlinkat which wasi-only hosts can't satisfy.
            if (pathNameCapacity > 0) pathName[0] = '\0';
            return 0;
#else
            ssize_t pathNameSize = readlink("/proc/self/exe", pathName, pathNameCapacity - 1);
            if ( pathNameSize < 0 ) pathNameSize = 0;
            pathName[pathNameSize] = '\0';
            return size_t(pathNameSize);
#endif
        }
        void * loadDynamicLibrary ( const char * lib ) {
            // RTLD_GLOBAL so symbols from loaded .shared_module files
            // (e.g. live_host_*) are visible to dlsym(RTLD_DEFAULT) in
            // host executables like daslang-live.
            return dlopen(lib,RTLD_LAZY|RTLD_GLOBAL);
        }
        void * getFunctionAddress ( void * lib, const char * name ) {
            return lib ? dlsym(lib, name) : nullptr;
        }
        void * getLibraryHandle ( const char * lib ) {
            return dlopen(lib,RTLD_LAZY|RTLD_GLOBAL);
        }
        string getDynamicLibraryError ( void ) {
            const char * e = dlerror();
            return e ? e : "";
        }
        string normalizeFileName ( const char * fileName ) {
            char buffer[PATH_MAX];
            if ( realpath(fileName, buffer) != nullptr ) {
                return buffer;
            } else {
                // If realpath fails (e.g., file doesn't exist), fallback
                return fileName ? fileName : "";
            }
        }
        bool closeLibrary ( void * module ) {
            return dlclose(module) == 0;
        }
    }
#elif defined(__APPLE__)
    #include <mach-o/dyld.h>
    #include <mach/mach_types.h>
    #include <mach/mach_init.h>
    #include <mach/mach_host.h>
    #include <mach/mach_port.h>
    #include <mach/thread_act.h>
    #include <pthread.h>
    #include <limits.h>
    #include <signal.h>
    #include <dlfcn.h>
    #include <inttypes.h>
    namespace das {

        /*
        // ARM64 debug registers
        __uint64_t __bvr[16];
        __uint64_t __bcr[16];
        __uint64_t __wvr[16];
        __uint64_t __wcr[16];
        __uint64_t __mdscr_el1;
        */

        __forceinline void setBits ( uint64_t & dw, int lowBit, int bits, int newValue ) {
            uint64_t mask = (uint64_t(1) << bits) - 1;
            dw = (dw & ~(mask << lowBit)) | (uint64_t(newValue) << lowBit);
        }

        static bool g_isHandlerSet = false;
        static void ( * g_HwBpHandler ) ( int, void * ) = nullptr;

        #if defined(__arm64__)

            #define ARM64_NUM_WP    16

            static uint64_t g_HwBpAddress = 0;
            static int      g_HwBpMask = 0;

            __forceinline int fls(int x) {
                return x ? sizeof(x) * 8 - __builtin_clz(x) : 0;
            }
            __forceinline int ffs(int x)   {
                return __builtin_ffs(x);
            }
            uint64_t get_distance_from_watchpoint (uint64_t addr, uint64_t val,    int len ) {
                uint64_t wp_low, wp_high;
                uint32_t lens, lene;
                lens = ffs(len);
                lene = fls(len);
                wp_low = val + lens;
                wp_high = val + lene;
                if (addr < wp_low)
                    return wp_low - addr;
                else if (addr > wp_high)
                    return addr - wp_high;
                else
                    return 0;
            }

            uint64_t encode_ctrl_reg ( HwBpSize len, HwBpType type, bool enabled ) {
                uint64_t val = 0;
                if ( enabled ) val |= 0x1ul;
                switch ( len ) {
                    case HwBp_1: val |= (0x01) << 5; break;
                    case HwBp_2: val |= (0x03) << 5; break;
                    case HwBp_4: val |= (0x0f) << 5; break;
                    case HwBp_8: val |= (0xff) << 5; break;
                }
                switch ( type ) {
                    case HwBp_Execute:      val |= (4  )<<3;    break;
                    case HwBp_Write:        val |= (2  )<<3;    break;  // write=2
                    case HwBp_ReadWrite:    val |= (1|2)<<3;    break;  // read=1
                }
                uint64_t priv = 0;
                val |= priv << 1;
                return val;
            }
        #endif

        void sigTrapHandler (int sig, siginfo_t* siginfo, void * ptr) {
            thread_t mythread = mach_thread_self();
        #if defined(__x86_64__)
            struct x86_debug_state dr;
            mach_msg_type_number_t dr_count = x86_DEBUG_STATE_COUNT;
            thread_get_state(mythread, x86_DEBUG_STATE, (thread_state_t) &dr, &dr_count);
            if ( dr.uds.ds64.__dr6 & 0x0f ) {
                if ( g_HwBpHandler ) {
                    if ( dr.uds.ds64.__dr6 & 1 ) g_HwBpHandler(0, (void *) dr.uds.ds64.__dr0 );
                    if ( dr.uds.ds64.__dr6 & 2 ) g_HwBpHandler(1, (void *) dr.uds.ds64.__dr1 );
                    if ( dr.uds.ds64.__dr6 & 4 ) g_HwBpHandler(2, (void *) dr.uds.ds64.__dr2 );
                    if ( dr.uds.ds64.__dr6 & 8 ) g_HwBpHandler(3, (void *) dr.uds.ds64.__dr3 );
                }
            }
        #elif defined(__arm64__)
            arm_debug_state64_t dr;
            mach_msg_type_number_t dr_count = ARM_DEBUG_STATE64_COUNT;
            thread_get_state(mythread, ARM_DEBUG_STATE64, (thread_state_t) &dr, &dr_count);
            uint64_t min_dist = -1ul, dist;
            int closest_match = 0;
            ucontext_t * ucontext = (ucontext_t *) ptr;
            if ( g_HwBpAddress ) {   // if we are in single step mode
                // drop hw bp mode mode
                g_HwBpAddress = 0;
                auto hw_bp_index = 0;
                dr.__bcr[hw_bp_index] = 0;
                // re-enable breakpoints
                for ( int i=0; i!=ARM64_NUM_WP; ++i ) {
                    if ( g_HwBpMask & (1<<i) ) {
                        dr.__wcr[i] |= 1;
                    }
                }
                // and done
                thread_set_state(mythread, ARM_DEBUG_STATE64, (thread_state_t) &dr, dr_count);
            } else {
                // find which breakpoint caused it
                uint64_t addr = ucontext->uc_mcontext->__es.__far;
                for ( int wpi=0; wpi!=ARM64_NUM_WP; ++wpi ) {
                    uint64_t val = dr.__wvr[wpi];
                    uint64_t ctrl_reg = dr.__wcr[wpi];
                    bool enabled = ctrl_reg & 1;
                    int len = (ctrl_reg>>5) & 0xff;
                    if ( enabled ) {
                        dist = get_distance_from_watchpoint(addr, val, len);
                        if (dist < min_dist) {
                            min_dist = dist;
                            closest_match = wpi;
                        }
                        if ( dist==0 ) break;
                    }
                }
                // call handler of that breakpoint
                g_HwBpHandler(closest_match, (void*)addr);
                // save hw breakpoints in the mask, disable all hw breakpoints
                g_HwBpMask = 0;
                for ( int i=0; i!=ARM64_NUM_WP; ++i ) {
                    if ( dr.__wcr[i] & 1 ) {
                        g_HwBpMask |= 1<<i;
                        dr.__wcr[i] &= ~1ul;
                    }
                }
                // set hw breakpoint on next instruction
                uint32_t control_value = (0xfu << 5) | 7;
                g_HwBpAddress = ( ucontext->uc_mcontext->__ss.__pc + 4 ) & ~0x3ul;
                auto hw_bp_index = 0;
                if ( dr.__bcr[hw_bp_index] & 0x1ul ) {
                    DAS_VERIFYF(false, "hw bp already set");
                } else {
                    dr.__bcr[hw_bp_index] = control_value;
                    dr.__bvr[hw_bp_index] = g_HwBpAddress;
                }
                // and done
                thread_set_state(mythread, ARM_DEBUG_STATE64, (thread_state_t) &dr, dr_count);
            }
        #endif
        }

        void hwSetBreakpointHandler ( void (* handler ) ( int, void * ) ) {
            g_HwBpHandler = handler;
        }

        int hwBreakpointSet ( void * address, int len, int when ) {
            if ( !g_isHandlerSet ) {
                g_isHandlerSet = true;
                struct sigaction act;
                memset (&act, 0, sizeof(act));
                act.sa_sigaction = sigTrapHandler;
                act.sa_flags = SA_SIGINFO|SA_ONSTACK;
                if ( sigaction(SIGTRAP, &act, 0)!=0 ) {
                    g_isHandlerSet = false;
                    return -1;
                }
                if ( sigaction(SIGINT, &act, 0)!=0 ) {
                    g_isHandlerSet = false;
                    return -1;
                }
            }
        #if defined(__x86_64__)
            thread_t mythread = mach_thread_self();
            struct x86_debug_state dr;
            mach_msg_type_number_t dr_count = x86_DEBUG_STATE_COUNT;
            thread_get_state(mythread, x86_DEBUG_STATE, (thread_state_t) &dr, &dr_count);
            int bp_index = 0;
            for ( bp_index=0; bp_index!=4; ++bp_index ) {
                uint32_t mask = uint32_t(1) << (bp_index*2);
                if ( (uint32_t(dr.uds.ds64.__dr7) & mask) == 0u ) {
                    break;
                }
            }
            switch ( bp_index ) {
            case 0:     dr.uds.ds64.__dr0 = intptr_t(address); break;
            case 1:     dr.uds.ds64.__dr1 = intptr_t(address); break;
            case 2:     dr.uds.ds64.__dr2 = intptr_t(address); break;
            case 3:     dr.uds.ds64.__dr3 = intptr_t(address); break;
            default:    return -1;
            }
            setBits(dr.uds.ds64.__dr7, 16 + (bp_index*4), 2, when);
            setBits(dr.uds.ds64.__dr7, 18 + (bp_index*4), 2, len);
            setBits(dr.uds.ds64.__dr7, bp_index*2,        1, 1);
            dr_count = x86_DEBUG_STATE_COUNT;
            thread_set_state(mythread, x86_DEBUG_STATE, (thread_state_t) &dr, dr_count);
            return bp_index;
        #elif defined(__arm64__)
            thread_t mythread = mach_thread_self();
            arm_debug_state64_t dr;
            mach_msg_type_number_t dr_count = ARM_DEBUG_STATE64_COUNT;
            thread_get_state(mythread, ARM_DEBUG_STATE64, (thread_state_t) &dr, &dr_count);
            int bp_index = 0;
            for ( bp_index=0; bp_index!=ARM64_NUM_WP; ++bp_index ) {
                uint64_t ctrl_reg = dr.__wcr[bp_index];
                bool enabled = ctrl_reg & 1;
                if ( !enabled ) {
                    break;
                }
            }
            if ( bp_index<0 || bp_index>=ARM64_NUM_WP ) return -1;
            dr.__wvr[bp_index] = intptr_t(address);
            dr.__wcr[bp_index] = encode_ctrl_reg(HwBpSize(len),HwBpType(when),true);
            thread_set_state(mythread, ARM_DEBUG_STATE64, (thread_state_t) &dr, dr_count);
            return bp_index;
        #else
            return -1;
        #endif
        }

        bool hwBreakpointClear ( int bp_index ) {
            if ( bp_index==-1 ) return false;
        #if defined(__x86_64__)
            thread_t mythread = mach_thread_self();
            struct x86_debug_state dr;
            mach_msg_type_number_t dr_count = x86_DEBUG_STATE_COUNT;
            thread_get_state(mythread, x86_DEBUG_STATE, (thread_state_t) &dr, &dr_count);
            setBits(dr.uds.ds64.__dr7, bp_index*2, 1, 0);
            dr_count = x86_DEBUG_STATE_COUNT;
            thread_set_state(mythread, x86_DEBUG_STATE, (thread_state_t) &dr, dr_count);
            return true;
        #elif defined(__arm64__)
            thread_t mythread = mach_thread_self();
            arm_debug_state64_t dr;
            mach_msg_type_number_t dr_count = ARM_DEBUG_STATE64_COUNT;
            thread_get_state(mythread, ARM_DEBUG_STATE64, (thread_state_t) &dr, &dr_count);
            dr.__wcr[bp_index] = encode_ctrl_reg(HwBp_1,HwBp_ReadWrite,false);
            thread_set_state(mythread, ARM_DEBUG_STATE64, (thread_state_t) &dr, dr_count);
        #endif
            return false;
        }

        size_t getExecutablePathName(char* pathName, size_t pathNameCapacity) {
            uint32_t pathNameSize = 0;
            _NSGetExecutablePath(NULL, &pathNameSize);
            if (pathNameSize > pathNameCapacity)
                pathNameSize = pathNameCapacity;
            if (!_NSGetExecutablePath(pathName, &pathNameSize)) {
                char real[PATH_MAX];
                if (realpath(pathName, real) != NULL) {
                    pathNameSize = strlen(real);
                    memcpy(pathName, real, pathNameSize+1);
                }
                return pathNameSize;
            }
            return 0;
        }
        void * loadDynamicLibrary ( const char * lib ) {
            // RTLD_GLOBAL — see Linux note above.
            return dlopen(lib,RTLD_LAZY|RTLD_GLOBAL);
        }
        void * getFunctionAddress ( void * lib, const char * name ) {
            return lib ? dlsym(lib, name) : nullptr;
        }
        void * getLibraryHandle ( const char * lib ) {
            return dlopen(lib,RTLD_LAZY|RTLD_GLOBAL);
        }
        string getDynamicLibraryError ( void ) {
            const char * e = dlerror();
            return e ? e : "";
        }
        string normalizeFileName ( const char * fileName ) {
            char buffer[PATH_MAX];

            // Use realpath to resolve the absolute path and normalize it
            if (realpath(fileName, buffer) != nullptr) {
                return buffer;
            } else {
                // If realpath fails (e.g., file doesn't exist), fallback
                return fileName ? fileName : "";
            }
        }
        bool closeLibrary ( void * module ) {
            return dlclose(module) == 0;
        }
    }
#elif defined __HAIKU__
    #include <unistd.h>
    #include <dlfcn.h>
    #include <image.h>
    namespace das {
        static char executablePath[MAXPATHLEN];
        extern "C" void
        initialize_before(image_id ourImage) {
            image_info ii;
            get_image_info(ourImage, &ii);
            snprintf(executablePath, sizeof(executablePath), "%s", ii.name);
        }
        void hwSetBreakpointHandler ( void (*) ( int, void * ) ) { }
        int hwBreakpointSet ( void *, int, int ) {
            return -1;
        }
        bool hwBreakpointClear ( int ) {
            return false;
        }
        size_t getExecutablePathName(char* pathName, size_t pathNameCapacity) {
            return snprintf(pathName, pathNameCapacity, "%s", executablePath);
        }
        void * loadDynamicLibrary ( const char * lib ) {
            // RTLD_GLOBAL — see Linux note above.
            return dlopen(lib,RTLD_LAZY|RTLD_GLOBAL);
        }
        void * getFunctionAddress ( void * lib, const char * name ) {
            return lib ? dlsym(lib, name) : nullptr;
        }
        void * getLibraryHandle ( const char * lib ) {
            return dlopen(lib,RTLD_LAZY|RTLD_GLOBAL);
        }
        string getDynamicLibraryError ( void ) {
            const char * e = dlerror();
            return e ? e : "";
        }
        string normalizeFileName ( const char * fileName ) {
            // TODO: implement
            return "";
        }
        bool closeLibrary ( void * ) {
            // TODO: implement
            return false;
        }
    }
#else
    namespace das {
        void hwSetBreakpointHandler ( void (*) ( int, void * ) ) { }
        int hwBreakpointSet ( void *, int, int ) {
            return -1;
        }
        bool hwBreakpointClear ( int ) {
            return false;
        }
        size_t getExecutablePathName(char*, size_t) {
            DAS_FATAL_ERROR("platforms without getExecutablePathName should not use default getDasRoot");
            return 0;
        }
        void * loadDynamicLibrary ( const char *  ) {
            // TODO: implement
            return nullptr;
        }
        void * getFunctionAddress ( void *, const char * ) {
            // TODO: implement
            return nullptr;
        }
        void * getLibraryHandle ( const char *  ) {
            // TODO: implement
            return nullptr;
        }
        string getDynamicLibraryError ( void ) {
            return "";
        }
        string normalizeFileName ( const char * fileName ) {
            // TODO: implement
            return "";
        }
        bool closeLibrary ( void * ) {
            // TODO: implement
            return false;
        }
    }
#endif

namespace das {
    string getExecutableFileName ( void ) {
        char buffer[4096];
        size_t len = getExecutablePathName(buffer, sizeof(buffer));
        return len ? string(buffer, len) : string();
    }

#if !(defined(_WIN32) && !defined(_GAMING_XBOX) && !defined(_DURANGO))
    int runMainWithUtf8Arguments ( int (*entry)(int, char **), int argc, char * argv[] ) {
        return entry(argc, argv);
    }
    string getExecutablePathUtf8 ( void ) {
        return getExecutableFileName();
    }
    string getModuleFileNameOf ( const void * address ) {
#if !defined(DAS_NO_FILEIO) && !defined(_EMSCRIPTEN_VER) && (defined(__linux__) || defined(__APPLE__) || defined(__HAIKU__))
        Dl_info info;
        if ( !dladdr(address, &info) || !info.dli_fname ) return "";
        if ( info.dli_fname[0] != '/' ) return getExecutableFileName();
        return info.dli_fname;
#endif
        return "";
    }
#endif

    string getHostBinaryFileName ( const void * entry ) {
        string binary = getModuleFileNameOf(entry);
        return binary.empty() ? getExecutableFileName() : binary;
    }

    string getRuntimeLibraryFileName ( void ) {
        static const char insideRuntime = 0;
        return getModuleFileNameOf(&insideRuntime);
    }

    uint64_t getAvailableMemory ( void ) {
#if defined(_WIN32) && !defined(_GAMING_XBOX) && !defined(_DURANGO)
        MEMORYSTATUSEX status;
        status.dwLength = sizeof(status);
        return GlobalMemoryStatusEx(&status) ? uint64_t(status.ullAvailPhys) : 0;
#elif defined(__linux__)
        long long available = detail::read_keyed_ll("/proc/meminfo", "MemAvailable:") * 1024;
        return uint64_t(detail::cgroup_available_memory("/sys/fs/cgroup", "/proc/self/cgroup", available));
#elif defined(__APPLE__)
        vm_statistics64_data_t stats;
        mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
        mach_port_t host = mach_host_self();
        bool known = host_statistics64(host, HOST_VM_INFO64, host_info64_t(&stats), &count)==KERN_SUCCESS;
        mach_port_deallocate(mach_task_self(), host);
        return known ? (uint64_t(stats.free_count) + stats.inactive_count) * uint64_t(vm_kernel_page_size) : 0;
#else
        return 0;
#endif
    }

    string get_prefix ( const string & req ) {
        return dasPathPrefix(req);
    }

    string get_suffix ( const string & req ) {
        return dasPathSuffix(req);
    }

    bool isSamePath ( const string & a, const string & b ) {
        if ( a == b ) return true;
        const string full = normalizeFileName(a.c_str());
        if ( !full.empty() && full == normalizeFileName(b.c_str()) ) return true;
#if defined(_WIN32) && !defined(_GAMING_XBOX) && !defined(_DURANGO)
        std::error_code ec;
        return std::filesystem::equivalent(das_utf8_to_wide(a.c_str()), das_utf8_to_wide(b.c_str()), ec);
#else
        return false;
#endif
    }

    string fullPathIfExists ( const string & fileName ) {
#if defined(_WIN32) && !defined(_GAMING_XBOX) && !defined(_DURANGO)
        if ( GetFileAttributesW(das_utf8_to_wide(fileName.c_str()).c_str()) == INVALID_FILE_ATTRIBUTES ) return fileName;
#endif
        const string full = normalizeFileName(fileName.c_str());
        return full.empty() ? fileName : full;
    }

    static mutex g_dasRootMutex;
    static string g_dasRoot;

    // src/misc/ARCHITECTURE_DAS_ROOT.md#das-root-absolute
    static string absolute_das_root ( const string & dr ) {
        if ( dr.empty() ) return dr;
#if defined(_WIN32) && !defined(_GAMING_XBOX) && !defined(_DURANGO)
        string full = normalizeFileName(dr.c_str());
        return full.empty() ? dr : full;
#elif DAS_ROOT_STD_FILESYSTEM
        std::error_code ec;
        auto full = std::filesystem::absolute(std::filesystem::path(dr.c_str()), ec);
        if ( ec ) return dr;
        string out = full.lexically_normal().generic_string().c_str();
        if ( out.size() > 1 && out.back() == '/' ) out.pop_back();
        return out;
#else
        return dr;
#endif
    }

    static string normalized_das_root ( const string & dr ) {
        string root = absolute_das_root(dr);
        replace(root.begin(), root.end(), '\\', '/');     // callers concatenate with '/'
        return root;
    }

    static string executable_das_root ( void ) {
        string efp = getExecutableFileName();   // ?/bin/debug/binary.exe
        if ( efp.find_last_of("\\/") == string::npos ) return ".";
        auto ep = get_prefix(efp);              // remove file name
        string root = readDasRootSidecar(ep);   // src/misc/ARCHITECTURE_DAS_ROOT.md#root-sidecar
        if ( !root.empty() ) return root;
        auto layout = dasBinLayoutOf(ep);
        if ( !layout.underBin ) return ".";
        #ifdef DAS_INSTALL_BINDIR
        if ( layout.bin == DAS_INSTALL_BINDIR ) return DAS_INSTALL_DATADIR;
        #endif
        return layout.root;
    }

    // src/misc/ARCHITECTURE_DAS_ROOT.md#das-root-lock
    void setDasRoot ( const string & dr ) {
        string root = normalized_das_root(dr);
        lock_guard<mutex> guard(g_dasRootMutex);
        g_dasRoot = das::move(root);
    }

    // src/misc/ARCHITECTURE_DAS_ROOT.md#das-root-lock
    string getDasRoot ( void ) {
        lock_guard<mutex> guard(g_dasRootMutex);
        if ( g_dasRoot.empty() ) g_dasRoot = normalized_das_root(executable_das_root());
        return g_dasRoot;
    }
}
