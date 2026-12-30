#include "daScript/daScriptModule.h"
#include "daScript/misc/platform.h"

#include "daScript/misc/performance_time.h"
#include "daScript/misc/sysos.h"
#include "daScript/misc/das_root.h"

#ifdef DAS_ENABLE_DYN_INCLUDES
#include "daScript/ast/dyn_modules.h"
#include "daScript/simulate/fs_file_info.h"
#endif

#include "daScript/ast/ast.h"
#include "daScript/ast/ast_handle.h"              // addConstant
#include "daScript/ast/ast_interop.h"             // addExternInline

#include "daScript/simulate/aot.h"
#include "daScript/simulate/aot_builtin_jit.h"
#include "daScript/simulate/aot_builtin_dasbind.h"
#include "daScript/simulate/aot_builtin.h"
#include "daScript/simulate/aot_builtin_rtti.h"       // builtin_getFunctionByMnh
#include "daScript/simulate/debug_info.h"
#include "daScript/simulate/debug_print.h"
#include "daScript/simulate/hash.h"               // stringLength
#include "daScript/simulate/heap.h"
#include "daScript/simulate/simulate.h"
#include "daScript/simulate/simulate_visit_op.h"

#if !defined(_WIN32) && !defined(_WIN64) && !defined(__APPLE__) && defined(__GLIBC__)
#include <gnu/libc-version.h>
#endif

#include "daScript/misc/fpe.h"
#include "daScript/misc/sysos.h"
#include "misc/include_fmt.h"

#include "module_builtin_rtti.h"
#include "jit_runtime.h"

#include <stdlib.h>
#include <stdio.h>
#include <inttypes.h>
#include <cstdlib>
#if !DAS_NO_FILEIO
#include <filesystem>
#endif

// MSVC ships popen/pclose under _popen/_pclose; alias once for the whole TU.
#if defined(_WIN32) || defined(_WIN64)
    #define popen _popen
    #define pclose _pclose
#endif

namespace das {
    extern "C" {
        void * das_get_jit_simnode_interop ();
        void * das_get_jit_free_simnode_interop ();
        void * das_get_jit_init_extern_function ();
        void * das_get_jit_init_strict_extern_function ();
        void * das_get_jit_bind_late_extern ();
        void * das_get_jit_new ( TypeAnnotation * annotation );
        void * das_get_jit_delete ( TypeAnnotation * annotation );
        void * das_get_jit_clone ( TypeAnnotation * annotation );
        void * das_get_jit_each ( TypeAnnotation * annotation );
        void * das_get_jit_at ( TypeAnnotation * annotation, int32_t indexType );
    }

    // L<length><enum name><value>E is a template argument literal, not an internal name
    static bool isEnumLiteral ( const char * c ) {
        char * nameAt = nullptr;
        size_t len = strtoul(c, &nameAt, 10);
        if ( strnlen(nameAt, len) < len ) return false;
        const char * v = nameAt + len;
        if ( *v=='n' ) ++v;
        const char * digits = v;
        while ( *v>='0' && *v<='9' ) ++v;
        return v!=digits && *v=='E';
    }

    // Itanium marks an internal-linkage name with L<length>, an anonymous namespace with _GLOBAL__N
    bool is_linkable_symbol ( const char * name ) {
        if ( strstr(name, "_GLOBAL__N") ) return false;
        for ( const char * c = name; c[0] && c[1]; ++c ) {
            if ( c[0]=='L' && c[1]>='0' && c[1]<='9' && !isEnumLiteral(c+1) ) return false;
        }
        return true;
    }

    const char * das_get_jit_new_link_name ( TypeAnnotation * ann ) { return linkable_or_null(ann->jitGetNew().linkName); }
    const char * das_get_jit_delete_link_name ( TypeAnnotation * ann ) { return linkable_or_null(ann->jitGetDelete().linkName); }
    const char * das_get_jit_clone_link_name ( TypeAnnotation * ann ) { return linkable_or_null(ann->jitGetClone().linkName); }
    const char * das_get_jit_each_link_name ( TypeAnnotation * ann ) { return linkable_or_null(ann->jitGetEach().linkName); }
    const char * das_get_jit_at_link_name ( TypeAnnotation * ann, int32_t indexType ) { return linkable_or_null(ann->jitGetAt(Type(indexType)).linkName); }

    // forward declarations from module_builtin_fio.cpp
    void * register_dynamic_module(const char *, const char *, int, Context *, LineInfoArg *);
    void register_native_path(const char *, const char *, const char *, Context *, LineInfoArg *);
    bool builtin_fexist ( const char * path );
    DAS_API void retry_pending_dynamic_modules();
    DAS_API int report_pending_dynamic_modules();



    uint64_t das_get_global_variable_offset( const Context * ctx, int id ) {
        return ctx->getGlobalVariable(id).offset;
    }

    uint64_t das_get_global_variable_mnh( const Context * ctx, int id ) {
        return ctx->getGlobalVariable(id).mangledNameHash;
    }

    const char * das_get_global_variable_name( const Context * ctx, int id ) {
        return ctx->getGlobalVariable(id).name;
    }

    void * das_get_global_variable_debug_info( const Context * ctx, int id ) {
        return (void *) ctx->getGlobalVariable(id).debugInfo;
    }

    int das_get_global_variable_shared( const Context * ctx, int id ) {
        return ctx->getGlobalVariable(id).shared ? 1 : 0;
    }

    int das_get_context_total_functions( const Context * ctx ) {
        return ctx->getTotalFunctions();
    }

    // the capture argument's type of a lambda body, null for any other function
    void * das_get_lambda_capture_debug_info( const Context * ctx, int id ) {
        auto fn = ctx->getFunction(id);
        if ( !fn ) return nullptr;
        auto finfo = fn->debugInfo;
        if ( !finfo || !finfo->fields || finfo->count < 1 ) return nullptr;
        auto arg = finfo->fields[0];
        if ( !arg || arg->type != Type::tStructure || !arg->structType ) return nullptr;
        if ( !(arg->structType->flags & StructInfo::flag_lambda) ) return nullptr;
        return (void *) arg;
    }

    uint64_t das_get_context_globals_size( const Context * ctx ) {
        return ctx->getGlobalSize();
    }

    uint64_t das_get_context_shared_size( const Context * ctx ) {
        return ctx->getSharedSize();
    }

    void * das_instrument_line_info ( const LineInfo & info, Context * context, LineInfoArg * at ) {
        LineInfo * info_ptr = (LineInfo *) context->code->allocate(sizeof(LineInfo));
        if ( !info_ptr ) context->throw_error_at(at, "can't instrument line info, out of code heap");
        *info_ptr = info;
        return (void *) info_ptr;
    }

    void das_recreate_fileinfo_name ( FileInfo * info, const char * name, Context *, LineInfoArg *  ) {
        info->name = string{ name };
    }

    bool check_file_present ( const char * filename ) {
        if ( FILE * file = das_fopen_utf8(filename, "r"); file == NULL ) {
            return false;
        } else {
            fclose(file);
            return true;
        }
    }

    struct LinkerPaths {
        string linker;
        string runtimeLibrary;  // always needed
        string compilerLibrary; // non-empty when linkWholeLib — exe also needs compiler lib
    };

#if defined(_WIN32)
    //! "<config>/" for a build tree's bin/<config>/ exe, whose import libraries sit in lib/<config>/; "" anywhere else
    static string windows_config_folder () {
        const auto config = dasBinLayoutOf(get_prefix(getExecutableFileName())).config;
        return config.empty() ? config : config + "/";
    }
#endif

    // Resolve a linker / tool path. Lookup order:
    //   1. `custom` — explicit override (non-null, non-empty)
    //   2. `<das_root>/bin/<bundledName>` if present on disk
    //   3. `fallback` — bare name picked up via PATH
    // Callers pass the platform-specific bundled name (e.g. `wasm-ld.exe` on
    // Windows, `wasm-ld` on POSIX, `emcc.bat` on Windows, etc.).
    static string find_linker(const char * custom, const string & bundledName, const string & fallback) {
        if ( custom != nullptr && custom[0] != '\0' ) return custom;
        string bundled = getDasRoot() + "/bin/" + bundledName;
        if ( check_file_present(bundled.c_str()) ) return bundled;
        return fallback;
    }

    // Host-toolchain JIT triple — when non-empty, daslib uses this instead of
    // LLVMGetDefaultTargetTriple() to drive JIT codegen.
    //
    // The prebuilt LLVM.dll shipped via dasLLVM's FetchContent is built with
    // MSVC clang-cl, so LLVMGetDefaultTargetTriple() always returns
    // x86_64-pc-windows-msvc regardless of what host compiler built
    // daslang.exe. On mingw daslang.exe, MSVC-ABI .o files reference
    // _fltused (msvcrt marker symbol) and other MSVC-CRT-isms that mingw's
    // ld.lld + libc CRT cannot satisfy. Forcing a mingw triple makes LLVM
    // emit a mingw-flavored .o with no MSVC marker symbols, links cleanly
    // against libDaScriptDyn_runtime.dll.a, and the resulting DLL calls
    // into the mingw daslang.exe via the same C ABI without CRT-mismatch
    // hazards.
    //
    // The arch suffix has to match the host — clang32 (i686), clang64
    // (x86_64), clangarm64 (aarch64), clangarm32 (armv7) all share the
    // mingw vendor/os/env suffix but differ on the arch component.
    // Detection uses the standard GCC/Clang arch predefined macros so
    // this works for both compilers on every supported mingw arch.
    const char * host_jit_triple ( ) {
    #if defined(_WIN32) && !defined(_MSC_VER)
        #if defined(__aarch64__) || defined(_M_ARM64)
            return "aarch64-w64-windows-gnu";
        #elif defined(__arm__) || defined(_M_ARM)
            return "armv7-w64-windows-gnu";
        #elif defined(__x86_64__) || defined(_M_X64)
            return "x86_64-w64-windows-gnu";
        #elif defined(__i386__) || defined(_M_IX86)
            return "i686-w64-windows-gnu";
        #else
            // Unknown mingw arch — fall back to LLVM's default and let
            // the user explicitly override via the customLinker path.
            return "";
        #endif
    #else
        return "";
    #endif
    }

    static LinkerPaths get_real_lib_linker_paths(const char * dasLib, const char * customLinker, bool isShared, bool linkWholeLib) {
        LinkerPaths result;
        result.linker = customLinker != nullptr ? customLinker : "";
        result.runtimeLibrary = dasLib != nullptr ? dasLib : "";

        if (result.linker.empty() || result.runtimeLibrary.empty()) {
            #if defined(_WIN32) || defined(_WIN64)
                // Two distinct Windows toolchains share the _WIN32 macro:
                //   MSVC (incl. clang-cl) → MSVC-style import libs (libFoo.lib),
                //     linked via lld-link.exe with /DLL /OUT: link.exe syntax.
                //     lld-link (LLVM ≥14) autodetects the MSVC + WinSDK lib
                //     paths itself (llvm/WindowsDriver, shared with clang), so
                //     no compiler driver sits in front of the link.
                //   mingw (clang-mingw / gcc-mingw) → mingw import libs
                //     (libFoo.dll.a), linked via clang.exe with -shared / -o
                //     syntax (Unix-like — clang.exe driver is identical to
                //     posix clang). The split keeps daslang.exe built with one
                //     toolchain talking to a JIT'd DLL built with the same one.
                #if defined(_MSC_VER)
                    if (result.linker.empty()) {
                        result.linker = find_linker(nullptr, "lld-link.exe", "lld-link");
                    }
                    if (result.runtimeLibrary.empty()) {
                        const auto windowsConfig = windows_config_folder();
                        result.runtimeLibrary = getDasRoot() + "/lib/" + windowsConfig + "libDaScriptDyn_runtime.lib";
                        if (linkWholeLib) {
                            result.compilerLibrary = getDasRoot() + "/lib/" + windowsConfig + "libDaScriptDyn.lib";
                        }
                    }
                #else
                    // mingw — note bundled clang-cl.exe (from dasLLVM prebuilt
                    // LLVM) is MSVC-flavored and cannot read .dll.a, so don't
                    // probe for it; default to "clang" on PATH (clang64/bin
                    // when daslang.exe was built with clang-mingw64).
                    if (result.linker.empty()) {
                        result.linker = "clang";
                    }
                    if (result.runtimeLibrary.empty()) {
                        const auto windowsConfig = windows_config_folder();
                        result.runtimeLibrary = getDasRoot() + "/lib/" + windowsConfig + "libDaScriptDyn_runtime.dll.a";
                        if (linkWholeLib) {
                            result.compilerLibrary = getDasRoot() + "/lib/" + windowsConfig + "libDaScriptDyn.dll.a";
                        }
                    }
                #endif
            #else
                if (result.linker.empty()) {
                    result.linker = "c++";
                }
                if (result.runtimeLibrary.empty()) {
                #if defined(__APPLE__)
                    result.runtimeLibrary = getDasRoot() + "/lib/liblibDaScriptDyn_runtime.dylib";
                    if (linkWholeLib) {
                        result.compilerLibrary = getDasRoot() + "/lib/liblibDaScriptDyn.dylib";
                    }
                #else
                    result.runtimeLibrary = getDasRoot() + "/lib/liblibDaScriptDyn_runtime.so";
                    if (linkWholeLib) {
                        result.compilerLibrary = getDasRoot() + "/lib/liblibDaScriptDyn.so";
                    }
                #endif
                }
            #endif
        }
        return result;
    }

#if (defined(_WIN32) || defined(__linux__) || defined(__APPLE__)) && !defined(_GAMING_XBOX) && !defined(_DURANGO)
    // Run a fully-formed linker command via popen, drain it to EOF keeping the
    // last 16KB of combined stdout/stderr (the diagnostic sits at the end; a
    // reader that stops early kills the linker with SIGPIPE), then log success
    // or a failure diagnostic (with the captured tail) through the daslang Context.
    //   cmd          — complete shell command, already includes 2>&1.
    //   artifactPath — output file path (logged on success/failure).
    //   artifactKind — short label for messages ("Library", "Wasm", ...).
    static bool run_link_cmd(const char * cmd, const char * artifactPath,
                             const char * artifactKind, Context * context) {
#if defined(_WIN32)
        FILE * fp = _wpopen(das_utf8_to_wide(cmd).c_str(), L"r");
#else
        FILE * fp = popen(cmd, "r");
#endif
        if ( fp == NULL ) {
            LOG(LogLevel::error) << "Failed to run command '" << cmd << "'\n";
            return false;
        }
        static constexpr size_t MAX_OUTPUT_SIZE = 16 * 1024;
        char buffer[1024];
        string output;
        while ( fgets(buffer, sizeof(buffer), fp) != NULL ) {
            output += buffer;
            if ( output.size() > MAX_OUTPUT_SIZE ) {
                output.erase(0, output.size() - MAX_OUTPUT_SIZE);
            }
        }
        auto li = LineInfoArg();
        if ( int status = pclose(fp); status != 0 ) {
            string msg = string("Failed to link ") + artifactKind + " " + artifactPath + ", command '" + cmd + "'\n";
            toLog(LogLevel::error, msg.c_str(), context, &li);
            string err = string("Output:\n") + output;
            toLog(LogLevel::error, err.c_str(), context, &li);
            return false;
        }
        string msg = string(artifactKind) + " " + artifactPath + " linked - ok\n";
        toLog(LogLevel::info, msg.c_str(), context, &li);
        return true;
    }

#if !defined(_WIN32) && !defined(_WIN64)
    static string static_runtime_lib_dir ( const char * dasLib ) {
        return (dasLib && dasLib[0]) ? get_prefix(dasLib) + "/" : getDasRoot() + "/lib/";
    }

    static std::string static_runtime_link_cmd ( const string & linker, const char * objFilePath, const char * libraryName, const string & lib, bool linkWholeLib, const char * extra ) {
        const auto compilerLibrary = linkWholeLib ? "\"" + lib + "liblibDaScript.a\" " : string();
    #if defined(__APPLE__)
        return fmt::format(FMT_STRING("\"{}\" -o \"{}\" \"{}\" {} {}\"{}liblibDaScript_runtime.a\" \"{}liblibUriParser.a\" -lpthread -lm 2>&1"),
                           linker.c_str(), libraryName, objFilePath, extra, compilerLibrary.c_str(), lib.c_str(), lib.c_str());
    #else
        return fmt::format(FMT_STRING("\"{}\" -o \"{}\" \"{}\" {} -Wl,--start-group {}\"{}liblibDaScript_runtime.a\" \"{}liblibUriParser.a\" -Wl,--end-group -lpthread -ldl -lm 2>&1"),
                           linker.c_str(), libraryName, objFilePath, extra, compilerLibrary.c_str(), lib.c_str(), lib.c_str());
    #endif
    }
#endif

#if !defined(_WIN32) && !defined(_WIN64) && !defined(__APPLE__) && defined(__GLIBC__)
    // src/builtin/ARCHITECTURE.md#exe-relr
    static string link_extra ( const char * extraLinkerArgs ) {
        int major = 0, minor = 0;
        const bool relr = sscanf(gnu_get_libc_version(), "%d.%d", &major, &minor) == 2 && (major > 2 || (major == 2 && minor >= 36));
        const string extra = (extraLinkerArgs && extraLinkerArgs[0]) ? extraLinkerArgs : "";
        return relr ? extra + " -Wl,-z,pack-relative-relocs" : extra;
    }
#else
    static string link_extra ( const char * extraLinkerArgs ) {
        return (extraLinkerArgs && extraLinkerArgs[0]) ? extraLinkerArgs : "";
    }
#endif

    bool create_shared_library ( const char * objFilePath, const char * libraryName, [[maybe_unused]] const char * dasLib, const char * customLinker, const char * extraLinkerArgs, bool isShared, bool linkWholeLib, [[maybe_unused]] bool debugInfo, bool staticRuntime, Context *context ) {
        const string extraArgs = link_extra(extraLinkerArgs);
        if ( staticRuntime ) {
        #if defined(_WIN32) || defined(_WIN64)
            LOG(LogLevel::error) << "A static-runtime executable is not supported on Windows\n";
            return false;
        #else
            if ( isShared ) {
                LOG(LogLevel::error) << "A static runtime links only into an executable\n";
                return false;
            }
            if ( !check_file_present(objFilePath) ) {
                LOG(LogLevel::error) << "File '" << objFilePath << "' , containing compiled definitions, does not exist\n";
                return false;
            }
            const auto lib = static_runtime_lib_dir(dasLib);
            for ( const char * archive : { "liblibDaScript_runtime.a", "liblibUriParser.a", linkWholeLib ? "liblibDaScript.a" : nullptr } ) {
                if ( archive && !check_file_present((lib + archive).c_str()) ) {
                    LOG(LogLevel::error) << "File '" << lib << archive << "' , containing the static daslang runtime, does not exist\n";
                    return false;
                }
            }
            const string linker = (customLinker && customLinker[0]) ? customLinker : "c++";
            const char * extra = extraArgs.c_str();
            const auto cmd = static_runtime_link_cmd(linker, objFilePath, libraryName, lib, linkWholeLib, extra);
            return run_link_cmd(cmd.c_str(), libraryName, "Executable", context);
        #endif
        }
        // cmd is built via fmt::format (heap-allocated std::string) rather
        // than a fixed stack buffer — long paths (deep build roots, spaces,
        // long extraLinkerArgs) can easily exceed a few hundred bytes, and
        // a fixed buffer would silently corrupt the stack on overflow.
        const char * extra = extraArgs.c_str();
        const auto paths = get_real_lib_linker_paths(dasLib, customLinker, isShared, linkWholeLib);
        const auto & linker = paths.linker;
        const auto & runtimeLibrary = paths.runtimeLibrary;
        const auto & compilerLibrary = paths.compilerLibrary;

        #if defined(_WIN32) || defined(_WIN64) || defined(__APPLE__)
        if (!check_file_present(runtimeLibrary.c_str())) {
            LOG(LogLevel::error) << "File '" << runtimeLibrary << "' , containing daslang runtime library, does not exist\n";
            return false;
        }
        #endif
        if (!check_file_present(objFilePath)) {
            LOG(LogLevel::error) << "File '" << objFilePath << "' , containing compiled definitions, does not exist\n";
            return false;
        }

        std::string cmd;
        #if defined(_WIN32) || defined(_WIN64)
            #if defined(_MSC_VER)
                // MSVC lld-link: link.exe-flavored args — /DLL marks shared,
                // /OUT: names the output, msvcrt.lib pulls the import CRT
                // (the JIT object carries no /DEFAULTLIB directive, so the CRT
                // must be named explicitly). `extra` is raw linker flags here,
                // not compiler-driver flags. Outer doubled quotes wrap the
                // whole command for cmd.exe because the linker path itself
                // contains spaces on Program Files installs.
                const auto linkerParam = isShared ? "/DLL" : "";
                // /DEBUG makes lld-link emit a PDB next to /OUT. Without CodeView in the
                // object it carries publics only; once the emitter attaches DI it upgrades
                // to full line info for the same flag.
                const auto debugParam = debugInfo ? "/DEBUG" : "";
                // Keep a compact linker map beside every JIT PE. A normal minidump deliberately
                // omits the process heap (and therefore model weights), while the map plus the
                // retained COFF object resolves generated module+RVA frames after a crash.
                std::string mapPath = libraryName;
                const auto slash = mapPath.find_last_of("/\\");
                const auto dot = mapPath.find_last_of('.');
                if ( dot == std::string::npos || (slash != std::string::npos && dot < slash) ) {
                    mapPath += ".map";
                } else {
                    mapPath.replace(dot, std::string::npos, ".map");
                }
                cmd = compilerLibrary.empty()
                    ? fmt::format(FMT_STRING("\"\"{}\" \"{}\" \"{}\" msvcrt.lib {} {} {} /OUT:\"{}\" /MAP:\"{}\" 2>&1\""), linker.c_str(), objFilePath, runtimeLibrary.c_str(), extra, linkerParam, debugParam, libraryName, mapPath.c_str())
                    : fmt::format(FMT_STRING("\"\"{}\" \"{}\" \"{}\" \"{}\" msvcrt.lib {} {} {} /OUT:\"{}\" /MAP:\"{}\" 2>&1\""), linker.c_str(), objFilePath, runtimeLibrary.c_str(), compilerLibrary.c_str(), extra, linkerParam, debugParam, libraryName, mapPath.c_str());
            #else
                // mingw clang/gcc: Unix-flavored driver, -shared/-o syntax.
                // No rpath on Windows (DLLs resolve via PATH / LoadLibrary
                // search order), so the linux branch's rpath escape is
                // dropped. The linux branch's -Wl,--no-as-needed is also
                // dropped: on ELF, --no-as-needed forces a DT_NEEDED entry
                // for libraries that the linker would otherwise mark as
                // not-required (lazy bind). PE/COFF has no such concept —
                // listed libraries are always recorded in the import table,
                // so the flag has no effect. Worse, lld on newer mingw
                // sysroots rejects --no-as-needed as an unknown argument
                // (older clangs / GNU ld silently ignore it, which is why
                // this only surfaces on fresh CI installs).
                // Outer doubled quotes `\"...2>&1\"` wrap the whole command
                // — popen → cmd.exe strips one quote pair, leaving the
                // inner per-arg quotes intact. Without this wrap cmd.exe
                // misparses the very first quoted token as the command name.
                const auto linkerParam = isShared ? "-shared" : "";
                cmd = compilerLibrary.empty()
                    ? fmt::format(FMT_STRING("\"\"{}\" {} -o \"{}\" \"{}\" \"{}\" {} 2>&1\""),
                                            linker.c_str(), linkerParam, libraryName, objFilePath, runtimeLibrary.c_str(), extra)
                    : fmt::format(FMT_STRING("\"\"{}\" {} -o \"{}\" \"{}\" \"{}\" \"{}\" {} 2>&1\""),
                                            linker.c_str(), linkerParam, libraryName, objFilePath, runtimeLibrary.c_str(), compilerLibrary.c_str(), extra);
            #endif
        #elif defined(__APPLE__)
            const auto linkerParam = isShared ? "-shared " : "";
            // installed layout is bin/ + lib/, hence the two @executable_path rpaths; the
            // build-tree path is last so the dev workflow works without copying dylibs.
            // The embedded `\" \"` splits the format-string's quotes into separate -Wl,-rpath args.
            const auto rpath = "-Wl,-rpath,@executable_path\" \"-Wl,-rpath,@executable_path/../lib\" \"-Wl,-rpath," + get_prefix(runtimeLibrary);
            cmd = compilerLibrary.empty()
                ? fmt::format(FMT_STRING("\"{}\" {} \"{}\" -o \"{}\" \"{}\" \"{}\" {} 2>&1"), linker.c_str(), linkerParam, rpath.c_str(), libraryName, runtimeLibrary.c_str(), objFilePath, extra)
                : fmt::format(FMT_STRING("\"{}\" {} \"{}\" -o \"{}\" \"{}\" \"{}\" \"{}\" {} 2>&1"), linker.c_str(), linkerParam, rpath.c_str(), libraryName, runtimeLibrary.c_str(), compilerLibrary.c_str(), objFilePath, extra);
        #else
            const auto linkerParam = isShared ? "-shared" : "";
            // installed layout is bin/ + lib/, hence the two $ORIGIN rpaths; the build-tree
            // path is last so the dev workflow works without copying. \$ keeps popen's shell
            // from expanding $ORIGIN; the embedded `\" \"` yields separate -Wl,-rpath args.
            const auto rpath = "-Wl,-rpath,\\$ORIGIN\" \"-Wl,-rpath,\\$ORIGIN/../lib\" \"-Wl,-rpath," + get_prefix(runtimeLibrary);
            cmd = compilerLibrary.empty()
                ? fmt::format(FMT_STRING("\"{}\" {} \"{}\" -o \"{}\" \"{}\" \"{}\" {} 2>&1"),
                                        linker.c_str(), linkerParam, rpath.c_str(), libraryName, objFilePath, runtimeLibrary.c_str(), extra)
                : fmt::format(FMT_STRING("\"{}\" {} \"{}\" -Wl,--no-as-needed -o \"{}\" \"{}\" \"{}\" \"{}\" {} 2>&1"),
                                        linker.c_str(), linkerParam, rpath.c_str(), libraryName, objFilePath, runtimeLibrary.c_str(), compilerLibrary.c_str(), extra);
        #endif
        return run_link_cmd(cmd.c_str(), libraryName, "Library", context);
    }

    bool create_static_library ( const char * objFilePath, const char * libraryName, const char * customTool, Context * context ) {
        if ( !check_file_present(objFilePath) ) {
            LOG(LogLevel::error) << "File '" << objFilePath << "' , containing compiled definitions, does not exist\n";
            return false;
        }
        das_remove_utf8(libraryName);
        std::string cmd;
        #if defined(_WIN32) || defined(_WIN64)
            #if defined(_MSC_VER)
                const auto tool = find_linker(customTool, "llvm-lib.exe", "lib");
                cmd = fmt::format(FMT_STRING("\"\"{}\" /nologo /OUT:\"{}\" \"{}\" 2>&1\""), tool.c_str(), libraryName, objFilePath);
            #else
                const auto tool = find_linker(customTool, "llvm-ar.exe", "ar");
                cmd = fmt::format(FMT_STRING("\"\"{}\" rcs \"{}\" \"{}\" 2>&1\""), tool.c_str(), libraryName, objFilePath);
            #endif
        #else
            const auto tool = find_linker(customTool, "llvm-ar", "ar");
            cmd = fmt::format(FMT_STRING("\"{}\" rcs \"{}\" \"{}\" 2>&1"), tool.c_str(), libraryName, objFilePath);
        #endif
        return run_link_cmd(cmd.c_str(), libraryName, "Archive", context);
    }
#else
    bool create_shared_library ( const char * objFilePath, const char * libraryName, [[maybe_unused]] const char * dasLib, const char * customLinker, const char * extraLinkerArgs, bool isShared, bool linkWholeLib, bool debugInfo, bool staticRuntime, Context *context ) { return true; }
    bool create_static_library ( const char * objFilePath, const char * libraryName, const char * customTool, Context * context ) { return true; }
#endif

#if (defined(_WIN32) || defined(__linux__) || defined(__APPLE__)) && !defined(_GAMING_XBOX) && !defined(_DURANGO)
    // Cross-compile-link a wasm32 object into a standalone .wasm via emcc.
    //   runtimeLibPath — path to libDaScript_runtime.a (wasm32). Optional:
    //     present  → link runtime symbols (das_*, malloc, memcpy, …) in.
    //     missing  → link without; only safe for pure programs that touch
    //                no daslang runtime.
    //   customEmcc — explicit emcc override (nullptr/empty = resolve via
    //                bin/ then PATH).
    // emcc drives wasm-ld plus libc / wasi / wasm-exceptions glue, so output
    // is self-contained -sSTANDALONE_WASM (only wasi imports).
    bool link_wasm ( const char * objFilePath, const char * wasmPath,
                     const char * runtimeLibPath, const char * customEmcc,
                     bool memory64, Context * context ) {
        #if defined(_WIN32) || defined(_WIN64)
            const auto linker = find_linker(customEmcc, "emcc.bat", "emcc");
        #else
            const auto linker = find_linker(customEmcc, "emcc", "emcc");
        #endif
        if ( !check_file_present(objFilePath) ) {
            LOG(LogLevel::error) << "File '" << objFilePath << "' , containing wasm object, does not exist\n";
            return false;
        }
        const bool withRuntime = runtimeLibPath != nullptr && runtimeLibPath[0] != '\0'
                                 && check_file_present(runtimeLibPath);
        if ( runtimeLibPath != nullptr && runtimeLibPath[0] != '\0' && !withRuntime ) {
            LOG(LogLevel::warning) << "libDaScript_runtime archive '" << runtimeLibPath
                                   << "' not found - linking without; runtime refs will fail\n";
        }
        // -sSTANDALONE_WASM: emit self-contained .wasm with wasi imports only.
        // -fwasm-exceptions + -sWASM_LEGACY_EXCEPTIONS=0: match the runtime
        // archive's modern wasm EH, avoid emcc's JS invoke_* trampolines.
        // -sINITIAL_MEMORY=128MB: reserve up front so typical programs never pay
        // growth churn. Cost is virtual address space only — lazy paging keeps RSS
        // proportional to actual use.
        // -sABORTING_MALLOC=0: state the contract we rely on rather than inherit it.
        // Every das allocation path null-checks (LinearChunkAllocator::allocate ->
        // StringHeapAllocator::impl_allocateString -> context->throw_out_of_memory),
        // which only works while a failed malloc RETURNS. ALLOW_MEMORY_GROWTH happens
        // to imply this today; spelling it out keeps the guarantee if growth is ever
        // turned back off for a host that needs a fixed memory.
        // -sALLOW_MEMORY_GROWTH=1: 128MB is NOT enough for every program (the f2s
        // playground benchmark retains ~130MB of string heap and died at the cap).
        // Previously omitted because growth added an unsatisfiable
        // emscripten_notify_memory_growth import under a bare wasi host (#2805);
        // that is fixed upstream — verified on the pinned emsdk 5.0.7 that a
        // STANDALONE_WASM build with growth imports NOTHING from env, so wasmtime is
        // unaffected. Measured on that emsdk: usable heap 120MB -> 2040MB.
        const std::string runtimeArg = withRuntime ? fmt::format("\"{}\" ", runtimeLibPath) : "";
        // -sMEMORY64=2: wasm64 (8-byte pointer) object + runtime archive, memory lowered
        // to 32-bit at link so engines without memory64 (WebKit) run the module too.
        const char * mem64Arg = memory64 ? " -sMEMORY64=2" : "";
        // Windows: wrap the whole command in an extra outer quote pair
        // (`""emcc.bat" ... 2>&1"`). popen → cmd.exe strips the outermost pair,
        // leaving the inner quoted argv intact; without this wrap cmd.exe mangles
        // the quoted linker/paths and fails with "filename/directory syntax
        // incorrect". Same trick create_shared_library uses (see above).
        #if defined(_WIN32) || defined(_WIN64)
        const std::string cmd = fmt::format(
            FMT_STRING("\"\"{}\" \"{}\" {}-o \"{}\" -sSTANDALONE_WASM -fwasm-exceptions -sWASM_LEGACY_EXCEPTIONS=0 -sINITIAL_MEMORY=128MB -sABORTING_MALLOC=0 -sALLOW_MEMORY_GROWTH=1{} 2>&1\""),
            linker.c_str(), objFilePath, runtimeArg, wasmPath, mem64Arg);
        #else
        const std::string cmd = fmt::format(
            FMT_STRING("\"{}\" \"{}\" {}-o \"{}\" -sSTANDALONE_WASM -fwasm-exceptions -sWASM_LEGACY_EXCEPTIONS=0 -sINITIAL_MEMORY=128MB -sABORTING_MALLOC=0 -sALLOW_MEMORY_GROWTH=1{} 2>&1"),
            linker.c_str(), objFilePath, runtimeArg, wasmPath, mem64Arg);
        #endif
        return run_link_cmd(cmd.c_str(), wasmPath, "Wasm", context);
    }
#else
    bool link_wasm ( const char *, const char *, const char *, const char *, bool, Context * ) { return true; }
#endif

    void jit_get_jit_state(const TBlock<void,const void*, const void*, const void*> &block, Context * context, LineInfoArg * at) {
        JitState none;
        auto held = static_cast<const JitState *>(context->code->jitState.get());
        const auto & state = held ? *held : none;
        vec4f args[3];
        args[0] = cast<void *>::from(state.shared_lib);
        args[1] = cast<void *>::from(state.llvm_ee);
        args[2] = cast<void *>::from(state.llvm_context);
        context->invoke(block, args, nullptr, at);
    }

    // an in-memory engine's teardown, here and not in the emitter: a host may drop shared modules
    // after loading, and a context outliving the emitter still has to free its engine
    void jit_free_engine ( void * llvm_ee, void * llvm_context ) {
        auto lib = dasbind_get_library("llvm");
        if ( !lib ) return;
        typedef void ( * LlvmDisposeFn ) ( void * );
        auto runStaticDestructors = (LlvmDisposeFn) getFunctionAddress(lib, "LLVMRunStaticDestructors");
        auto disposeEngine = (LlvmDisposeFn) getFunctionAddress(lib, "LLVMDisposeExecutionEngine");
        auto disposeContext = (LlvmDisposeFn) getFunctionAddress(lib, "LLVMContextDispose");
        if ( llvm_ee && runStaticDestructors && disposeEngine ) {
            runStaticDestructors(llvm_ee);
            disposeEngine(llvm_ee);
        }
        if ( llvm_context && disposeContext ) disposeContext(llvm_context);
    }

    static void jit_release_state ( JitState * state ) {
        for ( auto table : state->unwinds ) das_remove_jit_unwind(table);
        for ( auto & image : state->images ) das_free_jit_code(image.code, image.size);
        if ( state->shared_lib ) {
            closeLibrary(state->shared_lib);
        } else if ( state->llvm_ee || state->llvm_context ) {
            jit_free_engine(state->llvm_ee, state->llvm_context);
        }
        delete state;
    }

    static shared_ptr<void> jit_make_state ( void * shared_lib, void * llvm_ee, void * llvm_context ) {
        return shared_ptr<void>(new JitState{shared_lib, llvm_ee, llvm_context, {}, {}}, [](void * p) {
            jit_release_state(static_cast<JitState *>(p));
        });
    }

    void jit_set_jit_state(Context & context, void *shared_lib, void *llvm_ee, void *llvm_context) {
        auto & held = context.code->jitState;
        held.reset();
        if ( !shared_lib && !llvm_ee && !llvm_context ) return;
        held = jit_make_state(shared_lib, llvm_ee, llvm_context);
    }

    JitState & jit_state_of ( Context & context ) {
        auto & held = context.code->jitState;
        if ( !held ) held = jit_make_state(nullptr, nullptr, nullptr);
        return *static_cast<JitState *>(held.get());
    }

    void jit_release_jit_state ( Context * context ) {
        if ( context->code.use_count() == 1 ) context->code->jitState.reset();
    }

    class Module_Jit : public Module {
    public:
        Module_Jit() : Module("jit") {
            DAS_PROFILE_SECTION("Module_Jit");
            ModuleLibrary lib(this);
            lib.addBuiltInModule();
            addConstant<bool>(*this, "DAS_FAST_INTEGER_MOD", DAS_FAST_INTEGER_MOD != 0);
#if defined(_TARGET_SIMD_SCALAR)
            addConstant<bool>(*this, "DAS_VECMATH_SCALAR", true);
#else
            addConstant<bool>(*this, "DAS_VECMATH_SCALAR", false);
#endif
#if defined(_SINCOS_DP1)
            addConstant<bool>(*this, "DAS_VECMATH_SINCOS_SPLIT", true);
#else
            addConstant<bool>(*this, "DAS_VECMATH_SINCOS_SPLIT", false);
#endif
            addBuiltinDependency(lib, Module::require("rtti_core"));
            addBuiltinDependency(lib, Module::require("ast_core"));
            addExternInline<DAS_BIND_FUN(das_math_is_fused)>(*this, lib, "math_is_fused",
                SideEffects::accessExternal, "das_math_is_fused");
            addExternInline<DAS_BIND_FUN(das_invoke_code)>(*this, lib, "invoke_code",
                SideEffects::worstDefault, "das_invoke_code")
                    ->args({"code","arguments","cmres","context"})->unsafeOperation = true;
            addExternInline<DAS_BIND_FUN(das_alloc_jit_code)>(*this, lib, "alloc_jit_code",
                SideEffects::worstDefault, "das_alloc_jit_code")
                    ->args({"size","context"});
            addExternInline<DAS_BIND_FUN(das_protect_jit_code)>(*this, lib, "protect_jit_code",
                SideEffects::worstDefault, "das_protect_jit_code")
                    ->args({"code","size"})->unsafeOperation = true;
            addExternInline<DAS_BIND_FUN(das_add_jit_unwind)>(*this, lib, "add_jit_unwind",
                SideEffects::worstDefault, "das_add_jit_unwind")
                    ->args({"code","table","count","context"})->unsafeOperation = true;
            addExternInline<DAS_BIND_FUN(das_instrument_jit)>(*this, lib, "instrument_jit",
                SideEffects::worstDefault, "das_instrument_jit")
                    ->args({"code","function","at", "context"})->unsafeOperation = true;
            addExternInline<DAS_BIND_FUN(das_remove_jit)>(*this, lib, "remove_jit",
                SideEffects::worstDefault, "das_remove_jit")
                    ->takesWideInvokeSignature()->args({"function"})->unsafeOperation = true;
            addExternInline<DAS_BIND_FUN(das_drop_jit_fastpath)>(*this, lib, "drop_jit_fastpath",
                SideEffects::worstDefault, "das_drop_jit_fastpath")
                    ->args({"function"})->unsafeOperation = true;
            addExternInline<DAS_BIND_FUN(das_has_jit_fastpath)>(*this, lib, "has_jit_fastpath",
                SideEffects::none, "das_has_jit_fastpath")
                    ->args({"function"});
            addExternInline<DAS_BIND_FUN(das_instrument_line_info)>(*this, lib, "instrument_line_info",
                SideEffects::worstDefault, "das_instrument_line_info")
                    ->args({"info","context","at"});
            addExternInline<DAS_BIND_FUN(das_get_jit_exception)>(*this, lib, "get_jit_exception",
                SideEffects::none, "das_get_jit_exception");
            addExternInline<DAS_BIND_FUN(das_get_jit_call_or_fastcall)>(*this, lib, "get_jit_call_or_fastcall",
                SideEffects::none, "das_get_jit_call_or_fastcall");
            addExternInline<DAS_BIND_FUN(das_get_jit_call_with_cmres)>(*this, lib, "get_jit_call_with_cmres",
                SideEffects::none, "das_get_jit_call_with_cmres");
            addExternInline<DAS_BIND_FUN(das_get_jit_call_wide)>(*this, lib, "get_jit_call_wide",
                SideEffects::none, "das_get_jit_call_wide");
            addExternInline<DAS_BIND_FUN(das_get_jit_invoke_block)>(*this, lib, "get_jit_invoke_block",
                SideEffects::none, "das_get_jit_invoke_block");
            addExternInline<DAS_BIND_FUN(das_get_jit_call_or_fastcall_at)>(*this, lib, "get_jit_call_or_fastcall_at",
                SideEffects::none, "das_get_jit_call_or_fastcall_at");
            addExternInline<DAS_BIND_FUN(das_get_jit_call_with_cmres_at)>(*this, lib, "get_jit_call_with_cmres_at",
                SideEffects::none, "das_get_jit_call_with_cmres_at");
            addExternInline<DAS_BIND_FUN(das_get_jit_call_wide_at)>(*this, lib, "get_jit_call_wide_at",
                SideEffects::none, "das_get_jit_call_wide_at");
            addExternInline<DAS_BIND_FUN(das_get_jit_invoke_block_at)>(*this, lib, "get_jit_invoke_block_at",
                SideEffects::none, "das_get_jit_invoke_block_at");
            addExternInline<DAS_BIND_FUN(das_get_jit_single_step)>(*this, lib, "get_jit_single_step",
                SideEffects::none, "das_get_jit_single_step");
            addExternInline<DAS_BIND_FUN(das_get_jit_keep_alive)>(*this, lib, "get_jit_keep_alive",
                SideEffects::none, "das_get_jit_keep_alive");
            addExternInline<DAS_BIND_FUN(das_get_jit_invoke_block_with_cmres)>(*this, lib, "get_jit_invoke_block_with_cmres",
                SideEffects::none, "das_get_jit_invoke_block_with_cmres");
            addExternInline<DAS_BIND_FUN(das_get_jit_string_builder)>(*this, lib, "get_jit_string_builder",
                SideEffects::none, "das_get_jit_string_builder");
            addExternInline<DAS_BIND_FUN(das_get_jit_string_builder_temp)>(*this, lib, "get_jit_string_builder_temp",
                SideEffects::none, "das_get_jit_string_builder_temp");
            addExternInline<DAS_BIND_FUN(das_get_jit_simnode_interop)>(*this, lib, "get_jit_simnode_interop",
                SideEffects::none, "das_get_jit_simnode_interop");
            addExternInline<DAS_BIND_FUN(das_get_jit_free_simnode_interop)>(*this, lib, "get_jit_free_simnode_interop",
                SideEffects::none, "das_get_jit_free_simnode_interop");
            addExternInline<DAS_BIND_FUN(das_get_jit_init_extern_function)>(*this, lib, "get_jit_init_extern_function",
                SideEffects::none, "get_jit_init_extern_function");
            addExternInline<DAS_BIND_FUN(das_get_jit_init_strict_extern_function)>(*this, lib,
                "get_jit_init_strict_extern_function", SideEffects::none, "das_get_jit_init_strict_extern_function");
            addExternInline<DAS_BIND_FUN(das_get_jit_bind_late_extern)>(*this, lib, "get_jit_bind_late_extern",
                SideEffects::none, "das_get_jit_bind_late_extern");
            addExternInline<DAS_BIND_FUN(das_get_jit_get_global_mnh)>(*this, lib, "get_jit_get_global_mnh",
                SideEffects::none, "das_get_jit_get_global_mnh");
            addExternInline<DAS_BIND_FUN(das_get_jit_get_shared_mnh)>(*this, lib, "get_jit_get_shared_mnh",
                SideEffects::none, "das_get_jit_get_shared_mnh");
            addExternInline<DAS_BIND_FUN(das_get_jit_get_handled_field_offset)>(*this, lib, "get_jit_get_handled_field_offset",
                SideEffects::none, "das_get_jit_get_handled_field_offset");
            addExternInline<DAS_BIND_FUN(das_get_jit_get_context_offset)>(*this, lib, "get_jit_get_context_offset",
                SideEffects::none, "das_get_jit_get_context_offset");
            addExternInline<DAS_BIND_FUN(das_get_jit_check_handled_type_size)>(*this, lib, "get_jit_check_handled_type_size",
                SideEffects::none, "das_get_jit_check_handled_type_size");
            addExternInline<DAS_BIND_FUN(das_get_jit_check_handled_field_offset)>(*this, lib, "get_jit_check_handled_field_offset",
                SideEffects::none, "das_get_jit_check_handled_field_offset");
            addExternInline<DAS_BIND_FUN(das_get_jit_handled_abi_check_report)>(*this, lib, "get_jit_handled_abi_check_report",
                SideEffects::none, "das_get_jit_handled_abi_check_report");
            addExternInline<DAS_BIND_FUN(das_get_jit_alloc_heap)>(*this, lib, "get_jit_alloc_heap",
                SideEffects::none, "das_get_jit_alloc_heap");
            addExternInline<DAS_BIND_FUN(das_get_jit_alloc_persistent)>(*this, lib, "get_jit_alloc_persistent",
                SideEffects::none, "das_get_jit_alloc_persistent");
            addExternInline<DAS_BIND_FUN(das_get_jit_free_heap)>(*this, lib, "get_jit_free_heap",
                SideEffects::none, "das_get_jit_free_heap");
            addExternInline<DAS_BIND_FUN(das_get_jit_free_persistent)>(*this, lib, "get_jit_free_persistent",
                SideEffects::none, "das_get_jit_free_persistent");
            addExternInline<DAS_BIND_FUN(das_get_jit_array_resize)>(*this, lib, "get_jit_array_resize",
                SideEffects::none, "das_get_jit_array_resize");
            addExternInline<DAS_BIND_FUN(das_get_jit_array_lock)>(*this, lib, "get_jit_array_lock",
                SideEffects::none, "das_get_jit_array_lock");
            addExternInline<DAS_BIND_FUN(das_get_jit_array_unlock)>(*this, lib, "get_jit_array_unlock",
                SideEffects::none, "das_get_jit_array_unlock");
            addExternInline<DAS_BIND_FUN(das_get_jit_table_at)>(*this, lib, "get_jit_table_at",
                SideEffects::none, "das_get_jit_table_at");
            addExternInline<DAS_BIND_FUN(das_get_jit_table_erase)>(*this, lib, "get_jit_table_erase",
                SideEffects::none, "das_get_jit_table_erase");
            addExternInline<DAS_BIND_FUN(das_get_jit_table_find)>(*this, lib, "get_jit_table_find",
                SideEffects::none, "das_get_jit_table_find");
            addExternInline<DAS_BIND_FUN(das_get_jit_string_table_at_with_hash)>(*this, lib, "get_jit_string_table_at_with_hash",
                SideEffects::none, "das_get_jit_string_table_at_with_hash");
            addExternInline<DAS_BIND_FUN(das_get_jit_string_table_at_after_packed_miss)>(*this, lib, "get_jit_string_table_at_after_packed_miss",
                SideEffects::none, "das_get_jit_string_table_at_after_packed_miss");
            addExternInline<DAS_BIND_FUN(das_get_jit_table_at_link_name)>(*this, lib, "get_jit_table_at_link_name",
                SideEffects::none, "das_get_jit_table_at_link_name");
            addExternInline<DAS_BIND_FUN(das_get_jit_table_erase_link_name)>(*this, lib, "get_jit_table_erase_link_name",
                SideEffects::none, "das_get_jit_table_erase_link_name");
            addExternInline<DAS_BIND_FUN(das_get_jit_table_find_link_name)>(*this, lib, "get_jit_table_find_link_name",
                SideEffects::none, "das_get_jit_table_find_link_name");
            addExternInline<DAS_BIND_FUN(das_get_jit_string_table_at_with_hash_link_name)>(*this, lib, "get_jit_string_table_at_with_hash_link_name",
                SideEffects::none, "das_get_jit_string_table_at_with_hash_link_name");
            addExternInline<DAS_BIND_FUN(das_get_jit_string_table_at_after_packed_miss_link_name)>(*this, lib, "get_jit_string_table_at_after_packed_miss_link_name",
                SideEffects::none, "das_get_jit_string_table_at_after_packed_miss_link_name");
            addExternInline<DAS_BIND_FUN(das_get_global_variable_offset)>(*this, lib, "get_global_variable_offset",
                SideEffects::none, "das_get_global_variable_offset");
            addExternInline<DAS_BIND_FUN(das_get_global_variable_mnh)>(*this, lib, "get_global_variable_mnh",
                SideEffects::none, "das_get_global_variable_mnh");
            addExternInline<DAS_BIND_FUN(das_get_global_variable_name)>(*this, lib, "get_global_variable_name",
                SideEffects::none, "das_get_global_variable_name");
            addExternInline<DAS_BIND_FUN(das_get_global_variable_debug_info)>(*this, lib, "get_global_variable_debug_info",
                SideEffects::none, "das_get_global_variable_debug_info");
            addExternInline<DAS_BIND_FUN(das_get_global_variable_shared)>(*this, lib, "get_global_variable_shared",
                SideEffects::none, "das_get_global_variable_shared");
            addExternInline<DAS_BIND_FUN(das_get_context_total_functions)>(*this, lib, "get_context_total_functions",
                SideEffects::none, "das_get_context_total_functions");
            addExternInline<DAS_BIND_FUN(das_get_lambda_capture_debug_info)>(*this, lib, "get_lambda_capture_debug_info",
                SideEffects::none, "das_get_lambda_capture_debug_info");
            addExternInline<DAS_BIND_FUN(das_get_context_globals_size)>(*this, lib, "get_context_globals_size",
                SideEffects::none, "das_get_context_globals_size");
            addExternInline<DAS_BIND_FUN(das_get_context_shared_size)>(*this, lib, "get_context_shared_size",
                SideEffects::none, "das_get_context_shared_size");
            addExternInline<DAS_BIND_FUN(das_get_jit_str_cat)>(*this, lib, "get_jit_str_cat",
                SideEffects::none, "das_get_jit_str_cat");
            addExternInline<DAS_BIND_FUN(das_get_jit_str_cmp)>(*this, lib, "get_jit_str_cmp",
                SideEffects::none, "das_get_jit_str_cmp");
            addExternInline<DAS_BIND_FUN(das_get_jit_half_op)>(*this, lib, "get_jit_half_op",
                SideEffects::none, "das_get_jit_half_op");
            addExternInline<DAS_BIND_FUN(das_get_jit_half_to_float)>(*this, lib, "get_jit_half_to_float",
                SideEffects::none, "das_get_jit_half_to_float");
            addExternInline<DAS_BIND_FUN(das_get_jit_float_to_half)>(*this, lib, "get_jit_float_to_half",
                SideEffects::none, "das_get_jit_float_to_half");
            addExternInline<DAS_BIND_FUN(das_get_jit_make_block)>(*this, lib, "get_jit_make_block",
                SideEffects::none, "das_get_jit_make_block");
            addExternInline<DAS_BIND_FUN(das_get_jit_das_to_env)>(*this, lib, "get_jit_das_to_env",
                SideEffects::none, "das_get_jit_das_to_env");
            addExternInline<DAS_BIND_FUN(das_get_jit_try_recover)>(*this, lib, "get_jit_try_recover",
                SideEffects::none, "das_get_jit_try_recover");
            addExternInline<DAS_BIND_FUN(jit_seh_memory_manager)>(*this, lib, "jit_seh_memory_manager",
                SideEffects::modifyExternal, "jit_seh_memory_manager");
            addExternInline<DAS_BIND_FUN(das_get_jit_ad_by_sid)>(*this, lib, "get_jit_ad_by_sid",
                SideEffects::none, "das_get_jit_ad_by_sid");
            addExternInline<DAS_BIND_FUN(das_get_jit_debug)>(*this, lib, "get_jit_debug",
                SideEffects::none, "das_get_jit_debug");
            addExternInline<DAS_BIND_FUN(das_get_jit_iterator_iterate)>(*this, lib, "get_jit_iterator_iterate",
                SideEffects::none, "das_get_jit_iterator_iterate");
            addExternInline<DAS_BIND_FUN(das_get_jit_iterator_delete)>(*this, lib, "get_jit_iterator_delete",
                SideEffects::none, "das_get_jit_iterator_delete");
            addExternInline<DAS_BIND_FUN(das_get_jit_iterator_first)>(*this, lib, "get_jit_iterator_first",
                SideEffects::none, "das_get_jit_iterator_first");
            addExternInline<DAS_BIND_FUN(das_get_jit_iterator_next)>(*this, lib, "get_jit_iterator_next",
                SideEffects::none, "das_get_jit_iterator_next");
            addExternInline<DAS_BIND_FUN(das_get_jit_iterator_close)>(*this, lib, "get_jit_iterator_close",
                SideEffects::none, "das_get_jit_iterator_close");
            addExternInline<DAS_BIND_FUN(das_get_jit_new)>(*this, lib,  "get_jit_new",
                SideEffects::none, "das_get_jit_new")->args({"ann"});
            addExternInline<DAS_BIND_FUN(das_get_jit_delete)>(*this, lib,  "get_jit_delete",
                SideEffects::none, "das_get_jit_delete")->args({"ann"});
            addExternInline<DAS_BIND_FUN(das_get_jit_clone)>(*this, lib, "get_jit_clone",
                SideEffects::none, "das_get_jit_clone")->args({"ann"});
            addExternInline<DAS_BIND_FUN(das_get_jit_each)>(*this, lib, "get_jit_each",
                SideEffects::none, "das_get_jit_each")->args({"ann"});
            addExternInline<DAS_BIND_FUN(das_get_jit_at)>(*this, lib, "get_jit_at",
                SideEffects::none, "das_get_jit_at")->args({"ann","indexType"});
            addExternInline<DAS_BIND_FUN(das_get_jit_new_link_name)>(*this, lib, "get_jit_new_link_name",
                SideEffects::none, "das_get_jit_new_link_name")->args({"ann"});
            addExternInline<DAS_BIND_FUN(das_get_jit_delete_link_name)>(*this, lib, "get_jit_delete_link_name",
                SideEffects::none, "das_get_jit_delete_link_name")->args({"ann"});
            addExternInline<DAS_BIND_FUN(das_get_jit_clone_link_name)>(*this, lib, "get_jit_clone_link_name",
                SideEffects::none, "das_get_jit_clone_link_name")->args({"ann"});
            addExternInline<DAS_BIND_FUN(das_get_jit_each_link_name)>(*this, lib, "get_jit_each_link_name",
                SideEffects::none, "das_get_jit_each_link_name")->args({"ann"});
            addExternInline<DAS_BIND_FUN(das_get_jit_at_link_name)>(*this, lib, "get_jit_at_link_name",
                SideEffects::none, "das_get_jit_at_link_name")->args({"ann","indexType"});
            addExternInline<DAS_BIND_FUN(das_get_jit_debug_enter)>(*this, lib,  "get_jit_debug_enter",
                SideEffects::none, "das_get_jit_debug_enter");
            addExternInline<DAS_BIND_FUN(das_get_jit_debug_exit)>(*this, lib,  "get_jit_debug_exit",
                SideEffects::none, "das_get_jit_debug_exit");
            addExternInline<DAS_BIND_FUN(das_get_jit_debug_line)>(*this, lib,  "get_jit_debug_line",
                SideEffects::none, "das_get_jit_debug_line");
            addExternInline<DAS_BIND_FUN(das_get_jit_initialize_fileinfo)>(*this, lib,  "get_jit_initialize_fileinfo",
                SideEffects::none, "das_get_jit_initialize_fileinfo");
            addExternInline<DAS_BIND_FUN(das_get_jit_free_fileinfo)>(*this, lib,  "get_jit_free_fileinfo",
                SideEffects::none, "das_get_jit_free_fileinfo");
            addExternInline<DAS_BIND_FUN(das_recreate_fileinfo_name)>(*this, lib,  "recreate_fileinfo_name",
                SideEffects::worstDefault, "das_recreate_fileinfo_name");
            addExternInline<DAS_BIND_FUN(loadDynamicLibrary)>(*this, lib,  "load_dynamic_library",
                SideEffects::worstDefault, "loadDynamicLibrary")
                    ->args({"filename"});
            addExternInline<DAS_BIND_FUN(getFunctionAddress)>(*this, lib,  "get_function_address",
                SideEffects::worstDefault, "getFunctionAddress")
                    ->args({"library","name"});
            addExternInline<DAS_BIND_FUN(closeLibrary)>(*this, lib,  "close_dynamic_library",
                SideEffects::worstDefault, "closeLibrary")
                    ->args({"library"});
            addExternInline<DAS_BIND_FUN(create_shared_library)>(*this, lib,  "create_shared_library",
                SideEffects::worstDefault, "create_shared_library")
                    ->args({"objFilePath","libraryName","dasLib","customLinker","extraLinkerArgs","isShared","linkWholeLib","debugInfo","staticRuntime","context"});
            addExternInline<DAS_BIND_FUN(create_static_library)>(*this, lib,  "create_static_library",
                SideEffects::worstDefault, "create_static_library")
                    ->args({"objFilePath","libraryName","customTool","context"});
            addExternInline<DAS_BIND_FUN(host_jit_triple)>(*this, lib, "host_jit_triple",
                SideEffects::none, "host_jit_triple");
            addExternInline<DAS_BIND_FUN(link_wasm)>(*this, lib,  "link_wasm",
                SideEffects::worstDefault, "link_wasm")
                    ->args({"objFilePath","wasmPath","runtimeLibPath","customEmcc","memory64","context"});
            addExternInline<DAS_BIND_FUN(jit_set_jit_state)>(*this, lib,  "set_jit_state",
                SideEffects::worstDefault, "jit_set_jit_state")
                    ->args({"context","shared_lib","llvm_ee","llvm_ctx"});
            addExternInline<DAS_BIND_FUN(jit_get_jit_state)>(*this, lib,  "get_jit_state",
                SideEffects::worstDefault, "jit_get_jit_state")
                    ->args({"block","context","at"});
            addExternInline<DAS_BIND_FUN(jit_release_jit_state)>(*this, lib,  "release_jit_state",
                SideEffects::worstDefault, "jit_release_jit_state")
                    ->args({"context"});
            addExternInline<DAS_BIND_FUN(jit_free_engine)>(*this, lib, "free_jit_engine",
                SideEffects::worstDefault, "jit_free_engine")
                    ->args({"llvm_ee","llvm_ctx"});
            addConstant<uint32_t>(*this, "SIZE_OF_PROLOGUE", uint32_t(sizeof(Prologue)));
            addConstant<uint32_t>(*this, "SIZE_OF_SIMNODE_INTEROP", uint32_t(sizeof(SimNode_AotInteropBase)));
            addConstant<uint32_t>(*this, "CONTEXT_OFFSET_OF_EVAL_TOP", uint32_t(uint32_t(offsetof(Context, stack) + offsetof(StackAllocator, evalTop))));
            addConstant<uint32_t>(*this, "ARRAY_MAGIC", uint32_t(DAS_ARRAY_MAGIC));
            // array_lock / table_lock skip shared or hopeless containers; mask for define_lock / define_unlock (llvm_jit_runtime.das)
            Array lockExempt;
            lockExempt.flags = 0;
            lockExempt.shared = true;
            lockExempt.hopeless = true;
            addConstant<uint32_t>(*this, "ARRAY_LOCK_EXEMPT_FLAGS", lockExempt.flags);
            addConstant<uint32_t>(*this, "CONTEXT_OFFSET_OF_GLOBALS", uint32_t(uint32_t(offsetof(Context, globals))));
            addConstant<uint32_t>(*this, "CONTEXT_OFFSET_OF_STOP_FLAGS", uint32_t(uint32_t(offsetof(Context, stopFlags))));
            addConstant<uint32_t>(*this, "SIMFUNCTION_OFFSET_OF_JIT_FUNCTION", uint32_t(uint32_t(offsetof(SimFunction, jitFunction))));
            addConstant<uint32_t>(*this, "CONTEXT_OFFSET_OF_SHARED", uint32_t(uint32_t(offsetof(Context, shared))));
            static_assert(offsetof(Context, tempStringBusy)==offsetof(Context, tempStringWanted)+1, "the JIT arms both with one store");
            addConstant<uint32_t>(*this, "CONTEXT_OFFSET_OF_TEMP_STRING_WANTED", uint32_t(uint32_t(offsetof(Context, tempStringWanted))));
            addConstant<uint32_t>(*this, "CONTEXT_OFFSET_OF_FAST_CALL_DEPTH", uint32_t(offsetof(Context, fastCallDepth)));
            addConstant<uint32_t>(*this, "CONTEXT_OFFSET_OF_FRAMED_CALL_DEPTH", uint32_t(offsetof(Context, framedCallDepth)));
            addConstant<uint32_t>(*this, "CONTEXT_OFFSET_OF_JIT_STACK_FLOOR", uint32_t(offsetof(Context, jitStackFloor)));
            addConstant<uint32_t>(*this, "CONTEXT_OFFSET_OF_KEEP_ALIVE", uint32_t(offsetof(Context, keepAliveLeft)));
            addConstant<uint32_t>(*this, "KEEP_ALIVE_ROUNDS", uint32_t(Context::KEEP_ALIVE_ROUNDS));
            addConstant<uint32_t>(*this, "CONTEXT_OFFSET_OF_SINGLE_STEP_MODE", Context::singleStepModeOffset());
            // lets make sure its all aot ready
            verifyAotReady();
        }
        virtual ModuleAotType aotRequire ( TextWriter & tw ) const override {
            tw << "#include \"daScript/simulate/aot_builtin_jit.h\"\n";
            tw << "#include \"daScript/misc/sysos.h\"\n";
            return ModuleAotType::cpp;
        }
    };
}

REGISTER_MODULE_IN_NAMESPACE(Module_Jit,das);
