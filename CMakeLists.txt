cmake_minimum_required (VERSION 3.24)
project (DAS VERSION 0.6.6)

# Set build type to Debug by default. If not set it will break
# dependencies for modules.
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE Debug CACHE STRING "Build type" FORCE)
endif()
# enable_testing() must live at the top-level scope of the top-level
# CMakeLists.txt for `ninja test` / ctest to work from the build root.
# The actual add_test() calls live under tests-cpp/.
enable_testing()
include(GNUInstallDirs)

# for now we gonna run with exceptions enabled
#add_compile_definitions(DAS_ENABLE_EXCEPTIONS=1)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
#set(CMAKE_CXX_EXTENSIONS OFF)

# Emit build/compile_commands.json (per-TU compiler flags). Honored by the
# Ninja and Makefile generators; the Visual Studio generator ignores it (use a
# side Ninja dir on Windows). Powers the MCP cpp_compile_check / cpp_build_info
# tools (utils/mcp/tools/cpp_compile_check.das).
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

option(DAS_CPP_EXCEPTIONS "Use C++ runtime exceptions (native builds enable RTTI for shared exception identity)" OFF)
option(DAS_FLEX_BISON_DISABLED "Disable FLEX/BISON stage" OFF)
option(DAS_STRICT_ALIASING "Keep gcc strict aliasing on (exposes type-pun bugs)" OFF)
option(DAS_PACK_RELATIVE_RELOCS "Link with -z pack-relative-relocs (DT_RELR) where the linker supports it and the target glibc is 2.36+ (older glibc cannot load DT_RELR)" ON)
option(DAS_LINKER_GC_SECTIONS "Linux Release: put each function and object in its own section and link with --gc-sections, dropping unreferenced code (the /OPT:REF of MSVC builds)" ON)
option(DAS_LINKER_ICF "Linux Release: link with lld --icf=safe, folding identical functions whose address is not taken (the /OPT:ICF of MSVC builds); needs an lld that reads the compiler's LTO bitcode" ON)
option(DAS_CLANG_BIND_DISABLED "Disable dasClangBind (libclang bindings, C/C++ parsing)" ON)
option(DAS_LLVM_DISABLED "Disable dasLLVM (llvm bindings)" OFF)
option(DAS_CUDA_DISABLED "Disable dasCUDA (CUDA driver + NVRTC late externs and the CUDA C emitter; pure das, no toolkit at build time; 64-bit hosts only)" OFF)
option(DAS_SMT_DISABLED "Disable dasSMT (Z3 SMT solver bindings)" ON)
option(DAS_HV_DISABLED "Disable dasHV (websokets,http server and client)" OFF)
option(DAS_HV_OPENSSL_DISABLED "Build dasHV without OpenSSL: plain HTTP and WebSocket only, every https:// and wss:// call fails" OFF)
option(DAS_GLFW_DISABLED "Disable dasGLFW (GLFW window for graphics apps)" OFF)
option(DAS_IMGUI_DISABLED "Disable dasImgui (Dear ImGui bindings + widget DSL; needs dasGlfw + dasClipboard)" OFF)
# Apple builds run Vulkan only through MoltenVK, whose compute limits decline the kernels the
# module exists to serve, so the module is off there by default; -DDAS_VULKAN_DISABLED=OFF opts in.
if(APPLE)
    set(DAS_VULKAN_DISABLED_DEFAULT ON)
else()
    set(DAS_VULKAN_DISABLED_DEFAULT OFF)
endif()
option(DAS_VULKAN_DISABLED "Disable dasVulkan (Vulkan bindings generated from vk.xml; headers + volk vendored, no SDK needed; on by default on Apple)" ${DAS_VULKAN_DISABLED_DEFAULT})
option(DAS_AUDIO_DISABLED "Disable dasAudio (Miniaudio sound library)" OFF)
option(DAS_STDDLG_DISABLED "Disable dasStdDlg (File new,open,save etc dialogs)" OFF)
option(DAS_MESHOPTIMIZER_DISABLED "Disable dasMeshOptimizer (mesh processing and buffer codecs)" OFF)
option(DAS_STBIMAGE_DISABLED "Disable dasStbImage (StbImage bindings, image loading and saving)" OFF)
option(DAS_METAL_DISABLED "Disable dasMetal (native Metal compute binding, Apple only)" OFF)
option(DAS_ACCELERATE_DISABLED "Disable dasAccelerate (Accelerate BLAS binding — AMX/SME, Apple only)" OFF)
option(DAS_CLIPBOARD_DISABLED "Disable dasClipboard (system clipboard transport)" OFF)

option(DAS_PUGIXML_DISABLED "Disable dasPUGIXML (xml parsing library)" OFF)
option(DAS_SQLITE_DISABLED "Disable dasSQLITE (sqlite3 library)" ON)
option(DAS_CRYPTO_DISABLED "Disable dasCrypto (OpenSSL cryptographic primitives)" ON)
option(DAS_TOOLS_DISABLED "Disable dasTools" OFF)
option(DAS_TREE_SITTER_DISABLED "Disable dasTreeSitter and the tree-sitter-daslang grammar" OFF)
option(DAS_TERMINAL_DISABLED "Disable the renderless dasTerminal state machine" OFF)
option(DAS_AOT_EXAMPLES_DISABLED "Disable dasAOT examples" OFF)
option(DAS_TUTORIAL_DISABLED "Disable dasTutorial" OFF)
option(DAS_TESTS_DISABLED "Disable the test executables and the examples ctest runs" OFF)
option(DAS_LTO_DISABLED "Build Release without link-time optimization (a faster link, a slower binary)" OFF)
option(DAS_BUILD_DOCUMENTATION "Build HTML documentation via Sphinx during install" OFF)
option(DAS_ENABLE_PIC "Build static libs as position-independent code (UNIX, required to link into shared objects)" ON)
# Single source of truth for the MSVC C runtime: drives CMAKE_MSVC_RUNTIME_LIBRARY
# (all daslang targets, every config) and libhv's BUILD_FOR_MT (modules/dasHV) in
# lockstep, so no target can disagree on /MT vs /MD. See CMakeCommon.txt.
option(DAS_USE_STATIC_STD_LIBS "Link the static MSVC runtime (/MT); OFF = dynamic (/MD)" OFF)
# Forces vecmath's scalar per-lane backend on SIMD-capable hosts. The backend is
# auto-selected on targets with no SIMD ISA (Cortex-M, RISC-V without V); this knob
# exists so the full test suite can validate it on x64.
option(DAS_VECMATH_SCALAR "Force the scalar (non-SIMD) vecmath backend" OFF)
if(DAS_VECMATH_SCALAR)
    add_compile_definitions(_TARGET_SIMD_SCALAR=1)
endif()
# Upper bound on JobQue worker threads (caps get_total_hw_threads / get_total_hw_jobs and the
# persistent job pool). Empty = platform.h default: 8 on wasm (keeps a web build from spawning one
# Web Worker per logical core), effectively uncapped elsewhere (the cores-1 rule governs).
set(DAS_MAX_HW_JOBS "" CACHE STRING "Max JobQue worker threads (empty = platform.h default: 8 wasm, uncapped elsewhere)")
if(DAS_MAX_HW_JOBS)
    add_compile_definitions(DAS_MAX_HW_JOBS=${DAS_MAX_HW_JOBS})
endif()
# RelWithDebInfo is permanently our heap-leak tracking / audit build.
# DAS_TRACK_ALLOC=1 (and the global new/delete override) are auto-enabled below
# via generator expressions; tracker source files are #if DAS_TRACK_ALLOC-gated
# so they compile to empty TUs in Release/Debug.
#
# Note on RelWithDebInfo inlining: CMakeCommon's SETUP_COMPILER hard-resets
# CMAKE_CXX_FLAGS_RELWITHDEBINFO without any explicit /Ob level. Because the
# flag string retains /O2 (added by MSBuild's RelWithDebInfo defaults), /O2
# implies /Ob2 per the MSVC docs, so codegen still matches Release inlining.
# Do not reintroduce an /Ob1 -> /Ob2 string(REPLACE) here -- CMakeCommon would
# overwrite it, making the replace dead code.
set(DAS_INSTALL_BINDIR bin CACHE STRING "Directory where to install binaries")
set(DAS_INSTALL_LIBDIR lib CACHE STRING "Directory where to install binaries")
set(DAS_INSTALL_DOCDIR . CACHE STRING "Directory where to install documentation")
set(DAS_INSTALL_DASLIBDIR daslib CACHE STRING "Directory where to install daslib")
set(DAS_INSTALL_EXAMPLESDIR examples CACHE STRING "Directory where to install examples")
set(DAS_INSTALL_MODULESDIR modules CACHE STRING "Directory where to install modules")
set(DAS_INSTALL_TUTORIALSDIR tutorials CACHE STRING "Directory where to install tutorial sources")
set(DAS_INSTALL_DASTESTDIR dastest CACHE STRING "Directory where to install dastest")

IF(WIN32)
    IF(DAS_LLVM_DISABLED)
        # FOR NOW DISABLE EXCEPTIONS AND USE SETJMP/LONGJUMP, IF JIT IS ENABLED
        add_compile_definitions(DAS_ENABLE_EXCEPTIONS=1)
    ENDIF()
ENDIF()

INCLUDE(./CMakeCommon.txt)
include(${CMAKE_CURRENT_SOURCE_DIR}/cmake/das_lane.cmake)

IF(DEFINED DAS_CONFIG_INCLUDE_DIR)
    INCLUDE_DIRECTORIES(${DAS_CONFIG_INCLUDE_DIR})
ENDIF()

set_property(GLOBAL PROPERTY USE_FOLDERS ON)

if(DAS_BOOTSTRAP)
    set(DAS_OUTPUT_DIR ${CMAKE_BINARY_DIR})
    file(WRITE ${CMAKE_BINARY_DIR}/bin/daslang.root "${PROJECT_SOURCE_DIR}\n")
else()
    set(DAS_OUTPUT_DIR ${PROJECT_SOURCE_DIR})
endif()
set(EXECUTABLE_OUTPUT_PATH  ${DAS_OUTPUT_DIR}/bin/)

# Disable vcpkg's per-target applocal deploy project-wide.
#
# When built through the vcpkg toolchain on Windows, VCPKG_APPLOCAL_DEPS
# defaults to ON, which appends a POST_BUILD "vcpkg z-applocal" step to every
# executable / shared library. Since all of our binaries emit into the single
# shared bin/, that means dozens of targets (the ~40 integration tutorials, the
# test exes, the modules) each concurrently re-copy the same runtime DLLs into
# bin/. Under Ninja's parallel link those copies collide on Windows with
# "The process cannot access the file because it is being used by another
# process" — a flaky build failure (observed on win32 Release).
#
# That deploy is pure redundant work for this project: our own DLLs
# (libDaScriptDyn*.dll, ...) build directly into bin/, and every module that
# needs a third-party DLL deploys it itself with an idempotent, single-target
# copy_if_different (openssl via dasHV, glfw3.dll via dasGlfw). openssl is the
# only vcpkg-installed package in any workflow, and it is covered by dasHV — so
# nothing relies on vcpkg's applocal pass. Turning it off removes the race for
# all targets and loses no deployed dependency. No-op on non-Windows / non-vcpkg
# builds, where the variable is unused.
set(VCPKG_APPLOCAL_DEPS OFF)

SET(LINUX_UUID FALSE)

IF(NOT DAS_FLEX_BISON_DISABLED)

# On macOS, search Homebrew for keg-only versions of Bison and Flex. Xcode does
# not provide new enough versions for us to use.
if (CMAKE_HOST_SYSTEM_NAME MATCHES "Darwin")
    execute_process(
        COMMAND brew --prefix bison
        RESULT_VARIABLE BREW_BISON
        OUTPUT_VARIABLE BREW_BISON_PREFIX
        OUTPUT_STRIP_TRAILING_WHITESPACE
    )
    if (BREW_BISON EQUAL 0 AND EXISTS "${BREW_BISON_PREFIX}")
        message(STATUS "Found Bison keg installed by Homebrew at ${BREW_BISON_PREFIX}")
        set(BISON_EXECUTABLE "${BREW_BISON_PREFIX}/bin/bison")
    endif()

    execute_process(
        COMMAND brew --prefix flex
        RESULT_VARIABLE BREW_FLEX
        OUTPUT_VARIABLE BREW_FLEX_PREFIX
        OUTPUT_STRIP_TRAILING_WHITESPACE
    )
    if (BREW_FLEX EQUAL 0 AND EXISTS "${BREW_FLEX_PREFIX}")
        message(STATUS "Found Flex keg installed by Homebrew at ${BREW_FLEX_PREFIX}")
        set(FLEX_EXECUTABLE "${BREW_FLEX_PREFIX}/bin/flex")
    endif()
endif()

    FIND_FLEX_AND_BISON()
ENDIF()

SETUP_COMPILER()
option(DAS_PGO "Build with profile-guided optimization (Clang): an instrumented daslang_static the bootstrap build in <build>/bootstrap makes runs the tests" OFF)
option(DAS_PREBUILT_DASLIB "daslang carries daslib AOT stubs and module-cache records the bootstrap build in <build>/bootstrap writes" OFF)
set(DAS_BOOTSTRAP_DIR ${CMAKE_BINARY_DIR}/bootstrap)
if(DAS_PGO_INSTRUMENT)
    add_compile_options(-fprofile-generate=${CMAKE_BINARY_DIR}/raw)
    add_link_options(-fprofile-generate=${CMAKE_BINARY_DIR}/raw)
elseif(DAS_PGO OR DAS_PREBUILT_DASLIB)
    get_cmake_property(_vars CACHE_VARIABLES)
    list(FILTER _vars INCLUDE REGEX "^(DAS_.*_DISABLED|CMAKE_BUILD_TYPE|CMAKE_C_COMPILER|CMAKE_CXX_COMPILER|CMAKE_OSX_ARCHITECTURES)$")
    foreach(_v IN LISTS _vars)
        list(APPEND _args "-D${_v}=$CACHE{${_v}}")
    endforeach()
    execute_process(COMMAND ${CMAKE_COMMAND} -S ${PROJECT_SOURCE_DIR} -B ${DAS_BOOTSTRAP_DIR} -G ${CMAKE_GENERATOR}
        ${_args} -DDAS_LTO_DISABLED=ON -DDAS_BOOTSTRAP=ON -DDAS_PGO_INSTRUMENT=${DAS_PGO} COMMAND_ERROR_IS_FATAL ANY)
endif()
if(DAS_PGO)
    execute_process(COMMAND ${CMAKE_CXX_COMPILER} -print-prog-name=llvm-profdata OUTPUT_VARIABLE _profdata OUTPUT_STRIP_TRAILING_WHITESPACE)
    add_custom_command(OUTPUT ${DAS_BOOTSTRAP_DIR}/das.profdata
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
        COMMENT "Training the PGO profile"
        COMMAND ${CMAKE_COMMAND} --build ${DAS_BOOTSTRAP_DIR} --config $<CONFIG> --target daslang_static
        COMMAND ${DAS_BOOTSTRAP_DIR}/bin/daslang_static dastest/dastest.das -- --failures-only --test tests
            --cache-dir ${DAS_BOOTSTRAP_DIR}/test_cache || true
        COMMAND ${_profdata} merge -o ${DAS_BOOTSTRAP_DIR}/das.profdata ${DAS_BOOTSTRAP_DIR}/raw)
    add_custom_target(das_pgo_profile DEPENDS ${DAS_BOOTSTRAP_DIR}/das.profdata)
    add_compile_options(-fprofile-use=${DAS_BOOTSTRAP_DIR}/das.profdata -Wno-profile-instr-unprofiled -Wno-profile-instr-out-of-date -Wno-backend-plugin)
    add_link_options(-fprofile-use=${DAS_BOOTSTRAP_DIR}/das.profdata)
endif()
if(DAS_CPP_EXCEPTIONS)
    add_compile_definitions(DAS_ENABLE_EXCEPTIONS=1)
    if(NOT EMSCRIPTEN)
        if(MSVC)
            add_compile_options($<$<COMPILE_LANGUAGE:CXX>:/GR>)
        else()
            add_compile_options($<$<COMPILE_LANGUAGE:CXX,OBJCXX>:-frtti>)
        endif()
    endif()
endif()


IF(UNIX AND DAS_ENABLE_PIC)
    # On windows PIC is noop.
    set(CMAKE_POSITION_INDEPENDENT_CODE ON)
ENDIF()

set(THREADS_PREFER_PTHREAD_FLAG ON)
find_package(Threads REQUIRED)

FILE(GLOB DAS_AOT_DASLIB_DEPENDS CONFIGURE_DEPENDS "${PROJECT_SOURCE_DIR}/daslib/*.das")

MACRO(DAS_AOT_EXT input_files genList mainTarget dasAotTool dasAotToolArg)
    # DAS_AOT_EXTRA_DEPENDS lets a caller add inputs (e.g. the entry file's own
    # require graph) that this macro can't discover; empty for normal callers.
    set(all_depends ${dasAotTool} ${PROJECT_SOURCE_DIR}/utils/aot/main.das ${DAS_AOT_DASLIB_DEPENDS} ${DAS_AOT_EXTRA_DEPENDS})
    set(all_outputs "")
    # Per-file args; chunked to keep each invocation under Windows'
    # 32K command-line limit when worktree paths are long.
    set(_DAS_AOT_BATCH_SIZE 60)
    set(_aot_args "")
    set(_aot_iso_commands "")

    set(_aot_inputs ${input_files})
    list(FILTER _aot_inputs EXCLUDE REGEX "/(failed_|cant_|invalid_)[^/]*$")
    foreach(input ${_aot_inputs})
        get_filename_component(input_src ${input} ABSOLUTE)
        get_filename_component(input_dir ${input_src} DIRECTORY)
        get_filename_component(input_name ${input} NAME)
        if(${dasAotToolArg} STREQUAL "-ctx")
            set(out_dir ${input_dir}/_standalone_ctx_generated)
            set(out_arg "${input_dir}/_standalone_ctx_generated/")
            set(out_src "${input_dir}/_standalone_ctx_generated/${input_name}.cpp")
        else()
            set(out_dir ${input_dir}/_aot_generated)
            set(out_arg "${out_dir}/${mainTarget}_${input_name}.cpp")
            set(out_src "${out_dir}/${mainTarget}_${input_name}.cpp")
        endif()

        # Add to dependencies
        list(APPEND all_depends ${input_src})

        # Add to outputs
        list(APPEND all_outputs ${out_src})
        list(APPEND ${genList} ${out_src})

        file(RELATIVE_PATH input_rel ${PROJECT_SOURCE_DIR} ${input_src})

        if(input_rel IN_LIST DAS_AOT_ISOLATED_INPUTS)
            list(APPEND _aot_iso_commands COMMAND ${dasAotTool} ${PROJECT_SOURCE_DIR}/utils/aot/main.das -- ${dasAotToolArg} ${input_rel} ${out_arg} ${CROSS_PLATFORM} ${DAS_AOT_EXTRA_ARGS})
        else()
            list(APPEND _aot_args ${dasAotToolArg} ${input_rel} ${out_arg})
        endif()

        file(MAKE_DIRECTORY ${out_dir})
        set_source_files_properties(${out_src} PROPERTIES GENERATED TRUE)
    endforeach()

    math(EXPR _aot_chunk_args "${_DAS_AOT_BATCH_SIZE} * 3")
    DAS_CHUNKS(_batches ${_aot_chunk_args} ${_aot_args})
    set(_commands "")
    foreach(i ${_batches})
        list(APPEND _commands COMMAND ${dasAotTool} ${PROJECT_SOURCE_DIR}/utils/aot/main.das -- ${_batches_${i}} ${CROSS_PLATFORM} ${DAS_AOT_EXTRA_ARGS})
    endforeach()
    list(APPEND _commands ${_aot_iso_commands})

    ADD_CUSTOM_COMMAND(
        OUTPUT  ${all_outputs}
        DEPENDS ${all_depends}
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
        COMMENT "AOT compiling files..."
        ${_commands}
    )
    set(custom_name ${mainTarget}_genaot)
    ADD_CUSTOM_TARGET(${custom_name} DEPENDS ${all_outputs})
    ADD_DEPENDENCIES(${mainTarget} ${custom_name})
ENDMACRO()

MACRO(DAS_AOT input genList mainTarget dasAotTool)
    DAS_AOT_EXT("${input}" ${genList} ${mainTarget} ${dasAotTool} -aot)
ENDMACRO()

MACRO(DAS_AOT_STANDALONE input genList mainTarget dasAotTool dasAotToolArg)
    get_filename_component(input_src ${input} ABSOLUTE)
    get_filename_component(input_dir ${input_src} DIRECTORY)
    get_filename_component(input_name ${input} NAME)
    set(out_dir ${input_dir}/_standalone_ctx_generated)
    set(out_inc ${out_dir}/${input_name}.h)
    set(out_src ${out_dir}/${input_name}.cpp)
    get_filename_component(ctx_name ${input} NAME_WE)
    file(MAKE_DIRECTORY ${out_dir})
    ADD_CUSTOM_COMMAND(
            DEPENDS ${input_src} ${dasAotTool}
            OUTPUT  ${out_src}
            COMMENT "AOT precompiling ${input_src} -> ${out_src}"
            COMMAND ${dasAotTool} ${dasAotToolArg} ${input_src} ${out_dir} -cross-platform -standalone-context ${ctx_name} -standalone-class Standalone
    )
    list(APPEND ${genList} ${out_src})
    set(custom_name ${mainTarget}_${input_name}_standalone)
    ADD_CUSTOM_TARGET(${custom_name} DEPENDS ${out_src})
    set_source_files_properties(${out_src} PROPERTIES GENERATED TRUE)
    SET_TARGET_PROPERTIES(${custom_name} PROPERTIES FOLDER _${mainTarget}_aot)
    ADD_DEPENDENCIES(${mainTarget} ${custom_name})
ENDMACRO()

MACRO(DAS_AOT_CTX input genList mainTarget dasAotTool)
    DAS_AOT_EXT("${input}" ${genList} ${mainTarget} ${dasAotTool} -ctx)
ENDMACRO()

MACRO(DAS_AOT_LIB input genList mainTarget dasAotTool)
    DAS_AOT_EXT("${input}" ${genList} ${mainTarget} ${dasAotTool} -aotlib)
ENDMACRO()

# LLVM analog of DAS_AOT_LIB: emit a native .o per .das (this module only) via the LLVM
# backend instead of the C++ proxy. Linked as external objects, so their load ctors
# self-register into the AOT library. Needs LLVM (call only under NOT DAS_LLVM_DISABLED).
MACRO(DAS_LLVM_AOT_LIB input_files genList mainTarget)
    # The emit-object codegen lives in dasLLVM's daslib (loaded at runtime), so depend
    # on it too -- ninja re-emits the .o when the codegen changes, not just the binary.
    file(GLOB _das_llvm_aot_codegen CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/modules/dasLLVM/daslib/*.das)
    set(all_outputs "")
    # Emit in batches of 32 files per daslang process: the ~52-file dasLLVM compile-time load
    # is paid once per batch, not per file (as run_tests_jit's 16-file chunks amortize it). Any
    # file in a batch changing re-emits the whole batch; ninja still runs batches in parallel.
    if(NOT DAS_LLVM_AOT_BATCH_SIZE)
        set(DAS_LLVM_AOT_BATCH_SIZE 32)
    endif()
    set(_llvm_aot_shared "")
    set(_llvm_aot_isolated "")
    foreach(input ${input_files})
        get_filename_component(_abs ${input} ABSOLUTE BASE_DIR ${PROJECT_SOURCE_DIR})
        file(RELATIVE_PATH _rel ${PROJECT_SOURCE_DIR} ${_abs})
        if(_rel IN_LIST DAS_AOT_ISOLATED_INPUTS)
            list(APPEND _llvm_aot_isolated ${input})
        else()
            list(APPEND _llvm_aot_shared ${input})
        endif()
    endforeach()
    DAS_CHUNKS(_llvm_aot_batches ${DAS_LLVM_AOT_BATCH_SIZE} ${_llvm_aot_shared})
    foreach(input ${_llvm_aot_isolated})
        list(LENGTH _llvm_aot_batches _n)
        math(EXPR _n "${_n} + 1")
        list(APPEND _llvm_aot_batches ${_n})
        set(_llvm_aot_batches_${_n} ${input})
    endforeach()
    foreach(_b ${_llvm_aot_batches})
        set(_batch_rels "")
        set(_batch_srcs "")
        set(_batch_objs "")
        foreach(input ${_llvm_aot_batches_${_b}})
            get_filename_component(input_src ${input} ABSOLUTE)
            get_filename_component(input_dir ${input_src} DIRECTORY)
            set(out_dir ${input_dir}/_llvm_aot_generated)
            file(RELATIVE_PATH input_rel ${PROJECT_SOURCE_DIR} ${input_src})
            string(REPLACE "/" "_" input_id ${input_rel})
            set(out_obj ${out_dir}/${mainTarget}_${input_id}.o)
            file(MAKE_DIRECTORY ${out_dir})
            list(APPEND all_outputs ${out_obj})
            list(APPEND ${genList} ${out_obj})
            set_source_files_properties(${out_obj} PROPERTIES GENERATED TRUE EXTERNAL_OBJECT TRUE)
            list(APPEND _batch_rels ${input_rel})
            list(APPEND _batch_srcs ${input_src})
            list(APPEND _batch_objs ${out_obj})
        endforeach()
        list(LENGTH _batch_rels _batch_n)
        ADD_CUSTOM_COMMAND(
            OUTPUT  ${_batch_objs}
            DEPENDS daslang ${_batch_srcs} ${PROJECT_SOURCE_DIR}/utils/internal/jit/main.das ${_das_llvm_aot_codegen} ${DAS_AOT_DASLIB_DEPENDS} ${DAS_AOT_EXTRA_DEPENDS}
            WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
            COMMENT "LLVM-AOT compiling ${_batch_n} files"
            COMMAND daslang ${PROJECT_SOURCE_DIR}/utils/internal/jit/main.das -- ${_batch_rels} --aot-object --aot-object-prefix ${mainTarget} ${DAS_LLVM_AOT_EXTRA_ARGS}
        )
    endforeach()
    set(custom_name ${mainTarget}_genllvmaot)
    ADD_CUSTOM_TARGET(${custom_name} DEPENDS ${all_outputs})
    ADD_DEPENDENCIES(${mainTarget} ${custom_name})
ENDMACRO()

SET(UNITZE_BUILD_BATCH_SIZE 10)

MACRO(UNITIZE_BUILD input_dir genList)
    set(unitList)
    set(files ${${genList}})
    set(out_dir "${PROJECT_SOURCE_DIR}/${input_dir}/_aot_generated")
    set_source_files_properties(${files} PROPERTIES HEADER_FILE_ONLY true)
    DAS_CHUNKS(_unit_batches ${UNITZE_BUILD_BATCH_SIZE} ${files})
    foreach(_b ${_unit_batches})
        math(EXPR batch_index "${_b} - 1")
        set(unit_build_file "${out_dir}/unity_build_${batch_index}.cpp")
        FILE(WRITE ${unit_build_file} "// unity build batch ${batch_index}\n")
        list(APPEND unitList ${unit_build_file})
        foreach(source_file ${_unit_batches_${_b}})
            get_filename_component(input_name ${source_file} NAME)
            FILE(APPEND ${unit_build_file} "#include \"${input_name}\"\n")
        endforeach()
    endforeach()
    list(APPEND ${genList} ${unitList})
ENDMACRO()

FIND_PROGRAM(CLANG_BIN_EXE clang)
IF(CLANG_BIN_EXE)
    MACRO(DAS_CPP_BIND_AST tgt generate_das header_from prefix src_dir inc_dirs extras)
        MESSAGE(STATUS "Generating C++ bindings target ${tgt} from ${header_from}")
        ADD_CUSTOM_TARGET(${tgt})
        ADD_DEPENDENCIES(${tgt} daslang)
        ADD_CUSTOM_COMMAND(
            TARGET ${tgt}
            WORKING_DIRECTORY ${src_dir}
            VERBATIM
            COMMAND ${CLANG_BIN_EXE} -Xclang -ast-dump=json -x c++ -c ${header_from} -I${inc_dirs} > ${header_from}.json 2> ${header_from}.json.log || cmd /c exit /b 0
            COMMENT "Generating JSON AST for ${header_from} to ${header_from}.json\ninclude directories are ${inc_dirs}\n"
        )
        ADD_CUSTOM_COMMAND(
            TARGET ${tgt}
            WORKING_DIRECTORY ${src_dir}
            VERBATIM
            COMMAND daslang ${generate_das} -args ${header_from}.json ${prefix} "${extras}"
            COMMENT "Generating C++ bindings from ${header_from}.json\n"
        )
    ENDMACRO()

    MACRO(DAS_OUTPUT_AST tgt header_from src_dir inc_dirs)
        MESSAGE(STATUS "Generating C++ bindings target ${tgt} from ${header_from}")
        ADD_CUSTOM_TARGET(${tgt})
        ADD_DEPENDENCIES(${tgt} daslang)
        ADD_CUSTOM_COMMAND(
            TARGET ${tgt}
            WORKING_DIRECTORY ${src_dir}
            VERBATIM
            COMMAND ${CLANG_BIN_EXE} -Xclang -ast-dump -x c++ -c ${header_from} -I${inc_dirs} > ${header_from}.ast 2> ${header_from}.ast.log || cmd /c exit /b 0
            COMMENT "Generating JSON AST for ${header_from} to ${header_from}.json\ninclude directoryes are ${inc_dirs}\n"
        )
    ENDMACRO()

    MACRO(DAS_OUTPUT_JSON tgt header_from src_dir inc_dirs)
        MESSAGE(STATUS "Generating C++ bindings target ${tgt} from ${header_from}")
        ADD_CUSTOM_TARGET(${tgt})
        ADD_DEPENDENCIES(${tgt} daslang)
        ADD_CUSTOM_COMMAND(
            TARGET ${tgt}
            WORKING_DIRECTORY ${src_dir}
            VERBATIM
            COMMAND ${CLANG_BIN_EXE} -Xclang -ast-dump=json -x c++ -c ${header_from} -I${inc_dirs} > ${header_from}.ast 2> ${header_from}.ast.log || cmd /c exit /b 0
            COMMENT "Generating JSON AST for ${header_from} to ${header_from}.json\ninclude directoryes are ${inc_dirs}\n"
        )
    ENDMACRO()


ELSE()
    MACRO(DAS_CPP_BIND_AST tgt generate_das header_from prefix src_dir inc_dirs)
        MESSAGE(STATUS "Skipping C++ bindings from ${header_from}")
    ENDMACRO()

    MACRO(DAS_OUTPUT_AST tgt header_from src_dir inc_dirs)
        MESSAGE(STATUS "Skipping ast dump from from ${header_from}")
    ENDMACRO()

ENDIF()

# All shared libraries should pass through this macro.
# It sets required properties for shared libraries.
# Mingw's ADD_LIBRARY auto-prepends "lib" to the output filename. When the
# target name already starts with "lib" (libDaScript / libDaScriptDyn /
# libDasModuleX), this produces ugly double-lib names like liblibDaScript.a
# or liblibDaScriptDyn.dll on disk. Strip the auto-prefix so output names
# match MSVC convention. Only fires on Windows-non-MSVC: Linux/macOS keep
# their conventional `lib` prefix (which they need to be linkable as -lname).
MACRO(STRIP_DOUBLE_LIB_PREFIX_ON_MINGW lib)
    IF(WIN32 AND NOT MSVC AND "${lib}" MATCHES "^lib")
        SET_TARGET_PROPERTIES(${lib} PROPERTIES PREFIX "" IMPORT_PREFIX "")
    ENDIF()
ENDMACRO()

MACRO(SETUP_DAS_SHARED_LIBRARY lib)
    ADD_LIBRARY(${lib} SHARED ${ARGN})
    SETUP_LIB_DEFINITIONS(${lib})
    SET_TARGET_PROPERTIES(${lib} PROPERTIES
        CXX_VISIBILITY_PRESET hidden
        VISIBILITY_INLINES_HIDDEN ON
    )
    SETUP_LTO(${lib})
    STRIP_DOUBLE_LIB_PREFIX_ON_MINGW(${lib})
    if(MSVC)
        # We export a lot of structures, some of them has not exported internals.
        # Instead of marking everything as exported let's disable
        # warning and refactor our public API in future.
        # MSVC-frontend gate (not WIN32) — clang-mingw doesn't understand /wd flags.
        TARGET_COMPILE_OPTIONS(${lib} PUBLIC /wd4251 /wd4661 /wd4275)
    else()
        SET_TARGET_PROPERTIES(${lib} PROPERTIES POSITION_INDEPENDENT_CODE ON)
    endif()
    TARGET_COMPILE_DEFINITIONS(${lib} PUBLIC DAS_ENABLE_DLL=1)
ENDMACRO()

MACRO(ADD_DAS_STATIC_LIBRARY lib)
    ADD_LIBRARY(${lib} STATIC ${ARGN})
    SETUP_LIB_DEFINITIONS(${lib})
    STRIP_DOUBLE_LIB_PREFIX_ON_MINGW(${lib})
ENDMACRO()


SET(NEED_MODULES_PATH "${CMAKE_CURRENT_BINARY_DIR}/include")

SET(DAS_MODULES_RESOLVE_INC ${NEED_MODULES_PATH}/modules/external_resolve.inc)
SET(DAS_MODULES_NEED_INC ${NEED_MODULES_PATH}/modules/external_need.inc)
SET(DAS_MODULES_DECLARE_INC ${NEED_MODULES_PATH}/modules/external_declare.inc)
SET(DAS_MODULES_PULL_INC ${NEED_MODULES_PATH}/modules/external_pull.inc)
FILE(WRITE ${DAS_MODULES_RESOLVE_INC}.temp "")
FILE(WRITE ${DAS_MODULES_NEED_INC}.temp "")
FILE(WRITE ${DAS_MODULES_DECLARE_INC}.temp "")
FILE(WRITE ${DAS_MODULES_PULL_INC}.temp "")

set(CMAKE_RUNTIME_OUTPUT_DIRECTORY ${EXECUTABLE_OUTPUT_PATH})
set(CMAKE_LIBRARY_OUTPUT_DIRECTORY ${DAS_OUTPUT_DIR}/lib)
set(CMAKE_ARCHIVE_OUTPUT_DIRECTORY ${DAS_OUTPUT_DIR}/lib)

# All dynamic modules libraries will be added here (files like dasModuleAudio.shared_module).
SET(DAS_DYN_MODULES_LIBS)
# All static modules libraries will be added here (files like libDasModuleAudio.a).
SET(DAS_MODULES_LIBS)

SET(DAS_ALL_EXAMPLES)
SET(DAS_EXAMPLES_TO_RUN)
# Honour a curated module list (DAS_MODULES_INCLUDE) when the consuming
# build sets one; otherwise glob every module (default).
IF(DEFINED DAS_MODULES_INCLUDE)
    SET(_modules ${DAS_MODULES_INCLUDE})
ELSE()
    FILE(GLOB _modules RELATIVE "${PROJECT_SOURCE_DIR}/modules" CONFIGURE_DEPENDS "modules/*")
ENDIF()

# Every dynamic module should pass through this macro.
MACRO(ADD_DAS_SHARED_MODULE_LIB module_name)
    MESSAGE("REGISTER DAS SHARED MODULE ${module_name}")
    SET_PROPERTY(GLOBAL APPEND PROPERTY DAS_SHARED_MODULE_TARGETS ${module_name})
    SETUP_DAS_SHARED_LIBRARY(${module_name} ${ARGN})
    DAS_APPLY_STRICT_WARNINGS(${module_name})

    # extract from modules/dasLLVM -> dasLLVM
    SET(SHARED_OUTPUT_PATH "${CMAKE_CURRENT_LIST_DIR}/")
    get_filename_component(FOLDER_NAME "${CMAKE_CURRENT_LIST_DIR}" NAME)
    SET_TARGET_PROPERTIES(${module_name} PROPERTIES
        LIBRARY_OUTPUT_DIRECTORY "${SHARED_OUTPUT_PATH}"
        RUNTIME_OUTPUT_DIRECTORY "${SHARED_OUTPUT_PATH}"
        RUNTIME_OUTPUT_DIRECTORY_DEBUG "${SHARED_OUTPUT_PATH}"
        RUNTIME_OUTPUT_DIRECTORY_MINSIZEREL "${SHARED_OUTPUT_PATH}"
        RUNTIME_OUTPUT_DIRECTORY_RELEASE "${SHARED_OUTPUT_PATH}"
        RUNTIME_OUTPUT_DIRECTORY_RELWITHDEBINFO "${SHARED_OUTPUT_PATH}"
        SUFFIX ".shared_module"
        PREFIX ""
    )
    # Debug builds use _debug suffix so Debug and Release .shared_module can coexist
    SET_PROPERTY(TARGET ${module_name} PROPERTY OUTPUT_NAME_DEBUG "${module_name}_debug")
    # Make the .shared_module's own directory the first place its native deps are
    # searched at load time (e.g. modules/dasGlfw/libglfw.so.3 next to
    # modules/dasGlfw/dasModuleGlfw.shared_module). On Windows the equivalent is
    # done at runtime via LoadLibraryEx flags in src/misc/sysos.cpp. Use APPEND
    # so per-module CMakeLists.txt that adds extra rpaths doesn't clobber this.
    if(APPLE)
        SET_PROPERTY(TARGET ${module_name} APPEND PROPERTY
            BUILD_RPATH "@loader_path"
        )
        SET_PROPERTY(TARGET ${module_name} APPEND PROPERTY
            INSTALL_RPATH "@loader_path"
        )
    elseif(UNIX)
        SET_PROPERTY(TARGET ${module_name} APPEND PROPERTY
            BUILD_RPATH "\$ORIGIN"
        )
        SET_PROPERTY(TARGET ${module_name} APPEND PROPERTY
            INSTALL_RPATH "\$ORIGIN"
        )
    endif()
    # Ignore tutorial, profile, test.
    if(NOT "${FOLDER_NAME}" STREQUAL "tutorial" AND
       NOT "${FOLDER_NAME}" STREQUAL "profile" AND
       NOT "${FOLDER_NAME}" STREQUAL "test" AND
       NOT ${module_name} STREQUAL "dasModuleUnitTest"
       )
        install(TARGETS ${module_name}
            ARCHIVE DESTINATION ${DAS_INSTALL_MODULESDIR}/${FOLDER_NAME}
            RUNTIME DESTINATION ${DAS_INSTALL_MODULESDIR}/${FOLDER_NAME} OPTIONAL
            LIBRARY DESTINATION ${DAS_INSTALL_MODULESDIR}/${FOLDER_NAME} OPTIONAL
        )
        # Compiled dynamic module is useless without config.
        # Build only static lib or create .das_module file if no config exists.
        install(FILES "${CMAKE_CURRENT_LIST_DIR}/.das_module"
            DESTINATION ${DAS_INSTALL_MODULESDIR}/${FOLDER_NAME}
        )
    ENDIF()
    TARGET_COMPILE_DEFINITIONS(${module_name} PRIVATE DAS_MOD_EXPORTS)
    TARGET_LINK_LIBRARIES(${module_name} PUBLIC libDaScriptDyn)
    ADD_DEPENDENCIES(${module_name} libDaScriptDyn)
    # Each shared module needs its own copy of the global new/delete overrides:
    # Windows resolves operator new per-module at link time, and a module that
    # allocates via the tracker but frees through the default CRT (or vice versa)
    # looks like a leak. The TU is #if DAS_TRACK_ALLOC-gated so it compiles empty
    # outside RelWithDebInfo. DAS_TRACK_ALLOC propagates from libDaScriptDyn_runtime.
    target_sources(${module_name} PRIVATE ${PROJECT_SOURCE_DIR}/src/misc/alloc_tracker_overrides.cpp)
    LIST(APPEND DAS_DYN_MODULES_LIBS ${module_name})
ENDMACRO()

# Every static module should pass through this macro.
MACRO(ADD_DAS_STATIC_MODULE_LIB lib)
    MESSAGE("REGISTER DAS STATIC MODULE ${lib}")
    ADD_DAS_STATIC_LIBRARY(${lib} ${ARGN})
    DAS_APPLY_STRICT_WARNINGS(${lib})
    TARGET_LINK_LIBRARIES(${lib} PUBLIC libDaScript)
    # Compiled dynamic module is useless without config.
    # Build only static lib or create .das_module file if no config exists.
    get_filename_component(FOLDER_NAME "${CMAKE_CURRENT_LIST_DIR}" NAME)
    if(NOT "${FOLDER_NAME}" STREQUAL "tutorial" AND
       NOT "${FOLDER_NAME}" STREQUAL "profile" AND
       NOT "${FOLDER_NAME}" STREQUAL "test")
        install(TARGETS
            ${lib}
            EXPORT DASTargets
            RUNTIME DESTINATION ${DAS_INSTALL_BINDIR}
            LIBRARY DESTINATION ${DAS_INSTALL_LIBDIR}
            ARCHIVE DESTINATION ${DAS_INSTALL_LIBDIR}
            INCLUDES DESTINATION include
        )
    ENDIF()

    LIST(APPEND DAS_MODULES_LIBS ${lib})
ENDMACRO()

# If you need both static and dynamic call this.
# module_name target should end on `_mod` and first part should
# be exactly `module_name`. Like `llvm_mod` for llvm module.
MACRO(ADD_MODULE_LIB lib module_name)
    ADD_DAS_STATIC_MODULE_LIB(${lib} ${ARGN})
    ADD_DAS_SHARED_MODULE_LIB(${module_name} ${ARGN})
ENDMACRO()
MACRO(ADD_MODULE_PUB_LIB lib module_name)
    ADD_MODULE_LIB(${lib} ${module_name} ${ARGN})
    SET_TARGET_PROPERTIES(${module_name} PROPERTIES WINDOWS_EXPORT_ALL_SYMBOLS TRUE)
    IF(WIN32)
        set_property(TARGET ${module_name} PROPERTY INTERPROCEDURAL_OPTIMIZATION_RELEASE FALSE)
    ENDIF()
ENDMACRO()

MACRO(ADD_EXAMPLE tgt)
    MESSAGE("EXAMPLE ${tgt}")
    LIST(APPEND DAS_ALL_EXAMPLES ${tgt})
ENDMACRO()

# Register a .das file to be run as a headless example check.
# Modules call this from their CMakeLists.txt for examples that
# can run without GUI, audio, or user interaction.
#
# When DAS_TOOLS_DISABLED=ON the `daslang` target is never created, so the
# run_examples target below (which references $<TARGET_FILE:daslang>) cannot
# be generated. Gate the registration here so every call site is automatically
# safe and DAS_EXAMPLES_TO_RUN stays empty.
MACRO(ADD_EXAMPLE_RUN das_file)
    IF(DAS_TOOLS_DISABLED)
        MESSAGE(STATUS "EXAMPLE_RUN ${das_file} skipped (DAS_TOOLS_DISABLED=ON)")
    ELSE()
        SET(_exe TRUE)
        IF("${ARGN}" STREQUAL "FALSE")
            SET(_exe FALSE)
        ENDIF()
        LIST(APPEND DAS_EXAMPLES_TO_RUN "${das_file}|${_exe}")
    ENDIF()
ENDMACRO()

ADD_EXAMPLE_RUN("${PROJECT_SOURCE_DIR}/examples/dasbind/dasbind_example.das")

# The template every program copies; its exe build runs the collect-carrier proof over it, per PR
# (run_example_main is on the extended checks' modules lane).
ADD_EXAMPLE_RUN("${PROJECT_SOURCE_DIR}/examples/application/main.das")

# CPU path tracer — headless render smoke (no GPU/GUI). Compat gate for the OpenGL<->Vulkan shader
# harmonization: the GL path tracers share
# this CPU rail, so a regression in the shared shader builtins surfaces here. exe=FALSE → interpreted
# run only (the path_tracer AOT executable already covers the AOT-compile path).
ADD_EXAMPLE_RUN("${PROJECT_SOURCE_DIR}/examples/pathTracer/toy_path_tracer.das" FALSE)

FUNCTION(ADD_MODULE_CPP cpp)
    FILE(APPEND ${DAS_MODULES_NEED_INC}.temp "NEED_MODULE(Module_${cpp});\n")
    FILE(APPEND ${DAS_MODULES_DECLARE_INC}.temp "DECLARE_MODULE(Module_${cpp});\n")
    FILE(APPEND ${DAS_MODULES_PULL_INC}.temp "PULL_MODULE(Module_${cpp});\n")
ENDFUNCTION()

FUNCTION(ADD_MODULE_NATIVE native)
    FILE(APPEND ${DAS_MODULES_RESOLVE_INC}.temp "NATIVE_MODULE(\"daslib\",\"daslib\", ${_module}, ${native});\n")
ENDFUNCTION()

FUNCTION(ADD_MODULE_DAS category subfolder native)
    FILE(APPEND ${DAS_MODULES_RESOLVE_INC}.temp "NATIVE_MODULE(${category}, ${subfolder}, ${_module}, ${native});\n")
ENDFUNCTION()

# A resolver row is a path entry only — the .das compiles lazily on require, so deriving
# every descriptor name is safe even in binaries whose native deps cannot serve some of them.
# With no explicit register_native_path call for this category, every identifier-shaped
# quoted token becomes a candidate instead.
FUNCTION(ADD_MODULE_DAS_FROM_DESCRIPTOR category subfolder)
    SET(_descriptor "${PROJECT_SOURCE_DIR}/modules/${_module}/.das_module")
    SET_PROPERTY(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${_descriptor}")
    FILE(READ "${_descriptor}" _descriptor_text)
    STRING(REGEX REPLACE "//[^\n]*" "" _descriptor_text "${_descriptor_text}")
    SET(_candidates "")
    STRING(REGEX MATCHALL "register_native_path\\(\"${category}\", *\"[A-Za-z0-9_]+\"" _explicit_calls "${_descriptor_text}")
    IF(_explicit_calls)
        FOREACH(_call ${_explicit_calls})
            STRING(REGEX REPLACE ".*\"([A-Za-z0-9_]+)\"$" "\\1" _name "${_call}")
            LIST(APPEND _candidates "${_name}")
        ENDFOREACH()
    ELSE()
        STRING(REGEX MATCHALL "\"[A-Za-z0-9_]+\"" _quoted_tokens "${_descriptor_text}")
        FOREACH(_token ${_quoted_tokens})
            STRING(REPLACE "\"" "" _name "${_token}")
            LIST(APPEND _candidates "${_name}")
        ENDFOREACH()
    ENDIF()
    LIST(REMOVE_DUPLICATES _candidates)
    SET(_row_count 0)
    FOREACH(_name ${_candidates})
        IF(EXISTS "${PROJECT_SOURCE_DIR}/modules/${_module}/${subfolder}/${_name}.das")
            ADD_MODULE_DAS(${category} ${subfolder} ${_name})
            MATH(EXPR _row_count "${_row_count}+1")
        ENDIF()
    ENDFOREACH()
    IF(_row_count EQUAL 0)
        MESSAGE(FATAL_ERROR "ADD_MODULE_DAS_FROM_DESCRIPTOR: no ${category} name in ${_descriptor} matches ${PROJECT_SOURCE_DIR}/modules/${_module}/${subfolder}/*.das")
    ENDIF()
    MESSAGE(STATUS "${_module}: ${_row_count} ${category}/${subfolder} resolver rows derived from .das_module")
ENDFUNCTION()


FOREACH(_module ${_modules})
    # Skip daspkg-installed modules that build themselves (standalone CMake)
    IF(NOT EXISTS "${PROJECT_SOURCE_DIR}/modules/${_module}/.daspkg_standalone")
        INCLUDE(modules/${_module}/CMakeLists.txt OPTIONAL)
    ENDIF()
ENDFOREACH()

# Clean stale .shared_module files. When a module is disabled, its .shared_module
# from a previous build may remain and cause crashes at startup (the dynamic module
# loader tries to load them even though the module code is no longer linked).
#
# Skip this entirely under EMSCRIPTEN. The wasm build has no native dynamic
# loading (das_is_dll_build() is false; it's a static monolith), so a leftover
# native .shared_module can never be loaded there — the crash this guards against
# can't happen. More importantly, configuring the web build against the shared
# source tree builds modules like dasGlfw/dasOpenGL as their STATIC variant
# (target libDasModule*, not dasModule*), so this loop would otherwise treat the
# desktop-built host .shared_module as "stale" and DELETE it — destroying exactly
# the host artifacts a wasm cross-compile (daspkg release wasm) needs. A later
# desktop configure still cleans genuinely-disabled modules.
IF(NOT EMSCRIPTEN)
    FOREACH(_module ${_modules})
        # Standalone (daspkg / nested-repo) modules build their own .shared_module
        # out-of-tree; those basenames are never targets here, so the stale test
        # below would delete a perfectly live artifact on every reconfigure.
        IF(EXISTS "${PROJECT_SOURCE_DIR}/modules/${_module}/.daspkg_standalone")
            CONTINUE()
        ENDIF()
        FILE(GLOB_RECURSE _mod_shared_modules "${PROJECT_SOURCE_DIR}/modules/${_module}/*.shared_module")
        FOREACH(_sm ${_mod_shared_modules})
            GET_FILENAME_COMPONENT(_sm_name "${_sm}" NAME_WE)
            IF(NOT TARGET ${_sm_name})
                MESSAGE(STATUS "Removing stale ${_sm}")
                FILE(REMOVE "${_sm}")
            ENDIF()
        ENDFOREACH()
    ENDFOREACH()
ENDIF()

FOREACH(_example ${DAS_ALL_EXAMPLES})
    MESSAGE("adding to ${_example} ${DAS_MODULES_LIBS}")
    TARGET_LINK_LIBRARIES(${_example} ${DAS_MODULES_LIBS})
    ADD_DEPENDENCIES(${_example} ${DAS_MODULES_LIBS})
ENDFOREACH()

# A daslang built with -fsanitize=* JIT-links its artifacts against runtime libraries that
# reference the sanitizer runtime: the link cmd takes the flag, and runs through the compiler
# that built daslang - c++ is g++ on Ubuntu, whose asan/tsan runtime the clang-built binary cannot load.
SET(DAS_JIT_LINKER_STRING "")
IF(DAS_USE_SANITIZER STREQUAL "address" OR DAS_USE_SANITIZER STREQUAL "asan")
    SET(DAS_JIT_LINKER_STRING "--jit-linker-string=-fsanitize=address")
ELSEIF(DAS_USE_SANITIZER STREQUAL "undefined" OR DAS_USE_SANITIZER STREQUAL "ubsan")
    SET(DAS_JIT_LINKER_STRING "--jit-linker-string=-fsanitize=undefined")
ELSEIF(DAS_USE_SANITIZER STREQUAL "thread" OR DAS_USE_SANITIZER STREQUAL "tsan")
    SET(DAS_JIT_LINKER_STRING "--jit-linker-string=-fsanitize=thread")
ENDIF()
SET(DAS_JIT_PATH_TO_LINKER "")
IF(DAS_USE_SANITIZER AND NOT DAS_USE_SANITIZER STREQUAL "none")
    SET(DAS_JIT_PATH_TO_LINKER "--jit-path-to-linker=${CMAKE_CXX_COMPILER}")
ENDIF()

# run_examples — runs all .das files registered via ADD_EXAMPLE_RUN.
# Each example is executed with `daslang <file>` and must exit cleanly.
#
# We generate a CMake -P script and run that from ADD_CUSTOM_TARGET so
# that program stdout is captured by execute_process() instead of being
# piped through MSBuild, which misinterprets lines containing "error:"
# as build errors.
IF(DAS_EXAMPLES_TO_RUN)
    SET(_example_targets)
    FOREACH(_entry ${DAS_EXAMPLES_TO_RUN})
        STRING(REPLACE "|" ";" _pair "${_entry}")
        LIST(GET _pair 0 _das)
        LIST(GET _pair 1 _do_exe)
        STRING(MD5 _path_hash ${_das})
        GET_FILENAME_COMPONENT(_example_name ${_das} NAME)
        SET(_out_path "${_path_hash}_${_example_name}")
        SET(_script "${CMAKE_BINARY_DIR}/run_example_${_path_hash}.cmake")
        # invokable by name (`ninja run_example_hello_z3`); a basename two examples share
        # keeps the second one apart by its path hash
        GET_FILENAME_COMPONENT(_example_stem ${_das} NAME_WE)
        SET(_tname run_example_${_example_stem})
        IF(TARGET ${_tname})
            STRING(SUBSTRING ${_path_hash} 0 8 _short_hash)
            SET(_tname run_example_${_example_stem}_${_short_hash})
        ENDIF()

        FILE(WRITE ${_script} "# Auto-generated by CMakeLists.txt — do not edit\n")
        FILE(APPEND ${_script}
"message(STATUS \"Running ${_das}\")
execute_process(
    COMMAND \"\${DASLANG}\" \"${_das}\"
    WORKING_DIRECTORY \"\${WORKDIR}\"
    RESULT_VARIABLE _rc OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
if(_rc)
    message(\"\${_out}\${_err}\")
    message(FATAL_ERROR \"${_das} failed (exit \${_rc})\")
endif()
")
        IF(_do_exe)
            SET(_exe_jit_args "")
            IF(DAS_JIT_LINKER_STRING)
                SET(_exe_jit_args " -- \"${DAS_JIT_LINKER_STRING}\" \"${DAS_JIT_PATH_TO_LINKER}\"")
            ENDIF()
            FILE(APPEND ${_script}
"message(STATUS \"Compiling to \${EXEDIR}/${_out_path}\")
execute_process(
    COMMAND \"\${DASLANG}\" -exe \"${_das}\" -output \"\${EXEDIR}/${_out_path}.exe\"${_exe_jit_args}
    WORKING_DIRECTORY \"\${WORKDIR}\"
    RESULT_VARIABLE _rc OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
if(_rc)
    message(\"\${_out}\${_err}\")
    message(FATAL_ERROR \"Compiling ${_das} failed (exit \${_rc})\")
endif()
execute_process(
    COMMAND \"\${EXEDIR}/${_out_path}.exe\"
    WORKING_DIRECTORY \"\${WORKDIR}\"
    RESULT_VARIABLE _rc OUTPUT_VARIABLE _out ERROR_VARIABLE _err)
if(_rc)
    message(\"\${_out}\${_err}\")
    message(FATAL_ERROR \"Running compiled ${_out_path}.exe failed (exit \${_rc})\")
endif()
")
        ENDIF()

        add_das_target(${_tname}
            COMMAND ${CMAKE_COMMAND}
                -DDASLANG=$<TARGET_FILE:daslang>
                -DEXEDIR=$<TARGET_FILE_DIR:daslang>
                -DWORKDIR=${PROJECT_SOURCE_DIR}
                -P ${_script}
            DEPENDS daslang
            WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
            COMMENT "Example: ${_example_name}"
        )
        LIST(APPEND _example_targets ${_tname})
    ENDFOREACH()
    ADD_CUSTOM_TARGET(run_examples COMMENT "Running headless module examples")
    ADD_DEPENDENCIES(run_examples ${_example_targets})
ENDIF()

ADD_CUSTOM_COMMAND(
    DEPENDS ${DAS_MODULES_NEED_INC}.temp
    OUTPUT ${DAS_MODULES_NEED_INC}
    VERBATIM
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${DAS_MODULES_NEED_INC}.temp  ${DAS_MODULES_NEED_INC}
)

ADD_CUSTOM_COMMAND(
    DEPENDS ${DAS_MODULES_RESOLVE_INC}.temp
    OUTPUT ${DAS_MODULES_RESOLVE_INC}
    VERBATIM
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${DAS_MODULES_RESOLVE_INC}.temp  ${DAS_MODULES_RESOLVE_INC}
)

ADD_CUSTOM_COMMAND(
    DEPENDS ${DAS_MODULES_DECLARE_INC}.temp
    OUTPUT ${DAS_MODULES_DECLARE_INC}
    VERBATIM
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${DAS_MODULES_DECLARE_INC}.temp  ${DAS_MODULES_DECLARE_INC}
)

ADD_CUSTOM_COMMAND(
    DEPENDS ${DAS_MODULES_PULL_INC}.temp
    OUTPUT ${DAS_MODULES_PULL_INC}
    VERBATIM
    COMMAND ${CMAKE_COMMAND} -E copy_if_different ${DAS_MODULES_PULL_INC}.temp  ${DAS_MODULES_PULL_INC}
)

ADD_CUSTOM_TARGET(need_and_resolve ALL DEPENDS ${DAS_MODULES_NEED_INC} ${DAS_MODULES_RESOLVE_INC} ${DAS_MODULES_DECLARE_INC} ${DAS_MODULES_PULL_INC})

# libUriParser

SET(URIPARSER_SRCS
3rdparty/uriparser/src/UriCommon.c
3rdparty/uriparser/src/UriCompare.c
3rdparty/uriparser/src/UriEscape.c
3rdparty/uriparser/src/UriFile.c
3rdparty/uriparser/src/UriIp4.c
3rdparty/uriparser/src/UriIp4Base.c
3rdparty/uriparser/src/UriNormalize.c
3rdparty/uriparser/src/UriNormalizeBase.c
3rdparty/uriparser/src/UriParse.c
3rdparty/uriparser/src/UriParseBase.c
3rdparty/uriparser/src/UriQuery.c
3rdparty/uriparser/src/UriRecompose.c
3rdparty/uriparser/src/UriResolve.c
3rdparty/uriparser/src/UriShorten.c
3rdparty/uriparser/src/UriMemory.c
)

ADD_LIBRARY(libUriParser STATIC ${URIPARSER_SRCS})
ADD_LIBRARY(libUriParserDyn OBJECT ${URIPARSER_SRCS})
SETUP_CPP11(libUriParser)
SET_TARGET_PROPERTIES(libUriParserDyn PROPERTIES POSITION_INDEPENDENT_CODE ON)
target_compile_definitions(libUriParser PUBLIC URIPARSER_BUILD_CHAR)
target_compile_definitions(libUriParser PUBLIC URI_STATIC_BUILD)
target_include_directories(libUriParser PUBLIC
  $<BUILD_INTERFACE:${PROJECT_SOURCE_DIR}/3rdparty/uriparser/include>
  $<INSTALL_INTERFACE:include>
)
target_compile_definitions(libUriParserDyn PUBLIC URIPARSER_BUILD_CHAR)
target_compile_definitions(libUriParserDyn PUBLIC URI_STATIC_BUILD)
target_include_directories(libUriParserDyn PUBLIC
  $<BUILD_INTERFACE:${PROJECT_SOURCE_DIR}/3rdparty/uriparser/include>
  $<INSTALL_INTERFACE:include>
)
# libDaScript

FLEX(src/parser/ds_lexer.lpp)
FLEX(src/parser/ds2_lexer.lpp)
BISON(src/parser/ds_parser.ypp)
BISON(src/parser/ds2_parser.ypp)

SET(PARSER_GENERATED_SRC
# 1st parser
src/parser/ds_parser.hpp
src/parser/ds_parser.cpp
src/parser/ds_lexer.cpp
src/parser/lex.yy.h
# 2nd parser
src/parser/ds2_parser.hpp
src/parser/ds2_parser.cpp
src/parser/ds2_lexer.cpp
src/parser/lex2.yy.h
)

# Funnel the bison/flex generation through ONE custom target. libDaScript
# AND libDaScriptDyn both list PARSER_GENERATED_SRC, so with MSBuild's per-
# vcxproj parallelism each library independently triggers the custom commands
# and they race on the shared output files (ds_parser.hpp / ds_lexer.cpp /
# ds2_*) -- "Device or resource busy" from bison and C1083 "Permission
# denied" from cl on the same file. A single parser_generated target both
# libraries depend on serialises the generation once before either library
# compiles, while the libraries themselves still compile in parallel.
add_custom_target(parser_generated DEPENDS ${PARSER_GENERATED_SRC})

SET(PARSER_SRC
src/parser/ds_parser.ypp
src/parser/ds_lexer.lpp
src/parser/ds2_parser.ypp
src/parser/ds2_lexer.lpp
src/parser/parser_state.h
src/parser/parser_impl.cpp
src/parser/parser_impl.h
)
list(SORT PARSER_SRC)
SOURCE_GROUP_FILES("parser" PARSER_SRC)
SOURCE_GROUP_FILES("parser/generated" PARSER_GENERATED_SRC)

IF(MSVC)
    # flex/bison output is not ours to clean: no PCH (/Y-) and no warnings (/W0)
    FOREACH(file ${PARSER_GENERATED_SRC})
        SET_SOURCE_FILES_PROPERTIES(${file} PROPERTIES COMPILE_FLAGS "/Y- /W0" )
    ENDFOREACH()
ELSE()
    FOREACH(file ${PARSER_GENERATED_SRC})
        SET_SOURCE_FILES_PROPERTIES(${file} PROPERTIES COMPILE_FLAGS "-w" )
    ENDFOREACH()
ENDIF()

SET(VECMATH_SRC
include/vecmath/dag_vecMath.h
include/vecmath/dag_vecMathDecl.h
include/vecmath/dag_vecMath_acos.h
include/vecmath/dag_vecMath_common.h
include/vecmath/dag_vecMath_const.h
include/vecmath/dag_vecMath_double.h
include/vecmath/dag_vecMath_fc16.h
include/vecmath/dag_vecMath_ieee.h
include/vecmath/dag_vecMath_neon.h
include/vecmath/dag_vecMath_pc_sse.h
include/vecmath/dag_vecMath_scalar.h
include/vecmath/dag_vecMath_trig.h
include/vecmath/dag_vecMath_wasm.h
)
list(SORT VECMATH_SRC)
SOURCE_GROUP_FILES("vecmath" VECMATH_SRC)

SET(AST_SRC
src/ast/ast.cpp
src/ast/ast_dispatch.cpp
src/ast/ast_const_visitor.cpp
src/ast/ast_interop.cpp
src/ast/ast_tls.cpp
src/ast/ast_typedecl.cpp
src/ast/ast_module.cpp
src/ast/ast_hot_reload.cpp
src/ast/ast_print.cpp
src/ast/ast_program.cpp
src/ast/ast_gc_collect.cpp
src/ast/ast_annotations.cpp
src/ast/ast_debug_info_helper.cpp
src/ast/ast_handle.cpp
include/daScript/ast/compilation_errors.h
include/daScript/ast/ast_typedecl.h
include/daScript/ast/ast_typefactory.h
include/daScript/ast/ast.h
include/daScript/ast/ast_hot_reload.h
include/daScript/ast/ast_expressions.h
include/daScript/ast/ast_file_access.h
include/daScript/ast/ast_visitor.h
include/daScript/ast/ast_const_visitor.h
include/daScript/ast/ast_generate.h
include/daScript/ast/ast_interop.h
include/daScript/ast/ast_handle.h
include/daScript/ast/ast_policy_types.h
)
list(SORT AST_SRC)
SOURCE_GROUP_FILES("ast" AST_SRC)

SET(BUILTIN_SRC

src/builtin/module_builtin.h
src/builtin/module_builtin.cpp
src/builtin/module_builtin_misc_types.cpp
src/builtin/module_builtin_runtime.cpp
src/builtin/module_builtin_runtime_sort.cpp
src/builtin/module_builtin_runtime_lockcheck.cpp
src/builtin/module_builtin_vector.cpp
src/builtin/module_builtin_vector_ctor.cpp
src/builtin/module_builtin_array.cpp
src/builtin/module_builtin_math.cpp
src/builtin/module_builtin_math_strict.cpp
src/builtin/module_builtin_string.cpp
src/builtin/module_builtin_rtti.h
src/builtin/module_builtin_rtti.cpp
src/builtin/module_builtin_ast.h
src/builtin/module_builtin_uriparser.h
src/builtin/module_builtin_uriparser.cpp
src/builtin/jit_runtime.cpp
src/builtin/module_jit.cpp
src/builtin/module_builtin_fio.cpp
src/builtin/module_builtin_dasbind.cpp
src/builtin/module_builtin_debugger.cpp
src/builtin/module_builtin_jobque.cpp
)
list(SORT BUILTIN_SRC)
SOURCE_GROUP_FILES("module builtin" BUILTIN_SRC)
IF((DAS_USE_SANITIZER STREQUAL "undefined" OR DAS_USE_SANITIZER STREQUAL "ubsan") AND CMAKE_CXX_COMPILER_ID MATCHES "Clang")
    SET_PROPERTY(SOURCE src/builtin/module_builtin_dasbind.cpp
        APPEND_STRING PROPERTY COMPILE_FLAGS " -fno-sanitize=function")
ENDIF()

SET(MISC_SRC
include/daScript/misc/enums.h
include/daScript/misc/hal.h
include/daScript/misc/fpe.h
include/daScript/misc/platform.h
include/daScript/misc/vectypes.h
include/daScript/misc/arraytype.h
include/daScript/misc/basic_type.h
include/daScript/misc/rangetype.h
include/daScript/misc/float2string.h
include/daScript/misc/string_writer.h
include/daScript/misc/type_name.h
include/daScript/misc/memory_model.h
include/daScript/misc/wyhash.h
include/daScript/misc/anyhash.h
include/daScript/misc/safebox.h
include/daScript/misc/smart_ptr.h
include/daScript/misc/free_list.h
include/daScript/misc/sysos.h
include/daScript/misc/callable.h
include/daScript/misc/instance_debugger.h
include/daScript/misc/gc_node.h
include/daScript/misc/thin_vector.h
include/daScript/misc/job_que.h
include/daScript/misc/handle_registry.h
include/daScript/misc/uric.h
include/daScript/misc/lexer_alloc_track.h
include/daScript/misc/env_cfg.h
include/daScript/misc/dep_recorder.h
include/daScript/misc/jobserver.h
src/misc/env_cfg.cpp
src/misc/das_common.cpp
src/misc/gc_node.cpp
src/misc/globals.cpp
src/misc/hal.cpp
src/misc/sysos.cpp
src/misc/string_writer.cpp
src/misc/luau_float2string.cpp
src/misc/memory_model.cpp
src/misc/job_que.cpp
src/misc/jobserver.cpp
src/misc/handle_registry.cpp
src/misc/free_list.cpp
src/misc/alloc_tracker.cpp
src/misc/alloc_tracker_fast_stack.cpp
src/misc/lexer_alloc_track.cpp
src/misc/uric.cpp
src/misc/format.cpp
)
list(SORT MISC_SRC)
SOURCE_GROUP_FILES("misc" MISC_SRC)

SET(SIMULATE_FUSION_SRC
src/simulate/simulate_fusion.cpp
src/simulate/simulate_fusion_op1.cpp
src/simulate/simulate_fusion_op1_return.cpp
src/simulate/simulate_fusion_ptrfdr.cpp
src/simulate/simulate_fusion_op2.cpp
src/simulate/simulate_fusion_op2_set.cpp
src/simulate/simulate_fusion_op2_bool.cpp
src/simulate/simulate_fusion_op2_bin.cpp
src/simulate/simulate_fusion_op2_vec.cpp
src/simulate/simulate_fusion_op2_set_vec.cpp
src/simulate/simulate_fusion_op2_bool_vec.cpp
src/simulate/simulate_fusion_op2_bin_vec.cpp
src/simulate/simulate_fusion_op2_scalar_vec.cpp
src/simulate/simulate_fusion_at.cpp
src/simulate/simulate_fusion_at_array.cpp
src/simulate/simulate_fusion_ptr_at.cpp
src/simulate/simulate_fusion_widen.cpp
src/simulate/simulate_fusion_tableindex.cpp
src/simulate/simulate_fusion_tablewithhash.cpp
src/simulate/simulate_fusion_misc_copy.cpp
src/simulate/simulate_fusion_call1.cpp
src/simulate/simulate_fusion_call2.cpp
src/simulate/simulate_fusion_if.cpp
)
list(SORT SIMULATE_FUSION_SRC)
SOURCE_GROUP_FILES("fusion" SIMULATE_FUSION_SRC)

SET(SIMULATE_SRC
src/hal/performance_time.cpp
include/daScript/misc/performance_time.h
src/hal/debug_break.cpp
src/hal/crash_handler.cpp
src/hal/project_specific.cpp
src/hal/project_specific_file_info.cpp
src/hal/project_specific_crash_handler.cpp
src/hal/wasm_thread_malloc.cpp
include/daScript/misc/crash_handler.h
include/daScript/misc/network.h
src/simulate/hash.cpp
src/simulate/debug_info.cpp
src/simulate/debug_info_fs.cpp
src/simulate/runtime_string.cpp
src/simulate/escape_string.cpp
src/simulate/runtime_iterator.cpp
src/simulate/runtime_array.cpp
src/simulate/runtime_table.cpp
src/simulate/runtime_profile.cpp
src/simulate/standalone_ctx_utils.cpp
src/simulate/cpu_supports.cpp
src/simulate/fused_math.cpp
src/simulate/fused_math_kernels.cpp
src/simulate/strict_math.cpp
src/simulate/strict_math_matrix.cpp
src/simulate/simulate_exceptions.cpp
src/simulate/simulate_gc.cpp
src/simulate/simulate_gc_pod.cpp
src/simulate/builtin_array_ops.cpp
src/simulate/builtin_runtime_ops.cpp
src/simulate/aot_library.cpp
src/simulate/simulate_tracking.cpp
src/simulate/simulate_node_base.cpp
src/simulate/simulate_fn_hash.cpp
src/simulate/simulate_instrument.cpp
include/daScript/simulate/cast.h
include/daScript/simulate/annotation_arguments.h
src/simulate/annotation_arguments.cpp
include/daScript/simulate/code_of_policies.h
include/daScript/simulate/hash.h
include/daScript/simulate/heap.h
src/simulate/heap.cpp
include/daScript/simulate/debug_info.h
include/daScript/simulate/interop.h
include/daScript/simulate/runtime_string.h
include/daScript/simulate/runtime_string_delete.h
include/daScript/simulate/runtime_iterator.h
include/daScript/simulate/for_loop_hooks.h
include/daScript/simulate/runtime_array.h
include/daScript/simulate/runtime_table.h
include/daScript/simulate/runtime_table_nodes.h
include/daScript/simulate/runtime_range.h
include/daScript/simulate/runtime_profile.h
include/daScript/simulate/runtime_matrices.h
include/daScript/simulate/simulate.h
include/daScript/simulate/simulate_fusion_hooks.h
include/daScript/simulate/simulate_nodes.h
include/daScript/simulate/simulate_visit.h
include/daScript/simulate/simulate_visit_op.h
include/daScript/simulate/simulate_visit_op_undef.h
include/daScript/simulate/sim_policy.h
include/daScript/simulate/name_lookup.h
src/simulate/name_lookup.cpp
src/simulate/data_walker.cpp
include/daScript/simulate/data_walker.h
src/simulate/debug_print.cpp
src/simulate/json_print.cpp
src/runtime/context.cpp
src/simulate/json_scan.cpp
include/daScript/simulate/debug_print.h
include/daScript/simulate/for_each.h
include/daScript/simulate/bind_enum.h
include/daScript/simulate/bin_serializer.h
src/simulate/bin_serializer.cpp
include/daScript/simulate/aot.h
include/daScript/simulate/aot_library.h
include/daScript/simulate/aot_builtin.h
include/daScript/simulate/aot_builtin_math.h
include/daScript/simulate/aot_builtin_matrix.h
include/daScript/simulate/aot_builtin_time.h
include/daScript/simulate/aot_builtin_string.h
include/daScript/simulate/aot_builtin_fio.h
include/daScript/simulate/aot_builtin_rtti.h
include/daScript/simulate/aot_builtin_ast.h
include/daScript/simulate/aot_builtin_debugger.h
include/daScript/simulate/aot_builtin_jobque.h
include/daScript/simulate/aot_builtin_dasbind.h
include/daScript/simulate/aot_builtin_uriparser.h
include/daScript/simulate/aot_builtin_jit.h
include/daScript/simulate/fs_file_info.h
)


# MSVC first so clang-cl (CXX_COMPILER_ID==Clang but MSVC driver) takes /EHsc, not -fexceptions
if(MSVC)
  set_source_files_properties(src/builtin/module_builtin_ast_serialize.cpp PROPERTIES
    COMPILE_FLAGS "/EHsc"
  )
elseif(CMAKE_CXX_COMPILER_ID MATCHES "GNU|Clang")
  set_source_files_properties(src/builtin/module_builtin_ast_serialize.cpp PROPERTIES
    COMPILE_FLAGS "-fexceptions"
  )
endif()

# include/daScript/simulate/ARCHITECTURE_STRICT_MATH.md#strict-source-flags
IF("${CMAKE_CXX_COMPILER_ID}" MATCHES "Clang" AND MSVC)
  set(DAS_STRICT_MATH_FLAGS "/clang:-fno-fast-math;/clang:-ffp-contract=off")
ELSEIF(NOT MSVC)
  set(DAS_STRICT_MATH_FLAGS "-fno-fast-math;-ffp-contract=off")
ELSEIF(CMAKE_SIZEOF_VOID_P EQUAL 4)
  set(DAS_STRICT_MATH_FLAGS "/arch:SSE2")
ENDIF()
IF(NOT MSVC AND NOT EMSCRIPTEN AND CMAKE_SIZEOF_VOID_P EQUAL 4 AND CMAKE_SYSTEM_PROCESSOR MATCHES "86")
  list(APPEND DAS_STRICT_MATH_FLAGS -msse2 -mfpmath=sse)
ENDIF()
set_source_files_properties(src/simulate/strict_math.cpp src/simulate/strict_math_matrix.cpp
  PROPERTIES COMPILE_OPTIONS "${DAS_STRICT_MATH_FLAGS}")

IF(NOT MSVC)
  # fmt's vendored format-inl.h noreturn helper: GCC needs -Wno-error, clang -Wno-invalid-noreturn
  IF("${CMAKE_CXX_COMPILER_ID}" STREQUAL "GNU")
    set_source_files_properties(src/misc/format.cpp PROPERTIES COMPILE_FLAGS "-Wno-error")
  ELSE()
    set_source_files_properties(src/misc/format.cpp PROPERTIES COMPILE_FLAGS "-Wno-invalid-noreturn")
  ENDIF()
ENDIF()

list(SORT SIMULATE_SRC)
SOURCE_GROUP_FILES("simulate" SIMULATE_SRC)

SET(DAGOR_NOISE_SRC
include/dag_noise/dag_uint_noise.h
)
SOURCE_GROUP_FILES("dag_noise" DAGOR_NOISE_SRC)

SET(DAS_HASH_MAP_SRC
include/das_hash_map/das_dense_map.h
include/das_hash_map/das_hash_map.h
)
SOURCE_GROUP_FILES("das_hash_map" DAS_HASH_MAP_SRC)

SET(FAST_FLOAT_SRC
)

SET(MAIN_SRC
include/daScript/daScript.h
include/daScript/daScriptC.h
include/daScript/daScriptModule.h
include/daScript/das_config.h
include/daScript/daslang_driver.h
include/daScript/das_project_specific.h
)
SOURCE_GROUP_FILES("main" MAIN_SRC)

file(GLOB DAS_LIB_SRC
"daslib/*.das"
)
list(SORT DAS_LIB_SRC)
SOURCE_GROUP_FILES("daslib" DSA_LIB_SRC)
list(SORT DAS_LIB_SRC)

# libDaScriptNano - the minimal runtime. Added BEFORE the include_directories
# below on purpose: nano picks its own header search order, and inheriting this
# directory's would put the full include/ ahead of the headers nano shadows.
add_subdirectory(nano)

include_directories(include)
include_directories(SYSTEM 3rdparty/fmt/include)

MACRO(SETUP_LIBDASCRIPT library shared_lib full_setup sources exports_def)
    IF(${shared_lib})
        SETUP_DAS_SHARED_LIBRARY(${library} ${${sources}})
        TARGET_COMPILE_DEFINITIONS(${library} PRIVATE ${exports_def}=1 DAS_MOD_EXPORTS=1)
    ELSE()
        ADD_DAS_STATIC_LIBRARY(${library} ${${sources}})
    ENDIF()
    TARGET_COMPILE_DEFINITIONS(${library} PUBLIC DAS_ENABLE_DYN_INCLUDES=1)
    ADD_DEPENDENCIES(${library} need_and_resolve)
    ADD_TARGET_PROJECT_XXD_DEPENDS(${library} libDaScript)
    target_include_directories(${library} PRIVATE
            ${DAS_SMMALLOC_DIR}
            ${CMAKE_CURRENT_SOURCE_DIR}/3rdparty/uriparser/include
            ${CMAKE_CURRENT_SOURCE_DIR}/include
    )
    target_include_directories(${library} SYSTEM PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/3rdparty/fast_float/include)
    IF(${full_setup})
        IF(${shared_lib})
            target_link_libraries(${library} libUriParserDyn)
        ELSE()
            target_link_libraries(${library} libUriParser)
        ENDIF()
        #target_link_libraries(${library} fmt::fmt)
        IF(LINUX_UUID)
            target_link_libraries(${library} uuid)
        ENDIF()
        IF(UNIX AND NOT APPLE)
            TARGET_LINK_LIBRARIES(${library} ${CMAKE_DL_LIBS})
        ENDIF()
        IF(HAIKU)
            TARGET_LINK_LIBRARIES(${library} network uuid)
        ENDIF()
        IF(WIN32)
            # System libs that source files reference via `#pragma comment(lib,...)`.
            # MSVC honors those pragmas, but clang-mingw + ld.lld does not always
            # pick up the .drectve defaultlib directives — list them explicitly so
            # every Windows toolchain links the same set. Harmless on MSVC (each
            # lib gets added once regardless of how it was requested).
            target_link_libraries(${library} dbghelp ws2_32 mswsock advapi32 rpcrt4)
        ENDIF()
    ENDIF()
    SETUP_CPP11(${library})
    DAS_APPLY_STRICT_WARNINGS(${library})
    target_compile_features(${library} PUBLIC cxx_std_17)
    #target_precompile_headers(${library} PUBLIC include/daScript/misc/platform.h)

    # Static modules generated include.
    target_include_directories(${library} PUBLIC
        $<BUILD_INTERFACE:${NEED_MODULES_PATH}>
        $<INSTALL_INTERFACE:include>
    )
ENDMACRO()

SET(LIBDASCRIPT_RUNTIME_SRC
    ${VECMATH_SRC} ${AST_SRC} ${SIMULATE_SRC} ${BUILTIN_SRC}
    ${MISC_SRC} ${MAIN_SRC}
    ${DAGOR_NOISE_SRC} ${DAS_HASH_MAP_SRC} ${FAST_FLOAT_SRC}
)

SET(LIBDASCRIPT_COMPILER_SRC
    ${SIMULATE_FUSION_SRC}
    ${PARSER_GENERATED_SRC}
    ${PARSER_SRC}
    src/ast/ast_parse.cpp
    src/ast/ast_get_file_access.cpp
    src/ast/ast_simulate.cpp
    src/ast/ast_link.cpp
    src/simulate/simulate.cpp
    src/simulate/simulate_try_catch.cpp
    src/simulate/simulate_visit.cpp
    src/simulate/simulate_container_nodes.cpp
    src/simulate/simulate_print.cpp
    src/ast/ast_compile_modules.cpp
    src/ast/ast_optimize.cpp
    src/ast/ast_const_folding.cpp
    src/ast/ast_effects.cpp
    src/ast/ast_block_folding.cpp
    src/ast/ast_bound_check_elision.cpp
    src/ast/ast_unused.cpp
    src/ast/ast_lint.cpp
    src/ast/dyn_modules.cpp
    src/misc/daScriptC.cpp
    src/misc/daslang_driver.cpp
    src/builtin/modules.cpp
    src/ast/ast_infer_type.cpp
    src/ast/ast_infer_type_report.cpp
    src/ast/ast_infer_type_function.cpp
    src/ast/ast_infer_type_helper.cpp
    src/ast/ast_infer_type_op.cpp
    src/ast/ast_infer_type_make.cpp
    src/ast/ast_derive_alias.cpp
    src/ast/ast_gc_report.cpp
    src/ast/ast_generate.cpp
    src/ast/ast_inscope_pod.cpp
    src/ast/ast_escape_analysis.cpp
    src/ast/ast_cfg.cpp
    src/ast/ast_dse.cpp
    src/ast/ast_sink.cpp
    src/ast/ast_cse.cpp
    src/ast/ast_devirtualize.cpp
    src/ast/ast_inline.cpp
    src/ast/ast_generate_typed.cpp

    src/builtin/module_builtin_ast.cpp
    src/builtin/module_builtin_ast_flags.cpp
    src/builtin/module_builtin_ast_annotations.cpp
    src/builtin/module_builtin_ast_annotations_1.cpp
    src/builtin/module_builtin_ast_annotations_2.cpp
    src/builtin/module_builtin_ast_annotations_3.cpp
    src/builtin/module_builtin_ast_adapters.cpp
    src/simulate/fs_file_info.cpp
    src/ast/ast_visitor.cpp
    src/ast/ast_match.cpp
    src/ast/ast_same.cpp
    src/ast/ast_file_access.cpp
    src/ast/ast_logic_annotation.cpp
    src/builtin/module_builtin_ast_serialize.cpp
    src/builtin/ast_serialize_coder.cpp
    src/ast/ast_allocate_stack.cpp
    src/ast/ast_export.cpp
    src/misc/dep_recorder.cpp
    src/misc/network.cpp
    src/builtin/module_builtin_network.cpp
)

# Eventually libDaScript_runtime will contain only minimal subset of sources
# required to run standalone executable.
#
# Note: Now it contains everything except fusion.
SETUP_LIBDASCRIPT(libDaScript_runtime OFF ON LIBDASCRIPT_RUNTIME_SRC DAS_EXPORTS)
SETUP_LIBDASCRIPT(libDaScriptDyn_runtime ON ON LIBDASCRIPT_RUNTIME_SRC DAS_EXPORTS)

SETUP_LIBDASCRIPT(libDaScript OFF OFF LIBDASCRIPT_COMPILER_SRC DAS_CC_EXPORTS)
SETUP_LIBDASCRIPT(libDaScriptDyn ON OFF LIBDASCRIPT_COMPILER_SRC DAS_CC_EXPORTS)

# Make both compiler libraries wait for the single parser_generated target so
# the bison/flex custom commands run exactly once per build (see definition
# above PARSER_GENERATED_SRC). Without this both vcxprojs race over the
# shared ds_parser.hpp / ds_lexer.cpp / ds2_* outputs under MSBuild's
# per-project parallelism, intermittently failing with "Device or resource
# busy" (bison can't open the .hpp the other proc is writing) and C1083
# "Permission denied" (cl can't open the .cpp bison's still writing).
add_dependencies(libDaScript parser_generated)
add_dependencies(libDaScriptDyn parser_generated)

# Heap leak tracking: permanently enabled in RelWithDebInfo only.
# DAS_FREE_LIST=0 forces the reuse cache off so every aligned allocation reaches
# the tracker and free_list.cpp's global operator new/delete overrides stay inert
# (no double-override).
target_compile_definitions(libDaScript_runtime    PUBLIC
    $<$<CONFIG:RelWithDebInfo>:DAS_TRACK_ALLOC=1>
    $<$<CONFIG:RelWithDebInfo>:DAS_FREE_LIST=0>
    $<$<CONFIG:RelWithDebInfo>:DAS_DONT_REPORT_LEXER_LEAKS=1>)
target_compile_definitions(libDaScriptDyn_runtime PUBLIC
    $<$<CONFIG:RelWithDebInfo>:DAS_TRACK_ALLOC=1>
    $<$<CONFIG:RelWithDebInfo>:DAS_FREE_LIST=0>
    $<$<CONFIG:RelWithDebInfo>:DAS_DONT_REPORT_LEXER_LEAKS=1>)
# Global new/delete override: covers STL/raw new/smart_ptr refcount blocks.
# On Windows each module resolves operator new per-CRT, so the override TU must
# be compiled into every binary that wants its own code covered. Uses std::malloc
# internally for cross-CRT compatibility; orphan frees (cross-module) are counted
# at track_free_hook for diagnostics. The TU is #if DAS_TRACK_ALLOC-gated, so it
# compiles empty in Release/Debug.
target_sources(libDaScript_runtime    PRIVATE src/misc/alloc_tracker_overrides.cpp)
target_sources(libDaScriptDyn_runtime PRIVATE src/misc/alloc_tracker_overrides.cpp)
# The compiler lib is a separate binary (own CRT new/delete on Windows). Without
# its own copy of the override, parser/infer/ast allocations escape the tracker
# and read as cross-module orphan frees (false leaks in the RelWithDebInfo report).
target_sources(libDaScript    PRIVATE src/misc/alloc_tracker_overrides.cpp)
target_sources(libDaScriptDyn PRIVATE src/misc/alloc_tracker_overrides.cpp)

target_link_libraries(libDaScript libDaScript_runtime)
target_link_libraries(libDaScriptDyn libDaScriptDyn_runtime)

set(AotDaslibList
    daslib/ast_boost.das
    daslib/ast_cursor.das
    daslib/functional.das
    daslib/json_boost.das
    daslib/json.das
    daslib/math_boost.das
    daslib/random.das
    daslib/regex_boost.das
    daslib/regex.das
    daslib/shader_lingua_franca.das
    daslib/strings_boost.das
    daslib/strings_convert.das
    daslib/templates_boost.das
    daslib/utf8_utils.das
)

if(NOT ${DAS_AOT_EXAMPLES_DISABLED})

    if(${DAS_TOOLS_DISABLED})
        # error, we need tools to generate aot
        message(FATAL_ERROR "DAS_AOT_EXAMPLES_DISABLED requires DAS_TOOLS_DISABLED to be OFF")
    endif()

    add_custom_target(dasAotStub)
    DAS_AOT_LIB("${AotDaslibList}" AOT_GENERATED_SRC dasAotStub daslang)

    SOURCE_GROUP_FILES("aot stub" AOT_GENERATED_SRC)

    SET(AOT_STUB_SRC
            src/misc/aot_stub.cpp
    )

    # Every generated AOT unit opens the same runtime and AST headers before its own code, and
    # parsing them is most of a typical unit's compile; a precompiled header parses them once
    # per target. The list is the set every unit emits; a module header a unit adds after them
    # (sqlite, pugixml, hv) is parsed by that unit alone. A unit built against a precompiled
    # header cannot be served by sccache, so a target that is in ALL keeps a configured
    # compiler launcher instead (the per-PR lanes hit the cache on those units), while a
    # target built only on request - the nightly test_aot, the bench host - always takes the
    # precompiled header and drops the launcher.
    OPTION(DAS_AOT_PCH_DISABLED "Compile the AOT stub and test_aot units without a precompiled header" OFF)
    SET(DAS_AOT_PCH_HEADERS
        <daScript/misc/platform.h>
        <daScript/simulate/simulate.h>
        <daScript/simulate/aot.h>
        <daScript/simulate/aot_library.h>
        <daScript/simulate/bin_serializer.h>
        <daScript/simulate/runtime_profile.h>
        <daScript/misc/performance_time.h>
        <daScript/simulate/aot_builtin_rtti.h>
        <daScript/ast/ast.h>
        <daScript/ast/ast_handle.h>
        <daScript/simulate/aot_builtin_ast.h>
        <daScript/simulate/aot_builtin_string.h>
        <daScript/simulate/aot_builtin_math.h>
        <daScript/simulate/aot_builtin_fio.h>
        <daScript/simulate/aot_builtin_debugger.h>
        <daScript/simulate/aot_builtin_jobque.h>
    )
    MACRO(DAS_AOT_PCH target)
        get_target_property(_das_aot_pch_on_request ${target} EXCLUDE_FROM_ALL)
        IF(DAS_AOT_PCH_DISABLED)
        ELSEIF(CMAKE_CXX_COMPILER_LAUNCHER AND NOT _das_aot_pch_on_request)
        ELSE()
            target_precompile_headers(${target} PRIVATE ${DAS_AOT_PCH_HEADERS})
            set_target_properties(${target} PROPERTIES C_COMPILER_LAUNCHER "" CXX_COMPILER_LAUNCHER "")
        ENDIF()
    ENDMACRO()

    ADD_DAS_STATIC_LIBRARY(libDaScriptAot ${AOT_GENERATED_SRC} ${AOT_STUB_SRC})
    ADD_DEPENDENCIES(libDaScriptAot dasAotStub libDaScript)
    TARGET_LINK_LIBRARIES(libDaScriptAot PUBLIC libDaScript)
    SETUP_CPP11(libDaScriptAot)
    DAS_AOT_PCH(libDaScriptAot)
endif()

SET(DAS_DASCRIPT_MAIN_SRC
    ${PROJECT_SOURCE_DIR}/utils/daslang/main.cpp
    ${DAS_MODULES_NEED_INC}
    ${DAS_MODULES_DECLARE_INC}
    ${DAS_MODULES_PULL_INC}
    CACHE INTERNAL "DAS_DASCRIPT_MAIN_SRC"
)
SET(DAS_DASCRIPT_HOST_LIBRARY_SRC
    ${PROJECT_SOURCE_DIR}/utils/daslang/host_library.cpp
)

# Tests
if (NOT ${DAS_TESTS_DISABLED})
    # pathTracer links against libDaScriptAot, which is only created when
    # AOT examples are enabled — gate the inclusion accordingly.
    if(NOT ${DAS_AOT_EXAMPLES_DISABLED})
        include(examples/pathTracer/CMakeLists.txt)
        include(examples/dasLLAMA/CMakeLists.txt)
    endif()
    # The probe library tests/dasbind binds through [extern] (lands in lib/).
    add_subdirectory(tests/dasbind)

    if(NOT ${DAS_AOT_EXAMPLES_DISABLED} AND NOT (WIN32 AND CMAKE_SIZEOF_VOID_P EQUAL 4))
        include(tests/aot/CMakeLists.txt)
    endif()
endif()


if (NOT ${DAS_TOOLS_DISABLED})
# Stand alone command line compiler

    SOURCE_GROUP_FILES("main" DAS_DASCRIPT_MAIN_SRC)

    SET(SRC_LIBRARIES Threads::Threads)

    # the main thread's native stack at Linux's 8 MB on Windows too (its default is 1 MB): the JIT'd call chains run
    # on it, and an in-process compiler a module calls on the main thread (NVRTC) recurses deep below them
    MACRO(SETUP_MAIN_THREAD_STACK target_name)
        if (MSVC)
            target_link_options(${target_name} PRIVATE /STACK:8388608)
        elseif (WIN32)
            target_link_options(${target_name} PRIVATE -Wl,--stack,8388608)
        endif()
    ENDMACRO()

    MACRO(SETUP_COMPILER_BINARY target_name library_name modules dyn_modules)
        add_executable(${target_name} ${DAS_DASCRIPT_MAIN_SRC})
        SETUP_MAIN_THREAD_STACK(${target_name})
        TARGET_LINK_LIBRARIES(${target_name} ${library_name} ${SRC_LIBRARIES} ${${modules}})
        ADD_DEPENDENCIES(${target_name} ${library_name} ${${dyn_modules}})
        # Static modules generated include.
        target_include_directories(${target_name} PRIVATE ${NEED_MODULES_PATH})
        SETUP_CPP11(${target_name})
        DAS_APPLY_STRICT_WARNINGS(${target_name})
        SETUP_LTO(${target_name})
    ENDMACRO()

    # Relative RPATH so an installed binary in bin/ finds the shared libs in ../lib.
    MACRO(SETUP_BIN_RPATH target_name)
        if(APPLE)
            SET_TARGET_PROPERTIES(${target_name} PROPERTIES
                INSTALL_RPATH "@loader_path/../lib"
                CMAKE_MACOSX_RPATH ON
            )
        elseif(UNIX)
            SET_TARGET_PROPERTIES(${target_name} PROPERTIES
                INSTALL_RPATH "\$ORIGIN/../lib"
            )
        endif()
    ENDMACRO()

    SETUP_COMPILER_BINARY(daslang_static libDaScript DAS_MODULES_LIBS "")
    add_custom_target(run_fatman
        COMMAND $<TARGET_FILE:daslang_static> examples/fatman/main.das
        DEPENDS daslang_static
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
        COMMENT "Running the fat man")

    # Each binary needs its own copy of the override TU to cover its own code
    # (Windows resolves operator new per-CRT). TU is #if DAS_TRACK_ALLOC-gated.
    target_sources(daslang_static PRIVATE src/misc/alloc_tracker_overrides.cpp)

    # src/misc/ARCHITECTURE_DAS_ROOT.md#root-sidecar
    MACRO(SETUP_HOST_LIBRARY lib_name sources)
        SETUP_DAS_SHARED_LIBRARY(${lib_name} ${${sources}} src/misc/alloc_tracker_overrides.cpp)
        TARGET_LINK_LIBRARIES(${lib_name} libDaScriptDyn ${SRC_LIBRARIES})
        ADD_DEPENDENCIES(${lib_name} libDaScriptDyn ${DAS_DYN_MODULES_LIBS})
        target_include_directories(${lib_name} PRIVATE ${NEED_MODULES_PATH})
        SETUP_CPP11(${lib_name})
        DAS_APPLY_STRICT_WARNINGS(${lib_name})
        if(WIN32)
            SET_TARGET_PROPERTIES(${lib_name} PROPERTIES PREFIX "" IMPORT_PREFIX "")
        elseif(APPLE)
            SET_TARGET_PROPERTIES(${lib_name} PROPERTIES BUILD_RPATH "@loader_path" INSTALL_RPATH "@loader_path")
        else()
            SET_TARGET_PROPERTIES(${lib_name} PROPERTIES BUILD_RPATH "\$ORIGIN" INSTALL_RPATH "\$ORIGIN")
        endif()
        INSTALL(
            TARGETS ${lib_name}
            RUNTIME DESTINATION ${DAS_INSTALL_BINDIR}
            LIBRARY DESTINATION ${DAS_INSTALL_LIBDIR}
        )
    ENDMACRO()
    MACRO(SETUP_STUB_BINARY target_name lib_name)
        add_executable(${target_name} ${PROJECT_SOURCE_DIR}/utils/daslang/stub.cpp)
        SETUP_MAIN_THREAD_STACK(${target_name})
        target_include_directories(${target_name} PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/include)
        TARGET_LINK_LIBRARIES(${target_name} ${SRC_LIBRARIES})
        if(UNIX AND NOT APPLE)
            TARGET_LINK_LIBRARIES(${target_name} ${CMAKE_DL_LIBS})
        endif()
        # the stub links nothing, so nothing would relink it when its library changes - and every
        # DEPENDS daslang build edge reads the stub's mtime; a stamp source regenerated from the
        # library file relinks it on every generator (LINK_DEPENDS is Ninja/Makefile only)
        ADD_DEPENDENCIES(${target_name} ${lib_name})
        set(_stub_stamp ${CMAKE_CURRENT_BINARY_DIR}/${target_name}_relink_stamp.cpp)
        add_custom_command(OUTPUT ${_stub_stamp}
            COMMAND ${CMAKE_COMMAND} -E touch ${_stub_stamp}
            DEPENDS $<TARGET_FILE:${lib_name}>
            COMMENT "Relinking ${target_name} after ${lib_name}")
        target_sources(${target_name} PRIVATE ${_stub_stamp})
        if(EMSCRIPTEN)
            target_sources(${target_name} PRIVATE src/hal/wasm_thread_malloc.cpp)
        endif()
        if(NOT WIN32)
            # the leak tracker's global operator new has to live in the executable to win the
            # symbol lookup; the stub binds it to the runtime's hooks after loading
            target_sources(${target_name} PRIVATE src/misc/alloc_tracker_overrides.cpp)
            target_compile_definitions(${target_name} PRIVATE DAS_STUB=1 $<$<CONFIG:RelWithDebInfo>:DAS_TRACK_ALLOC=1>)
        endif()
        SETUP_CPP11(${target_name})
        DAS_APPLY_STRICT_WARNINGS(${target_name})
        SETUP_LTO(${target_name})
    ENDMACRO()

    SETUP_HOST_LIBRARY(daslang_main DAS_DASCRIPT_HOST_LIBRARY_SRC)
    set(_prebuilt_aot strings_boost json_boost json regex utf8_utils math_bits rtti fio jobque_boost archive algorithm
        functional array_boost)
    set(_prebuilt ${_prebuilt_aot} ast_boost templates_boost macro_boost typemacro_boost match ast_match linq_boost
        regex_boost defer cmp option result contracts class_boost enum_trait ast match_solver templates apply
        static_let constant_expression linq linq_fold network apply_in_context dap debug_eval sort_boost linq_fold_common
        linq_fold_array linq_fold_decs linq_fold_json linq_fold_table linq_fold_sql module_group)
    list(TRANSFORM _prebuilt REPLACE "(.+)" "daslib/\\1.das" OUTPUT_VARIABLE _prebuilt_files)
    list(TRANSFORM _prebuilt_aot REPLACE "(.+)" "daslib/\\1.das" OUTPUT_VARIABLE _prebuilt_aot_files)
    if(DAS_PREBUILT_DASLIB)
        set(_records ${DAS_BOOTSTRAP_DIR}/daslib_records)
        list(TRANSFORM _prebuilt_aot REPLACE "(.+)"
            "${PROJECT_SOURCE_DIR}/daslib/_aot_generated/daslib_prebuilt_\\1.das.cpp"
            OUTPUT_VARIABLE _prebuilt_gen)
        ADD_CUSTOM_TARGET(daslib_prebuilt BYPRODUCTS ${_prebuilt_gen} ${_records}.cpp
            COMMAND ${CMAKE_COMMAND} --build ${DAS_BOOTSTRAP_DIR} --config $<CONFIG> --target daslib_prebuilt)
        if(DAS_PGO)
            ADD_DEPENDENCIES(daslib_prebuilt das_pgo_profile)
        endif()
        ADD_DEPENDENCIES(daslang_main daslib_prebuilt)
        target_sources(daslang_main PRIVATE ${_prebuilt_gen} ${_records}.cpp)
    elseif(DAS_BOOTSTRAP)
        set(_records ${CMAKE_BINARY_DIR}/daslib_records)
        list(TRANSFORM _prebuilt REPLACE "(.+)" "require daslib/\\1 public\n" OUTPUT_VARIABLE _root)
        string(JOIN "" _root "options gen2\n" ${_root})
        file(CONFIGURE OUTPUT ${_records}.das CONTENT "${_root}")
        ADD_CUSTOM_COMMAND(OUTPUT ${_records}.cpp
            DEPENDS daslang_static ${_records}.das ${_prebuilt_files} utils/aot/embed_module_cache.das
            WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
            COMMAND ${CMAKE_COMMAND} -E rm -f ${_records}.dascache
            COMMAND daslang_static -module-cache ${_records}.dascache -compile-only ${_records}.das
            COMMAND daslang_static utils/aot/embed_module_cache.das -- ${_records}.dascache ${_records}.cpp)
        ADD_CUSTOM_TARGET(daslib_prebuilt DEPENDS ${_records}.cpp)
        DAS_AOT_LIB("${_prebuilt_aot_files}" _prebuilt_gen daslib_prebuilt daslang_static)
    endif()
    SETUP_STUB_BINARY(daslang daslang_main)
    # Export daslang target, so it can be found
    # as a target (for example in aot).
    INSTALL(
        TARGETS daslang
        EXPORT DASTargets
        RUNTIME DESTINATION ${DAS_INSTALL_BINDIR}
    )
    set(DAS_COMPLETION_DIR ${PROJECT_SOURCE_DIR}/utils/daslang/completion)
    install(FILES ${DAS_COMPLETION_DIR}/daslang.bash
        DESTINATION ${CMAKE_INSTALL_DATADIR}/bash-completion/completions
        RENAME daslang
    )
    install(FILES ${DAS_COMPLETION_DIR}/_daslang
        DESTINATION ${CMAKE_INSTALL_DATADIR}/zsh/site-functions
    )
    install(FILES ${DAS_COMPLETION_DIR}/daslang.fish
        DESTINATION ${CMAKE_INSTALL_DATADIR}/fish/vendor_completions.d
    )
    install(FILES ${DAS_COMPLETION_DIR}/daslang.ps1
        DESTINATION ${CMAKE_INSTALL_DATADIR}/daslang
    )

    set(DAS_AOT_COMPILER_BACKEND CPP CACHE STRING "daslang_static-aot backend: LLVM or CPP")
    if(DEFINED TEST_AOT_INCLUDE_DIRS AND NOT (DAS_AOT_COMPILER_BACKEND STREQUAL "LLVM" AND DAS_LLVM_DISABLED))
        FILE(GLOB _aot_files RELATIVE ${PROJECT_SOURCE_DIR} CONFIGURE_DEPENDS "${PROJECT_SOURCE_DIR}/daslib/*.das"
            "${PROJECT_SOURCE_DIR}/modules/dasPEG/peg/*.das" "${PROJECT_SOURCE_DIR}/modules/dasPEG/peg/detail/*.das")
        list(FILTER _aot_files EXCLUDE REGEX "daslib/just_in_time[.]das")
        if(NOT DAS_PUGIXML_DISABLED)
            list(APPEND _aot_files modules/dasPUGIXML/daslib/linq_fold_xml.das modules/dasPUGIXML/daslib/PUGIXML_boost.das)
        endif()
        list(APPEND _aot_files dastest/review_gate.das)
        if(NOT DAS_SQLITE_DISABLED)
            list(APPEND _aot_files modules/dasSQLITE/daslib/sqlite_provider.das)
        endif()
        set(DAS_AOT_ISOLATED_INPUTS daslib/debug.das daslib/debugger.das daslib/ast_debug.das
            daslib/decs_state.das daslib/profiler.das daslib/logger.das)
        SETUP_COMPILER_BINARY(daslang_static-aot libDaScript DAS_MODULES_LIBS "")
        set_target_properties(daslang_static-aot PROPERTIES EXCLUDE_FROM_ALL TRUE)
        target_sources(daslang_static-aot PRIVATE src/misc/alloc_tracker_overrides.cpp)
        target_compile_definitions(daslang_static-aot PRIVATE DAS_AOT_MACRO_HOST)
        set(_records_root ${CMAKE_CURRENT_BINARY_DIR}/daslang_static-aot_records.das)
        set(_records_stream ${CMAKE_CURRENT_BINARY_DIR}/daslang_static-aot_records.dascache)
        set(_records_cpp ${CMAKE_CURRENT_BINARY_DIR}/daslang_static-aot_records.cpp)
        set(_records_text "options gen2\n")
        set(_records_last "")
        foreach(_f ${_aot_files})
            if(NOT _f MATCHES "^daslib/" OR _f IN_LIST DAS_AOT_ISOLATED_INPUTS)
                continue()
            endif()
            string(REGEX REPLACE "[.]das$" "" _req ${_f})
            file(STRINGS ${PROJECT_SOURCE_DIR}/${_f} _inscope REGEX "^module .*!inscope")
            if(_inscope)
                string(APPEND _records_last "require ${_req} // nolint:STYLE030\n")
            else()
                string(APPEND _records_text "require ${_req} // nolint:STYLE030\n")
            endif()
        endforeach()
        file(CONFIGURE OUTPUT ${_records_root} CONTENT "${_records_text}${_records_last}")
        ADD_CUSTOM_COMMAND(
            OUTPUT  ${_records_stream} ${_records_cpp}
            DEPENDS daslang_static ${_records_root} ${_aot_files} utils/aot/embed_module_cache.das
            WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
            COMMENT "Writing module-cache records for daslang_static-aot"
            COMMAND ${CMAKE_COMMAND} -E rm -f ${_records_stream}
            COMMAND daslang_static -aot-macros -module-cache ${_records_stream} -compile-only ${_records_root}
            COMMAND daslang_static utils/aot/embed_module_cache.das -- ${_records_stream} ${_records_cpp}
        )
        set(_aot_gen "")
        if(DAS_AOT_COMPILER_BACKEND STREQUAL "LLVM")
            set(DAS_LLVM_AOT_EXTRA_ARGS --aot-macros --jit-embed-module-cache ${_records_stream})
            set(DAS_AOT_EXTRA_DEPENDS ${_records_stream})
            set(DAS_LLVM_AOT_BATCH_SIZE 100000)
            DAS_LLVM_AOT_LIB("${_aot_files}" _aot_gen daslang_static-aot)
            unset(DAS_LLVM_AOT_BATCH_SIZE)
            unset(DAS_AOT_EXTRA_DEPENDS)
            unset(DAS_LLVM_AOT_EXTRA_ARGS)
        else()
            set(DAS_AOT_EXTRA_ARGS -policy aot_macros=true)
            DAS_AOT_LIB("${_aot_files}" _aot_gen daslang_static-aot daslang)
            unset(DAS_AOT_EXTRA_ARGS)
            list(APPEND _aot_gen ${_records_cpp})
            target_include_directories(daslang_static-aot PRIVATE ${TEST_AOT_INCLUDE_DIRS})
            target_compile_definitions(daslang_static-aot PRIVATE MINFFT_SINGLE HRTF_SAMPLE_RATE=${DAS_AUDIO_SAMPLE_RATE})
            set_source_files_properties(${DAS_DASCRIPT_MAIN_SRC} ${_records_cpp} PROPERTIES SKIP_PRECOMPILE_HEADERS ON)
            DAS_AOT_PCH(daslang_static-aot)
        endif()
        target_sources(daslang_static-aot PRIVATE ${_aot_gen})
        unset(DAS_AOT_ISOLATED_INPUTS)
    endif()

    # cpp-mcp: standalone AOT C++-only MCP server (gated, OFF by default).
    # Statically links libDaScript + the AOT-compiled cpp_main.das into one
    # self-contained binary (no shared modules). The cpp tools still shell out
    # to ast-grep / cl at runtime (environmental); the ast-grep rules YAML is
    # read from the SDK tree via getDasRoot(), so the binary lands in bin/.
    option(DAS_BUILD_CPP_MCP "Build the standalone AOT cpp-only MCP server (cpp-mcp)" OFF)
    if(DAS_BUILD_CPP_MCP)
        SET(CPP_MCP_AOT_GENERATED_SRC)
        add_custom_target(cpp_mcp_dasAotStub)
        # DAS_AOT only tracks cpp_main.das + daslib/*.das as inputs; cpp_main's own
        # require graph (protocol_core / registry_cpp / tools/*.das / utils/common)
        # is invisible to it, so edits there would NOT regenerate the AOT C++.
        # Feed the graph in via DAS_AOT_EXTRA_DEPENDS BEFORE the DAS_AOT call so it
        # lands in the generated command's DEPENDS list (clean builds unaffected;
        # this only fixes local incremental iteration). Scoped: unset right after.
        # cpp_main's require graph = its (stable) top-level server files, listed
        # explicitly so the full-server / test / setup peers (main.das,
        # registry_das.das, test_tools_*.das, setup.das) don't re-trigger the AOT;
        # plus the tool modules (GLOB, so a new cpp tool tracks automatically) and
        # utils/common. NOT GLOB_RECURSE -> tests/ fixtures stay out.
        file(GLOB CPP_MCP_DAS_DEPS CONFIGURE_DEPENDS
            ${PROJECT_SOURCE_DIR}/utils/mcp/tools/*.das
            ${PROJECT_SOURCE_DIR}/utils/common/*.das)
        list(APPEND CPP_MCP_DAS_DEPS
            ${PROJECT_SOURCE_DIR}/utils/mcp/cpp_main.das
            ${PROJECT_SOURCE_DIR}/utils/mcp/protocol_core.das
            ${PROJECT_SOURCE_DIR}/utils/mcp/registry_cpp.das
            ${PROJECT_SOURCE_DIR}/utils/mcp/cpp_search_config.das)
        set(DAS_AOT_EXTRA_DEPENDS ${CPP_MCP_DAS_DEPS})
        DAS_AOT("utils/mcp/cpp_main.das" CPP_MCP_AOT_GENERATED_SRC cpp_mcp_dasAotStub daslang)
        unset(DAS_AOT_EXTRA_DEPENDS)
        add_executable(cpp-mcp
            ${PROJECT_SOURCE_DIR}/utils/mcp/cpp_mcp_main.cpp
            ${CPP_MCP_AOT_GENERATED_SRC}
        )
        target_sources(cpp-mcp PRIVATE src/misc/alloc_tracker_overrides.cpp)
        # cpp_main.das requires only daslib + builtin modules (jobque / json /
        # fio / logger / strings), all of which live in libDaScript. It pulls NO
        # external module (dasHV / SQLITE / GLFW / ...), so they are deliberately
        # NOT linked -> a lean, dependency-light binary. For a cpp-mcp-only build,
        # also pass -DDAS_HV_DISABLED=ON (and friends) so they are never built.
        TARGET_LINK_LIBRARIES(cpp-mcp libDaScript ${SRC_LIBRARIES})
        ADD_DEPENDENCIES(cpp-mcp libDaScript daslang cpp_mcp_dasAotStub)
        target_include_directories(cpp-mcp PRIVATE ${NEED_MODULES_PATH})
        SETUP_CPP11(cpp-mcp)
        SETUP_BIN_RPATH(cpp-mcp)
        SET_TARGET_PROPERTIES(cpp-mcp PROPERTIES RUNTIME_OUTPUT_DIRECTORY ${PROJECT_SOURCE_DIR}/bin)
        # Strip the shipped binary (Linux/macOS); on MSVC symbols live in a side PDB.
        if(NOT MSVC AND CMAKE_BUILD_TYPE STREQUAL "Release")
            add_custom_command(TARGET cpp-mcp POST_BUILD
                COMMAND ${CMAKE_STRIP} $<TARGET_FILE:cpp-mcp>
                COMMENT "Stripping cpp-mcp")
        endif()
    endif()

    # daslang-live: live-reloading application host
    SET(DAS_LIVE_MAIN_SRC
        ${PROJECT_SOURCE_DIR}/utils/daslang-live/main.cpp
        ${DAS_MODULES_NEED_INC}
    )
    SETUP_HOST_LIBRARY(daslang_live_main DAS_LIVE_MAIN_SRC)
    TARGET_COMPILE_DEFINITIONS(daslang_live_main PRIVATE DAS_MAIN_LIBRARY=1)
    if(APPLE)
        # Foundation: NSProcessInfo, used to disable App Nap at startup (dasImgui #190).
        TARGET_LINK_LIBRARIES(daslang_live_main "-framework Foundation")
    endif()
    SETUP_STUB_BINARY(daslang-live daslang_live_main)
    INSTALL(
        TARGETS daslang-live
        RUNTIME DESTINATION ${DAS_INSTALL_BINDIR}
    )

    file(GLOB DASLIB_SOURCES
        ${PROJECT_SOURCE_DIR}/daslib/*.das
    )
    # the folder's gate is repo-internal; the bundle gate bans it
    list(REMOVE_ITEM DASLIB_SOURCES ${PROJECT_SOURCE_DIR}/daslib/REVIEW.das)
    install(FILES ${DASLIB_SOURCES}
        DESTINATION ${DAS_INSTALL_DASLIBDIR}
    )
    # daslib carries [arch] citations; its architecture docs never install, so the
    # bundle gets generated excerpts of the cited sections (rules at the registry
    # processor, above the rule-doc leak gate).
    set_property(GLOBAL APPEND PROPERTY DAS_ARCH_EXTRACT_SPECS
        "daslib|daslib|${DAS_INSTALL_DASLIBDIR}")

    file(GLOB DASTEST_SOURCES
        ${PROJECT_SOURCE_DIR}/dastest/*.das
    )
    install(FILES ${DASTEST_SOURCES}
        DESTINATION ${DAS_INSTALL_DASTESTDIR}
    )
    install(FILES
        ${PROJECT_SOURCE_DIR}/dastest/LICENSE
        ${PROJECT_SOURCE_DIR}/dastest/README.md
        DESTINATION ${DAS_INSTALL_DASTESTDIR}
    )
    install(DIRECTORY ${PROJECT_SOURCE_DIR}/dastest/tests/
        DESTINATION ${DAS_INSTALL_DASTESTDIR}/tests
        FILES_MATCHING PATTERN "*.das"
        PATTERN "REVIEW.das" EXCLUDE   # the folder's gate is repo-internal; the bundle gate bans it
    )

    #IF(APPLE)
    #  add_executable(daslangOsx MACOSX_BUNDLE ${DAS_DASCRIPT_MAIN_SRC})
    #  TARGET_LINK_LIBRARIES(daslangOsx libDaScript libDaScriptTest Threads::Threads ${DAS_MODULES_LIBS})
    #  ADD_DEPENDENCIES(daslangOsx libDaScript libDaScriptTest  need_and_resolve ${DAS_MODULES_LIBS})
    #  SETUP_CPP11(daslangOsx)
    #  SETUP_LTO(daslangOsx)
    #  set_target_properties(daslangOsx PROPERTIES MACOSX_BUNDLE_BUNDLE_NAME "daslang")
    #  set_target_properties(daslangOsx PROPERTIES
    #      MACOSX_BUNDLE_SHORT_VERSION_STRING "0.6"
    #      MACOSX_BUNDLE_LONG_VERSION_STRING  "daslang 0.6"
    #      MACOSX_BUNDLE_INFO_PLIST ${CMAKE_SOURCE_DIR}/utils/daslang/MacOSXBundleInfo.plist.in)
    #ENDIF()

    if(NOT DAS_TESTS_DISABLED)
        # C++ test infrastructure (doctest under tests-cpp/, plus big-test executables).
        # Owns ALL C++-test-related CMake. enable_testing() lives at the top of this file.
        add_subdirectory(tests-cpp)

        # Standalone-exe module-resolution integration test (uses daslang -exe at
        # test time + dasModuleSQLITE; both must already be defined as targets).
        add_subdirectory(tests/exe-paths)
    endif()

    # Build daslang utilities as standalone executables (-exe mode)
    add_subdirectory(utils)

    if(NOT DAS_TESTS_DISABLED)
        # Standalone-AOT examples on libDaScriptNano. They need daslang to generate
        # their C++, which is why they live here and not beside the nano library.
        add_subdirectory(examples/standalone)

        # `daslang -lib` libraries bound back into daslang through generated [extern] bindings.
        add_subdirectory(examples/c_api_library)
    endif()

    # dasLLAMA behind a C ABI through both standalone backends, driven from C, C++ and daslang.
    # After the modules, which is where DAS_LLAMA_INCLUDED is set.
    add_subdirectory(examples/dasLLAMA/library)

endif()

# This list should be significantly reduced, most of the files, except aot related should be private.
SET(DAS_RELEASE_AST_INCLUDE
    include/daScript/ast/ast_expressions.h
    include/daScript/ast/ast_file_access.h
    include/daScript/ast/ast_generate.h
    include/daScript/ast/ast.h
    include/daScript/ast/ast_handle.h
    include/daScript/ast/ast_interop.h
    include/daScript/ast/ast_policy_types.h
    include/daScript/ast/ast_serialize_macro.h
    include/daScript/ast/ast_serializer.h
    include/daScript/ast/ast_simulate.h
    include/daScript/ast/ast_typedecl.h
    include/daScript/ast/ast_typefactory.h
    include/daScript/ast/ast_visitor.h
    include/daScript/ast/ast_const_visitor.h
    include/daScript/ast/compilation_errors.h
    include/daScript/ast/dyn_modules.h
)

SET(DAS_RELEASE_C_API
    include/daScript/daScriptC.h
)

SET(DAS_RELEASE_INCLUDE
    include/daScript/daScript.h
    include/daScript/daScriptBind.h
    include/daScript/daScriptModule.h
    include/daScript/das_config.h
    include/daScript/daslang_driver.h
    include/daScript/das_project_specific.h
)

SET(DAS_RELEASE_MISC_INCLUDE
    include/daScript/misc/anyhash.h
    include/daScript/misc/arch.h
    include/daScript/misc/arraytype.h
    include/daScript/misc/basic_type.h
    include/daScript/misc/callable.h
    include/daScript/misc/crash_handler.h
    include/daScript/misc/das_asan.h
    include/daScript/misc/das_common.h
    include/daScript/misc/dep_recorder.h
    include/daScript/misc/enums.h
    include/daScript/misc/env_cfg.h
    include/daScript/misc/fpe.h
    include/daScript/misc/free_list.h
    include/daScript/misc/gc_node.h
    include/daScript/misc/hal.h
    include/daScript/misc/hash.h
    include/daScript/misc/instance_debugger.h
    include/daScript/misc/job_que.h
    include/daScript/misc/lexer_alloc_track.h
    include/daScript/misc/handle_registry.h
    include/daScript/misc/macro.h
    include/daScript/misc/memory_model.h
    include/daScript/misc/network.h
    include/daScript/misc/performance_time.h
    include/daScript/misc/platform.h
    include/daScript/misc/rangetype.h
    include/daScript/misc/runtime_table_utils.h
    include/daScript/misc/safebox.h
    include/daScript/misc/smart_ptr.h
    include/daScript/misc/float2string.h
    include/daScript/misc/string_writer.h
    include/daScript/misc/sysos.h
    include/daScript/misc/thin_vector.h
    include/daScript/misc/type_name.h
    include/daScript/misc/uric.h
    include/daScript/misc/vectypes.h
    include/daScript/misc/wyhash.h
)

SET(DAS_SIMULATE_INCLUDES
    include/daScript/simulate/aot_builtin_ast.h
    include/daScript/simulate/aot_builtin_dasbind.h
    include/daScript/simulate/aot_builtin_debugger.h
    include/daScript/simulate/aot_builtin_fio.h
    include/daScript/simulate/aot_builtin.h
    include/daScript/simulate/aot_builtin_jit.h
    include/daScript/simulate/aot_builtin_jobque.h
    include/daScript/simulate/aot_builtin_math.h
    include/daScript/simulate/aot_builtin_matrix.h
    include/daScript/simulate/aot_builtin_network.h
    include/daScript/simulate/aot_builtin_rtti.h
    include/daScript/simulate/aot_builtin_string.h
    include/daScript/simulate/aot_builtin_time.h
    include/daScript/simulate/aot_builtin_uriparser.h
    include/daScript/simulate/aot.h
    include/daScript/simulate/aot_library.h
    include/daScript/simulate/bind_enum.h
    include/daScript/simulate/bin_serializer.h
    include/daScript/simulate/cast.h
    include/daScript/simulate/annotation_arguments.h
    include/daScript/simulate/code_of_policies.h
    include/daScript/simulate/das_qsort_r.h
    include/daScript/simulate/data_walker.h
    include/daScript/simulate/debug_agent.h
    include/daScript/simulate/debug_info.h
    include/daScript/simulate/debug_print.h
    include/daScript/simulate/for_each.h
    include/daScript/simulate/for_loop_hooks.h
    include/daScript/simulate/fs_file_info.h
    include/daScript/simulate/fused_math.h
    include/daScript/simulate/strict_math.h
    include/daScript/simulate/aot_builtin_strict_math.h
    include/daScript/simulate/hash.h
    include/daScript/simulate/heap.h
    include/daScript/simulate/interop.h
    include/daScript/simulate/jit_abi.h
    include/daScript/simulate/runtime_array.h
    include/daScript/simulate/runtime_iterator.h
    include/daScript/simulate/runtime_matrices.h
    include/daScript/simulate/runtime_profile.h
    include/daScript/simulate/runtime_range.h
    include/daScript/simulate/runtime_string_delete.h
    include/daScript/simulate/runtime_string.h
    include/daScript/simulate/runtime_table.h
    include/daScript/simulate/runtime_table_nodes.h
    include/daScript/simulate/sim_policy.h
    include/daScript/simulate/simulate.h
    include/daScript/simulate/simulate_fusion_hooks.h
    include/daScript/simulate/name_lookup.h
    include/daScript/simulate/simulate_nodes.h
    include/daScript/simulate/simulate_visit.h
    include/daScript/simulate/simulate_visit_op.h
    include/daScript/simulate/simulate_visit_op_undef.h
    include/daScript/simulate/standalone_ctx_utils.h
    include/daScript/simulate/standalone_modules.h
)

install(FILES
    ${DAS_RELEASE_AST_INCLUDE}
    DESTINATION include/daScript/ast
)

install(FILES
    ${DAS_RELEASE_C_API}
    DESTINATION include/daScript
)

install(FILES
    ${DAS_RELEASE_INCLUDE}
    DESTINATION include/daScript
)

install(FILES
    ${DAS_RELEASE_MISC_INCLUDE}
    DESTINATION include/daScript/misc
)

install(FILES
    ${DAS_SIMULATE_INCLUDES}
    DESTINATION include/daScript/simulate
)

install(FILES
    ${DAS_HASH_MAP_SRC}
    DESTINATION include/das_hash_map
)

install(FILES
    ${VECMATH_SRC}
    DESTINATION include/vecmath
)

# Install dag_noise header (referenced by aot_builtin_math.h).
install(FILES include/dag_noise/dag_uint_noise.h
    DESTINATION include/dag_noise
)

# Install internal builtin headers (needed by integration tutorials like class adapters).
file(GLOB DAS_BUILTIN_HEADERS ${PROJECT_SOURCE_DIR}/src/builtin/*.h)
install(FILES ${DAS_BUILTIN_HEADERS}
    DESTINATION include/daScript/builtin
)

# libDaScriptNano ships as sources, not as a built library: an embedder cross-
# compiles it for their own target with their own flags, which is the whole
# point of it. Its CMakeLists is self-contained given DASLANG_NANO_ROOT.
install(DIRECTORY ${PROJECT_SOURCE_DIR}/nano/
    DESTINATION nano
    FILES_MATCHING
        PATTERN "*.h"
        PATTERN "*.cpp"
        PATTERN "*.md"
        PATTERN "CMakeLists.txt"
        PATTERN "sources.cmake"
        # REVIEW.md and ARCHITECTURE.md review and describe changes to this repo's
        # copy of nano; an SDK carries the library, not the process of changing it.
        # (REVIEW.das is not matched by any pattern above, so it never ships either.)
        REGEX "/REVIEW[A-Za-z_]*\\.md$" EXCLUDE
        REGEX "/ARCHITECTURE[A-Za-z_]*\\.md$" EXCLUDE
)
# The shared runtime sources nano compiles. They live under src/, which the SDK
# otherwise does not carry; nano/sources.cmake names them one by one, and
# nano/REVIEW.das checks that this list still covers that one.
install(FILES
    ${PROJECT_SOURCE_DIR}/src/misc/hal.cpp
    ${PROJECT_SOURCE_DIR}/src/misc/memory_model.cpp
    DESTINATION src/misc
)
install(FILES
    ${PROJECT_SOURCE_DIR}/src/simulate/annotation_arguments.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/aot_library.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/builtin_array_ops.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/builtin_runtime_ops.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/cpu_supports.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/data_walker.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/debug_info.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/escape_string.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/fused_math.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/fused_math_kernels.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/heap.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/name_lookup.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/runtime_array.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/runtime_iterator.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/runtime_table.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/simulate_gc_pod.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/standalone_ctx_utils.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/strict_math.cpp
    ${PROJECT_SOURCE_DIR}/src/simulate/strict_math_matrix.cpp
    DESTINATION src/simulate
)

# Install all modules and main library.
install(TARGETS
    libDaScript libDaScript_runtime libDaScriptDyn libDaScriptDyn_runtime libUriParser libUriParserDyn
    EXPORT DASTargets
    RUNTIME DESTINATION ${DAS_INSTALL_BINDIR}
    LIBRARY DESTINATION ${DAS_INSTALL_LIBDIR}
    ARCHIVE DESTINATION ${DAS_INSTALL_LIBDIR}
    INCLUDES DESTINATION include
)

set(DAS_CONFIG_INSTALL_DIR "${DAS_INSTALL_LIBDIR}/cmake/DAS")

install(EXPORT DASTargets
    FILE DASTargets.cmake
    NAMESPACE DAS::
    DESTINATION ${DAS_CONFIG_INSTALL_DIR}
)

include(CMakePackageConfigHelpers)

# Perform package configuration.
configure_package_config_file(
  ${CMAKE_CURRENT_SOURCE_DIR}/cmake/DASConfig.cmake.in
  ${CMAKE_CURRENT_BINARY_DIR}/cmake/DASConfig.cmake
  INSTALL_DESTINATION "${DAS_CONFIG_INSTALL_DIR}"
)

write_basic_package_version_file(
  ${CMAKE_CURRENT_BINARY_DIR}/cmake/DASConfigVersion.cmake
  VERSION ${PROJECT_VERSION}
  COMPATIBILITY AnyNewerVersion
)


install(FILES
    ${CMAKE_CURRENT_BINARY_DIR}/cmake/DASConfig.cmake
    ${CMAKE_CURRENT_BINARY_DIR}/cmake/DASConfigVersion.cmake
    DESTINATION ${DAS_CONFIG_INSTALL_DIR}
)

install(FILES ${PROJECT_SOURCE_DIR}/install/README.md DESTINATION ${DAS_INSTALL_DOCDIR})
install(FILES ${PROJECT_SOURCE_DIR}/install/CLAUDE.md DESTINATION ${DAS_INSTALL_DOCDIR})
install(FILES ${PROJECT_SOURCE_DIR}/GETTING_STARTED.md DESTINATION ${DAS_INSTALL_DOCDIR})
# Release notes — a versioned bundle with no changelog leaves users diffing binaries.
install(FILES ${PROJECT_SOURCE_DIR}/CHANGELIST.md DESTINATION ${DAS_INSTALL_DOCDIR})
install(FILES ${PROJECT_SOURCE_DIR}/install/.gitignore DESTINATION ${DAS_INSTALL_DOCDIR})

# Skills shipped to the SDK — the FOLDER is the shipping decision. Content
# rules are enforced per PR by ci/check_shipped_skills.py; layout presence by
# ci/smoke_test_bundle.sh. Pattern order matters: first match wins, so the
# EXCLUDE clauses must precede the inclusive *.md pattern.
install(DIRECTORY ${PROJECT_SOURCE_DIR}/skills/
    DESTINATION ${DAS_INSTALL_DOCDIR}/skills
    FILES_MATCHING
    # "$"-anchored: an unanchored "/skills/daslang" would also swallow
    # skills/daslang_live.md (prefix match on the full path)
    REGEX "/skills/internal$" EXCLUDE
    REGEX "/skills/daslang$" EXCLUDE
    REGEX "/skills/REVIEW\\.md$" EXCLUDE
    PATTERN "*.md"
)
# its README is editing rules for this repo's maintainers, meaningless in the SDK
install(DIRECTORY ${PROJECT_SOURCE_DIR}/skills/daslang/
    DESTINATION ${DAS_INSTALL_DOCDIR}/skills/daslang
    FILES_MATCHING
    REGEX "/daslang/README\\.md$" EXCLUDE
    PATTERN "*.md"
)
# The review constitution ships with the review skills that route to it, and the
# architecture-doc contract it names ships beside it so the pointer resolves.
install(FILES ${PROJECT_SOURCE_DIR}/REVIEW_COMMON.md DESTINATION ${DAS_INSTALL_DOCDIR})
install(FILES ${PROJECT_SOURCE_DIR}/ARCHITECTURE_COMMON.md DESTINATION ${DAS_INSTALL_DOCDIR})
install(FILES ${PROJECT_SOURCE_DIR}/LICENSE DESTINATION ${DAS_INSTALL_DOCDIR})
install(FILES ${PROJECT_SOURCE_DIR}/THIRD_PARTY_NOTICES.md DESTINATION ${DAS_INSTALL_DOCDIR})
install(FILES ${PROJECT_SOURCE_DIR}/3rdparty/uriparser/COPYING DESTINATION ${DAS_INSTALL_DOCDIR} RENAME URIPARSER.LICENSE)
install(FILES ${PROJECT_SOURCE_DIR}/include/dag_noise/LICENSE DESTINATION ${DAS_INSTALL_DOCDIR} RENAME DAG_NOISE.LICENSE)
install(FILES ${PROJECT_SOURCE_DIR}/include/vecmath/LICENSE DESTINATION ${DAS_INSTALL_DOCDIR} RENAME VEC_MATH.LICENSE)
install(FILES ${PROJECT_SOURCE_DIR}/3rdparty/fmt/LICENSE DESTINATION ${DAS_INSTALL_DOCDIR} RENAME FMT.LICENSE)
install(FILES ${PROJECT_SOURCE_DIR}/3rdparty/fast_float/LICENSE DESTINATION ${DAS_INSTALL_DOCDIR} RENAME FAST_FLOAT.LICENSE)
install(FILES ${PROJECT_SOURCE_DIR}/src/misc/LUAU.LICENSE DESTINATION ${DAS_INSTALL_DOCDIR} RENAME LUAU.LICENSE)
install(FILES ${PROJECT_SOURCE_DIR}/daslib/color_mapping.LICENSE DESTINATION ${DAS_INSTALL_DOCDIR} RENAME COLOR_MAPPING.LICENSE)
install(FILES ${PROJECT_SOURCE_DIR}/3rdparty/unicode/LICENSE.txt DESTINATION ${DAS_INSTALL_DOCDIR} RENAME UNICODE.LICENSE COMPONENT UnicodeData)
install(DIRECTORY ${PROJECT_SOURCE_DIR}/3rdparty/unicode/
    DESTINATION 3rdparty/unicode
    COMPONENT UnicodeData
    FILES_MATCHING PATTERN "*.txt" PATTERN "*.json")

# utils/internal/ never installs — the folder is the audience decision
# (machine-checked by utils/REVIEW.das).

# Install aot tool (the AOT generation driver the integration scaffolds invoke)
install(FILES ${PROJECT_SOURCE_DIR}/utils/aot/main.das
    ${PROJECT_SOURCE_DIR}/utils/aot/main_llvm_aot.das
    DESTINATION utils/aot)

# Install fix-lint-errors tool (mechanical lint auto-fixer)
install(FILES ${PROJECT_SOURCE_DIR}/utils/fix-lint-errors/main.das DESTINATION utils/fix-lint-errors)

install(DIRECTORY ${PROJECT_SOURCE_DIR}/utils/gen1-to-gen2/
    DESTINATION utils/gen1-to-gen2
    FILES_MATCHING PATTERN "*.das"
    PATTERN "tests" EXCLUDE
)

# Install MCP server (stdio transport, no dasHV dependency)
#   main.das        — full server entry point
#   cpp_main.das    — cpp/agnostic-subset entry point
#   mcp_core.das    — transport-neutral core protocol_core requires
#   protocol_core.das + registry_das.das + registry_cpp.das — shared dispatch + tool registry
#   setup.das       — bootstrap for a fresh tree; the installed README and the
#                     shipped skills/mcp_tools.md both document running it, so it
#                     must ship (it was missing through 0.6.4)
install(FILES
    ${PROJECT_SOURCE_DIR}/utils/mcp/main.das
    ${PROJECT_SOURCE_DIR}/utils/mcp/cpp_main.das
    ${PROJECT_SOURCE_DIR}/utils/mcp/mcp_core.das
    ${PROJECT_SOURCE_DIR}/utils/mcp/tool_result.das
    ${PROJECT_SOURCE_DIR}/utils/mcp/protocol_core.das
    ${PROJECT_SOURCE_DIR}/utils/mcp/registry_das.das
    ${PROJECT_SOURCE_DIR}/utils/mcp/registry_cpp.das
    ${PROJECT_SOURCE_DIR}/utils/mcp/cpp_search_config.das
    ${PROJECT_SOURCE_DIR}/utils/mcp/setup.das
    ${PROJECT_SOURCE_DIR}/utils/mcp/daslang-mcp-msvc.cmd
    ${PROJECT_SOURCE_DIR}/utils/mcp/README.md
    DESTINATION utils/mcp
)
file(GLOB DAS_MCP_TOOLS CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/utils/mcp/tools/*.das)
install(FILES ${DAS_MCP_TOOLS} DESTINATION utils/mcp/tools)
file(GLOB DAS_MCP_SUBTOOLS CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/utils/mcp/subtools/*.das)
install(FILES ${DAS_MCP_SUBTOOLS} DESTINATION utils/mcp/subtools)
install(FILES
    ${PROJECT_SOURCE_DIR}/utils/mcp/rules/cpp_outline_rules.yml
    DESTINATION utils/mcp/rules
)
file(GLOB DAS_MCP_TEST_TOOLS CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/utils/mcp/test_tools_*.das)
install(FILES
    ${DAS_MCP_TEST_TOOLS}
    ${PROJECT_SOURCE_DIR}/utils/mcp/_tools_common.das
    DESTINATION utils/mcp
)
# The installed test_tools_*.das suite drives non-.das fixtures — _fixture_cpp_outline.h
# (cpp_outline) and the _pretend_root/modules/*/.das_module descriptors (project_root) — so a
# bare "*.das" filter ships the suite in a state where those cases cannot run.
install(DIRECTORY ${PROJECT_SOURCE_DIR}/utils/mcp/tests/
    DESTINATION utils/mcp/tests
    FILES_MATCHING
        PATTERN "*.das"
        PATTERN "*.h"
        PATTERN ".das_module"
)

# Install LSP server (Claude Code plugin: push diagnostics after every edit +
# definition/references/hover/symbols/call hierarchy/implementation).
#   the endpoint is `watchdog --lsp` (utils/watchdog/lsp_front.das, in the static exe)
#   subtools/*.das — stateless spawn-per-request batch tools
# The plugin is opt-in: utils/lsp/plugin serves explicit --plugin-dir
# registration (no manifest auto-loads it). Same relative layout as the repo,
# so the manifest works unchanged.
install(FILES
    ${PROJECT_SOURCE_DIR}/utils/lsp/README.md
    DESTINATION utils/lsp
)
file(GLOB DAS_LSP_SUBTOOLS CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/utils/lsp/subtools/*.das)
install(FILES ${DAS_LSP_SUBTOOLS} DESTINATION utils/lsp/subtools)
install(FILES ${PROJECT_SOURCE_DIR}/utils/lsp/plugin/.claude-plugin/plugin.json
    DESTINATION utils/lsp/plugin/.claude-plugin
)
# prefix-root pinned (NOT ${DAS_INSTALL_DOCDIR}, which packagers may redirect):
# an agent session started at the SDK root picks up the language skill and the
# dragon rule-document auditor with no configuration.
install(DIRECTORY ${PROJECT_SOURCE_DIR}/skills/daslang/
    DESTINATION .claude/skills/daslang
    FILES_MATCHING
    REGEX "/daslang/README\\.md$" EXCLUDE
    PATTERN "*.md"
)
install(FILES ${PROJECT_SOURCE_DIR}/.claude/agents/dragon.md DESTINATION .claude/agents)

install(FILES
    ${PROJECT_SOURCE_DIR}/utils/dap/main.das
    ${PROJECT_SOURCE_DIR}/utils/dap/dap_bridge.das
    ${PROJECT_SOURCE_DIR}/utils/dap/README.md
    DESTINATION utils/dap
)

# Install dascov (code coverage)
install(FILES ${PROJECT_SOURCE_DIR}/utils/dascov/main.das DESTINATION utils/dascov)
install(FILES ${PROJECT_SOURCE_DIR}/utils/dascov/README.md DESTINATION utils/dascov)
file(GLOB DAS_DASCOV_TEST_FILES CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/utils/dascov/tests/*.das)
install(FILES ${DAS_DASCOV_TEST_FILES} DESTINATION utils/dascov/tests)

# Install benchctl (benchmark analysis)
file(GLOB DAS_BENCHCTL_FILES CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/utils/benchctl/*.das)
install(FILES ${DAS_BENCHCTL_FILES} DESTINATION utils/benchctl)
install(FILES ${PROJECT_SOURCE_DIR}/utils/benchctl/README.md DESTINATION utils/benchctl)
install(FILES ${PROJECT_SOURCE_DIR}/utils/benchctl/suite.json DESTINATION utils/benchctl)

# Install lint (unified linter) + its rule-coverage suite, so a shipped SDK can
# self-check the linter the same way run_utils_tests does in-tree.
install(FILES ${PROJECT_SOURCE_DIR}/utils/lint/main.das DESTINATION utils/lint)
install(DIRECTORY ${PROJECT_SOURCE_DIR}/utils/lint/tests/
    DESTINATION utils/lint/tests
    FILES_MATCHING PATTERN "*.das"
)

# Install ast-verify (the --ast-verify-batch gate: the flag reports and exits 0,
# so the verdict is read from its output)
install(FILES ${PROJECT_SOURCE_DIR}/utils/ast-verify/main.das DESTINATION utils/ast-verify)

# Install tools (`daslang -tool` without a name: lists the tools of the install)
install(FILES ${PROJECT_SOURCE_DIR}/utils/tools/main.das DESTINATION utils/tools)

# Install detect-dupe (cross-file duplicate-function detector)
file(GLOB DAS_DETECT_DUPE_FILES CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/utils/detect-dupe/*.das)
install(FILES ${DAS_DETECT_DUPE_FILES} DESTINATION utils/detect-dupe)
install(FILES
    ${PROJECT_SOURCE_DIR}/utils/detect-dupe/README.md
    DESTINATION utils/detect-dupe
)
install(DIRECTORY ${PROJECT_SOURCE_DIR}/utils/detect-dupe/fixture/
    DESTINATION utils/detect-dupe/fixture
    FILES_MATCHING PATTERN "*.das"
)

# Install find-dupe (AI judge for detect-dupe clusters via das-claude). Not a shipped exe:
# it runs only after `daspkg install --root utils/find-dupe` fetches das-claude.
file(GLOB DAS_FIND_DUPE_FILES CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/utils/find-dupe/*.das)
install(FILES ${DAS_FIND_DUPE_FILES} DESTINATION utils/find-dupe)
install(FILES
    ${PROJECT_SOURCE_DIR}/utils/find-dupe/README.md
    ${PROJECT_SOURCE_DIR}/utils/find-dupe/.das_package
    DESTINATION utils/find-dupe
)
install(DIRECTORY ${PROJECT_SOURCE_DIR}/utils/find-dupe/tests/
    DESTINATION utils/find-dupe/tests
    FILES_MATCHING PATTERN "*.das"
)

# Install utils/common. The GLOB covers every shared module, which is what keeps the shipped MCP
# server startable: it runs interpreted with no -project, and its require graph reaches
# utils/common/arch_citations.das (via utils/mcp/tools/arch_common) and
# utils/common/git_signature.das (via utils/mcp/tools/cpp_common).
file(GLOB DAS_UTILS_COMMON_FILES CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/utils/common/*.das)
install(FILES ${DAS_UTILS_COMMON_FILES} DESTINATION utils/common)
install(DIRECTORY ${PROJECT_SOURCE_DIR}/utils/common/tests/
    DESTINATION utils/common/tests
    FILES_MATCHING PATTERN "*.das"
)

# Install daspkg (package manager)
file(GLOB DAS_DASPKG_FILES CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/utils/daspkg/*.das)
install(FILES ${DAS_DASPKG_FILES} DESTINATION utils/daspkg)
install(FILES
    ${PROJECT_SOURCE_DIR}/utils/daspkg/README.md
    DESTINATION utils/daspkg
)
install(DIRECTORY ${PROJECT_SOURCE_DIR}/utils/daspkg/fixtures/
    DESTINATION utils/daspkg/fixtures
    FILES_MATCHING PATTERN "*.das_package"
)

# Install das-fmt (daslang formatter)
file(GLOB DAS_FMT_FILES CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/utils/das-fmt/*.das)
install(FILES ${DAS_FMT_FILES} DESTINATION utils/das-fmt)
install(FILES
    ${PROJECT_SOURCE_DIR}/utils/das-fmt/README.md
    ${PROJECT_SOURCE_DIR}/utils/das-fmt/LICENSE
    ${PROJECT_SOURCE_DIR}/utils/das-fmt/pre-commit
    DESTINATION utils/das-fmt
)

# Install dasllama-server (OpenAI-compatible LLM server; JIT-only, runs from the
# SDK's live toolchain — see its deploy-jit.ps1 for the standalone bundle path)
file(GLOB DAS_LLAMA_SERVER_FILES CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/utils/dasllama-server/*.das)
list(FILTER DAS_LLAMA_SERVER_FILES EXCLUDE REGEX "/REVIEW\\.das$")
install(FILES ${DAS_LLAMA_SERVER_FILES}
    ${PROJECT_SOURCE_DIR}/utils/dasllama-server/README.md
    ${PROJECT_SOURCE_DIR}/utils/dasllama-server/control.html
    ${PROJECT_SOURCE_DIR}/utils/dasllama-server/tray.ico
    ${PROJECT_SOURCE_DIR}/utils/dasllama-server/watchdog.json
    ${PROJECT_SOURCE_DIR}/utils/dasllama-server/deploy-jit.ps1
    DESTINATION utils/dasllama-server
)

# Install serverbench (the benches that read a chat server through its ports)
file(GLOB DAS_SERVER_BENCH_FILES CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/utils/serverbench/*.das)
install(FILES ${DAS_SERVER_BENCH_FILES}
    ${PROJECT_SOURCE_DIR}/utils/serverbench/README.md
    ${PROJECT_SOURCE_DIR}/utils/serverbench/model_bench.json
    DESTINATION utils/serverbench
)
set_property(GLOBAL APPEND PROPERTY DAS_ARCH_EXTRACT_SPECS
    "utils/serverbench|utils/serverbench|utils/serverbench")

# Install dasllama-convert (offline GGUF -> .dlim model prep)
install(FILES ${PROJECT_SOURCE_DIR}/utils/dasllama-convert/main.das
    ${PROJECT_SOURCE_DIR}/utils/dasllama-convert/convert_sniff.das
    DESTINATION utils/dasllama-convert
)

# Install watchdog (supervisor for long-running daslang programs; the static exe installs
# beside daslang from utils/CMakeLists.txt, these are the library and the interpreter entry)
install(FILES
    ${PROJECT_SOURCE_DIR}/utils/watchdog/watchdog.das
    ${PROJECT_SOURCE_DIR}/utils/watchdog/stdio_front.das
    ${PROJECT_SOURCE_DIR}/utils/watchdog/lsp_front.das
    ${PROJECT_SOURCE_DIR}/utils/watchdog/main.das
    ${PROJECT_SOURCE_DIR}/utils/watchdog/README.md
    DESTINATION utils/watchdog
)

# Install jobque-timeline (per-lane jobque trace viewer)
file(GLOB DAS_JOBQUE_TIMELINE_FILES CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/utils/jobque-timeline/*.das)
install(FILES ${DAS_JOBQUE_TIMELINE_FILES}
    ${PROJECT_SOURCE_DIR}/utils/jobque-timeline/README.md
    DESTINATION utils/jobque-timeline
)

# Install vscode-daslang-test (VSCode Test Explorer extension for dastest,
# ships as source — build per its README)
install(DIRECTORY ${PROJECT_SOURCE_DIR}/utils/vscode-daslang-test/
    DESTINATION utils/vscode-daslang-test
    PATTERN "node_modules" EXCLUDE
    PATTERN "out" EXCLUDE
)

# The folder IS the shipping decision: everything under examples/ ships with the
# SDK and must compile from a bare bundle (utils/internal/test-release owns the
# floor sweep); a package-dependent example lives with its package, not here.
# Excludes are working-tree residue plus fatman, the CI-only ABI-canary host.
install(DIRECTORY ${PROJECT_SOURCE_DIR}/examples/
    DESTINATION ${DAS_INSTALL_EXAMPLESDIR}
    PATTERN "fatman" EXCLUDE
    PATTERN "modules" EXCLUDE
    # standalone/ builds against a daslang TARGET in-tree and against an
    # installed SDK from a bundle; the SDK copy is the .standalone.cmake below,
    # renamed into place after this excludes the in-tree one.
    PATTERN "standalone/CMakeLists.txt" EXCLUDE
    PATTERN "CMakeLists.standalone.cmake" EXCLUDE
    PATTERN "_build" EXCLUDE
    PATTERN ".daspkg_cache" EXCLUDE
    PATTERN ".daspkg_tmp" EXCLUDE
    PATTERN ".cache" EXCLUDE
    PATTERN ".jitted_scripts" EXCLUDE
    PATTERN "jitted_scripts" EXCLUDE
    PATTERN "_aot_generated" EXCLUDE
    PATTERN "_standalone_ctx_generated" EXCLUDE
    PATTERN "daspkg.lock" EXCLUDE
    PATTERN ".daspkg.log" EXCLUDE
    PATTERN "*.shared_module" EXCLUDE
    # rule documents are repo-internal and never install; the terminal manifest
    # check below fatals on any that slip through
    PATTERN "REVIEW*.md" EXCLUDE
    PATTERN "REVIEW.das" EXCLUDE
    PATTERN "ARCHITECTURE*.md" EXCLUDE
    # soundfonts are fetched locally and carry unclear redistribution terms —
    # they must never ride into a release bundle
    PATTERN "*.sf2" EXCLUDE
)
set_property(GLOBAL APPEND PROPERTY DAS_ARCH_EXTRACT_SPECS
    "examples/dasLLAMA|examples/dasLLAMA|${DAS_INSTALL_EXAMPLESDIR}/dasLLAMA")

# The SDK's copy of the standalone examples' build: same four targets, driven by
# find_package(DAS) instead of in-tree targets.
install(FILES ${PROJECT_SOURCE_DIR}/examples/standalone/CMakeLists.standalone.cmake
    DESTINATION ${DAS_INSTALL_EXAMPLESDIR}/standalone
    RENAME CMakeLists.txt
)

# The Fox rig/animation is CC-BY 4.0, so its attribution must also ship at the
# bundle root beside the other licenses (the examples/gltf copy rides the blanket).
install(FILES ${PROJECT_SOURCE_DIR}/examples/gltf/GLTF_SAMPLE_ASSETS.LICENSE
    DESTINATION ${DAS_INSTALL_DOCDIR}
)

add_subdirectory(tutorials)

# Test-runner targets (run_tests_interpreter / _jit / _aot).
add_subdirectory(tests)

# Documentation targets (check_docs_generated, build_doc, das_documentation).
add_subdirectory(doc)

add_subdirectory(examples/games)

add_subdirectory(benchmarks)

add_subdirectory(site-dasllama)

add_subdirectory(ci)

# macOS: ad-hoc code sign all installed binaries and shared libraries.
# This prevents Gatekeeper from quarantining downloaded SDK artifacts
# ("cannot be opened because the developer cannot be verified").
if(APPLE)
    install(CODE [[
        message(STATUS "Ad-hoc code signing installed binaries...")
        file(GLOB_RECURSE _sign_targets
            "${CMAKE_INSTALL_PREFIX}/*.dylib"
            "${CMAKE_INSTALL_PREFIX}/*.shared_module"
            "${CMAKE_INSTALL_PREFIX}/bin/*"
        )
        foreach(_f IN LISTS _sign_targets)
            if(IS_SYMLINK "${_f}")
                continue()
            endif()
            execute_process(
                COMMAND codesign --force --sign - "${_f}"
                RESULT_VARIABLE _sign_result
                ERROR_VARIABLE  _sign_err
                OUTPUT_QUIET
            )
            if(_sign_result EQUAL 0)
                message(STATUS "  Signed: ${_f}")
            else()
                message(WARNING "  Failed to sign ${_f}: ${_sign_err}")
            endif()
        endforeach()
    ]])
endif()

# ============================================================================
# tree-sitter-daslang grammar
# ============================================================================

if(NOT ${DAS_TREE_SITTER_DISABLED})
    # dasTreeSitter defines this object target so its in-process provider and
    # the standalone ast-grep grammar share one generated parser build.
    if(TARGET tree_sitter_daslang_objects)
        add_library(tree_sitter_daslang SHARED
            $<TARGET_OBJECTS:tree_sitter_daslang_objects>)
    else()
        add_library(tree_sitter_daslang SHARED
            tree-sitter-daslang/src/parser.c
            tree-sitter-daslang/src/scanner.c)
    endif()
    target_include_directories(tree_sitter_daslang PRIVATE
        tree-sitter-daslang/src
    )
    set_target_properties(tree_sitter_daslang PROPERTIES
        C_STANDARD 11
        PREFIX ""
        OUTPUT_NAME "daslang"
        LIBRARY_OUTPUT_DIRECTORY "${PROJECT_SOURCE_DIR}/tree-sitter-daslang"
        RUNTIME_OUTPUT_DIRECTORY "${PROJECT_SOURCE_DIR}/tree-sitter-daslang"
        RUNTIME_OUTPUT_DIRECTORY_DEBUG "${PROJECT_SOURCE_DIR}/tree-sitter-daslang"
        RUNTIME_OUTPUT_DIRECTORY_MINSIZEREL "${PROJECT_SOURCE_DIR}/tree-sitter-daslang"
        RUNTIME_OUTPUT_DIRECTORY_RELEASE "${PROJECT_SOURCE_DIR}/tree-sitter-daslang"
        RUNTIME_OUTPUT_DIRECTORY_RELWITHDEBINFO "${PROJECT_SOURCE_DIR}/tree-sitter-daslang"
    )
    if(MSVC)
        target_compile_options(tree_sitter_daslang PRIVATE /W3)
    else()
        target_compile_options(tree_sitter_daslang PRIVATE -Wall -Wextra -Wno-unused-parameter)
    endif()
    # Copy platform-specific sgconfig.yml to project root for ast-grep
    if(WIN32)
        set(SGCONFIG_TEMPLATE "${PROJECT_SOURCE_DIR}/sgconfig.yml.windows")
    elseif(APPLE)
        set(SGCONFIG_TEMPLATE "${PROJECT_SOURCE_DIR}/sgconfig.yml.osx")
    else()
        set(SGCONFIG_TEMPLATE "${PROJECT_SOURCE_DIR}/sgconfig.yml.linux")
    endif()
    add_custom_command(TARGET tree_sitter_daslang POST_BUILD
        COMMAND ${CMAKE_COMMAND} -E copy_if_different
            "${SGCONFIG_TEMPLATE}"
            "${PROJECT_SOURCE_DIR}/sgconfig.yml"
        COMMENT "Copying sgconfig.yml for ast-grep (from ${SGCONFIG_TEMPLATE})"
    )
    install(TARGETS tree_sitter_daslang
        RUNTIME DESTINATION ${DAS_INSTALL_BINDIR}
        LIBRARY DESTINATION ${DAS_INSTALL_LIBDIR}
    )
    # Also install DLL into tree-sitter-daslang/ for ast-grep (sgconfig.yml references it there)
    install(TARGETS tree_sitter_daslang
        RUNTIME DESTINATION tree-sitter-daslang
        LIBRARY DESTINATION tree-sitter-daslang
    )

    # The ast-grep tools need this library and the sgconfig.yml its POST_BUILD stamps. The
    # consumers live in utils/, which is processed long before this block, so the edge is
    # added here where both targets exist.
    foreach(_t run_tests_mcp_tools run_utils_tests)
        if(TARGET ${_t})
            add_dependencies(${_t} tree_sitter_daslang)
        endif()
    endforeach()
    install(FILES
        tree-sitter-daslang/src/node-types.json
        tree-sitter-daslang/grammar.js
        tree-sitter-daslang/package.json
        tree-sitter-daslang/tree-sitter.json
        tree-sitter-daslang/LICENSE
        DESTINATION tree-sitter-daslang
    )
    install(FILES
        tree-sitter-daslang/queries/highlights.scm
        tree-sitter-daslang/queries/tags.scm
        DESTINATION tree-sitter-daslang/queries
    )
    # The Zed extension — the installed install/README.md points users at this
    # directory, so it has to travel with the bundle.
    install(DIRECTORY utils/zed-daslang/
        DESTINATION utils/zed-daslang
    )
    # Install platform-specific sgconfig.yml for ast-grep (used by grep_usage and outline MCP tools)
    install(FILES "${SGCONFIG_TEMPLATE}" DESTINATION . RENAME sgconfig.yml)
    install(FILES
        utils/mcp/rules/outline_rules.yml
        DESTINATION utils/mcp/rules
    )
endif()

# Generated architecture excerpts: shipped .das trees carry [arch] citations, and the
# documents they cite never install (the gate below), so each tree registered on the
# DAS_ARCH_EXTRACT_SPECS global property gets a build-time excerpt - the cited sections
# only, extracted by utils/internal/arch-extract - installed beside the code. Registration happens
# where the tree's install rules live (root daslib above, modules in their own CMakeLists);
# each entry is "<scan roots>|<base>|<install destination>", the scan roots a ","-separated
# list of folders, or of single .das files where a folder ships only in part. The excerpts
# are what keep LINT026 armed in an installed SDK: every shipped citation resolves, and
# every shipped excerpt anchor is cited. Cross-compiling skips extraction (the freshly
# built daslang cannot run) - such bundles simply carry no excerpts.
get_property(_arch_specs GLOBAL PROPERTY DAS_ARCH_EXTRACT_SPECS)
if(_arch_specs AND NOT ${DAS_TOOLS_DISABLED} AND NOT CMAKE_CROSSCOMPILING)
    foreach(_spec IN LISTS _arch_specs)
        string(REPLACE "|" ";" _parts "${_spec}")
        list(GET _parts 0 _scan)
        string(REPLACE "," ";" _scan "${_scan}")
        list(GET _parts 1 _base)
        list(GET _parts 2 _dest)
        # keyed by base, not list position: a registry reorder must not repoint a
        # stale output dir at a different spec's install rule
        string(REPLACE "/" "_" _arch_id "${_base}")
        set(_out ${CMAKE_BINARY_DIR}/arch_extract/${_arch_id})
        set(_arch_deps "")
        foreach(_s IN LISTS _scan)
            if(IS_DIRECTORY ${PROJECT_SOURCE_DIR}/${_s})
                file(GLOB_RECURSE _sfiles ${PROJECT_SOURCE_DIR}/${_s}/*.das)
                list(APPEND _arch_deps ${_sfiles})
            else()
                list(APPEND _arch_deps ${PROJECT_SOURCE_DIR}/${_s})
            endif()
        endforeach()
        # cited docs sit in the scanned folder or on the path up to the base root
        file(GLOB _bdocs ${PROJECT_SOURCE_DIR}/${_base}/*.md ${PROJECT_SOURCE_DIR}/${_base}/*/*.md)
        list(APPEND _arch_deps ${_bdocs})
        add_custom_command(OUTPUT ${_out}.stamp
            COMMAND $<TARGET_FILE:daslang> ${PROJECT_SOURCE_DIR}/utils/internal/arch-extract/main.das --
                --out ${_out} --root ${PROJECT_SOURCE_DIR} --base ${_base} ${_scan}
            COMMAND ${CMAKE_COMMAND} -E touch ${_out}.stamp
            DEPENDS daslang
                ${PROJECT_SOURCE_DIR}/utils/internal/arch-extract/main.das
                ${PROJECT_SOURCE_DIR}/utils/common/arch_citations.das
                ${_arch_deps}
            COMMENT "arch-extract: ${_base}")
        add_custom_target(arch_extract_${_arch_id} ALL DEPENDS ${_out}.stamp)
        install(DIRECTORY ${_out}/${_base}/ DESTINATION ${_dest})
    endforeach()
endif()

# The installed tree carries the module scan's manifests
# (src/ast/ARCHITECTURE_MODULE_SCAN.md#manifest-relocation). This rule sits after every rule
# that installs a module.
if(TARGET daslang AND NOT CMAKE_CROSSCOMPILING)
    file(WRITE "${PROJECT_BINARY_DIR}/manifest_warmup/main.das" "options gen2\n[export]\ndef main {\n}\n")
    install(CODE "set(_das_warm_exe \"${DAS_INSTALL_BINDIR}/$<TARGET_FILE_NAME:daslang>\")")
    install(CODE "set(_das_warm_dir \"${PROJECT_BINARY_DIR}/manifest_warmup\")")
    install(CODE [[
        set(_das_warm_root "$ENV{DESTDIR}${CMAKE_INSTALL_PREFIX}")
        if(IS_ABSOLUTE "${_das_warm_exe}")
            set(_das_warm_exe "$ENV{DESTDIR}${_das_warm_exe}")
        else()
            set(_das_warm_exe "${_das_warm_root}/${_das_warm_exe}")
        endif()
        execute_process(
            COMMAND "${_das_warm_exe}" -no-module-cache main.das
            WORKING_DIRECTORY "${_das_warm_dir}"
            RESULT_VARIABLE _das_warm_rc
            OUTPUT_VARIABLE _das_warm_out
            ERROR_VARIABLE _das_warm_out)
        file(GLOB_RECURSE _das_warm_manifests "${_das_warm_root}/modules/.das_module*.manifest")
        list(LENGTH _das_warm_manifests _das_warm_count)
        if(_das_warm_rc EQUAL 0)
            message(STATUS "Module manifests under ${_das_warm_root}/modules: ${_das_warm_count}")
            list(APPEND CMAKE_INSTALL_MANIFEST_FILES ${_das_warm_manifests})
        else()
            message(WARNING "${_das_warm_exe} did not run (${_das_warm_rc}); the "
                "tree carries ${_das_warm_count} module manifest(s), and a descriptor without "
                "one compiles on every start of a read-only install:\n${_das_warm_out}")
        endif()
    ]])
endif()

# Repo-internal rule-and-record documents never install: REVIEW.md / REVIEW.das,
# ARCHITECTURE.md, MASTERPLAN logs, follow-up documents, refuted ideas, ledgers. The
# exceptions are REVIEW_COMMON.md and ARCHITECTURE_COMMON.md at the install root
# (adopting repos vendor from them), and the arch-extract excerpts registered above,
# recognized by their first-line banner. This must stay the LAST install rule in the
# root CMakeLists so the manifest it checks is complete.
install(CODE "set(_das_docdir \"${DAS_INSTALL_DOCDIR}\")")
install(CODE [[
    set(_review_leaks "")
    if(IS_ABSOLUTE "${_das_docdir}")
        set(_root_docdir "$ENV{DESTDIR}${_das_docdir}")
    else()
        set(_root_docdir "$ENV{DESTDIR}${CMAKE_INSTALL_PREFIX}/${_das_docdir}")
    endif()
    get_filename_component(_root_common "${_root_docdir}/REVIEW_COMMON.md" ABSOLUTE)
    get_filename_component(_root_arch_common "${_root_docdir}/ARCHITECTURE_COMMON.md" ABSOLUTE)
    foreach(_f IN LISTS CMAKE_INSTALL_MANIFEST_FILES)
        get_filename_component(_name "${_f}" NAME)
        get_filename_component(_f_abs "${_f}" ABSOLUTE)
        if((_name MATCHES "^REVIEW.*\\.(md|das)$"
                OR _name MATCHES "^(ARCHITECTURE[A-Za-z_]*|MASTERPLAN[A-Za-z_]*|refuted_ideas|LEDGER|PROFILE|THINKING)\\.md$"
                OR _name MATCHES "^followup_.*\\.md$")
            AND NOT _f_abs STREQUAL _root_common
            AND NOT _f_abs STREQUAL _root_arch_common)
            set(_head "")
            if(EXISTS "${_f_abs}")
                file(READ "${_f_abs}" _head LIMIT 64)
            endif()
            if(NOT _head MATCHES "^<!-- GENERATED by arch-extract")
                list(APPEND _review_leaks "${_f}")
            endif()
        endif()
    endforeach()
    if(_review_leaks)
        list(JOIN _review_leaks "\n  " _review_leaks_text)
        message(FATAL_ERROR "install carries repo-internal rule/record documents:\n  ${_review_leaks_text}")
    endif()
]])

if(NOT DAS_TOOLS_DISABLED)
    add_custom_target(check_playground_samples
        COMMAND ${CMAKE_COMMAND} -DDASLANG=$<TARGET_FILE:daslang> -DROOT=${PROJECT_SOURCE_DIR}
                -P ${PROJECT_SOURCE_DIR}/web/check_playground_samples.cmake
        DEPENDS daslang
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
        COMMENT "Compile-gating the curated playground samples")
    add_custom_target(build_site_wasm
        COMMAND ${CMAKE_COMMAND} -DDASLANG=$<TARGET_FILE:daslang> -DROOT=${PROJECT_SOURCE_DIR}
                -P ${PROJECT_SOURCE_DIR}/web/build_site_wasm.cmake
        DEPENDS daslang
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
        COMMENT "Building the site's wasm playground and examples"
        USES_TERMINAL)
    add_custom_target(check_site_wasm
        COMMAND ${CMAKE_COMMAND} -DDASLANG=$<TARGET_FILE:daslang> -DROOT=${PROJECT_SOURCE_DIR} -DGATE=ON
                -P ${PROJECT_SOURCE_DIR}/web/build_site_wasm.cmake
        DEPENDS daslang
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
        COMMENT "Gating the site's wasm games and storyteller"
        USES_TERMINAL)
endif()

get_property(_das_shared_modules GLOBAL PROPERTY DAS_SHARED_MODULE_TARGETS)

if(TARGET daslang)
    if(NOT DAS_TEST_CACHE_DIR MATCHES "/\\.cache/daslang/test_cache$")
        message(FATAL_ERROR "dastest_cache_guard runs rm -rf on DAS_TEST_CACHE_DIR; refusing \"${DAS_TEST_CACHE_DIR}\"")
    endif()
    set(_das_test_binaries)
    foreach(_t daslang daslang_main libDaScriptDyn libDaScriptDyn_runtime daslang-live daslang_live_main watchdog dasbind_probe dasbind_probe_decoy ${_das_shared_modules})
        if(TARGET ${_t})
            list(APPEND _das_test_binaries ${_t})
        endif()
    endforeach()
    list(TRANSFORM _das_test_binaries REPLACE "^(.+)$" "$<TARGET_FILE:\\1>" OUTPUT_VARIABLE _das_test_binary_files)
    set(_identity ${DAS_LANE_STAMP_DIR}/binary_identity.txt)
    add_custom_target(dastest_cache_guard
        COMMAND ${CMAKE_COMMAND} -E sha256sum ${_das_test_binary_files} > ${_identity}
        COMMAND ${CMAKE_COMMAND} -DNEW=${_identity} -DDIR=${DAS_TEST_CACHE_DIR} -DENABLED=${DAS_TEST_RESULT_CACHE}
                -P ${PROJECT_SOURCE_DIR}/cmake/dastest_cache_guard.cmake
        COMMAND ${CMAKE_COMMAND} -E make_directory ${DAS_TEST_CACHE_DIR}
        COMMAND ${CMAKE_COMMAND} -E copy ${_identity} ${DAS_TEST_CACHE_DIR})
    add_dependencies(dastest_cache_guard ${_das_test_binaries})
    # The AOT subset's results sit in a folder of their own under the cache, behind a guard of
    # their own: a lane that runs no AOT sweep does not build test_aot_subset to hash it.
    if(TARGET test_aot_subset)
        set(_aot_identity ${DAS_LANE_STAMP_DIR}/aot_binary_identity.txt)
        add_custom_target(dastest_aot_cache_guard
            COMMAND ${CMAKE_COMMAND} -E sha256sum $<TARGET_FILE:test_aot_subset> > ${_aot_identity}
            COMMAND ${CMAKE_COMMAND} -DNEW=${_aot_identity} -DDIR=${DAS_TEST_AOT_CACHE_DIR}
                    -DENABLED=${DAS_TEST_RESULT_CACHE} -P ${PROJECT_SOURCE_DIR}/cmake/dastest_cache_guard.cmake
            COMMAND ${CMAKE_COMMAND} -E make_directory ${DAS_TEST_AOT_CACHE_DIR}
            COMMAND ${CMAKE_COMMAND} -E copy ${_aot_identity} ${DAS_TEST_AOT_CACHE_DIR}/binary_identity.txt)
        add_dependencies(dastest_aot_cache_guard dastest_cache_guard test_aot_subset)
    endif()
endif()
foreach(_t check_lint_tree check_lint_dasllama check_vulkan run_tests_vulkan run_tests_imgui_integration
        build_site_wasm check_site_wasm check_playground_samples run_imgui2rst run_vulkan2rst)
    if(TARGET ${_t} AND _das_shared_modules)
        add_dependencies(${_t} ${_das_shared_modules})
    endif()
endforeach()

if(DAS_PGO AND NOT DAS_PGO_INSTRUMENT)
    function(DAS_TRAIN_BEFORE_BUILD dir)
        get_property(_targets DIRECTORY ${dir} PROPERTY BUILDSYSTEM_TARGETS)
        foreach(_t ${_targets})
            get_target_property(_type ${_t} TYPE)
            if(_type MATCHES "^(EXECUTABLE|SHARED_LIBRARY|MODULE_LIBRARY|STATIC_LIBRARY|OBJECT_LIBRARY)$")
                add_dependencies(${_t} das_pgo_profile)
                get_target_property(_srcs ${_t} SOURCES)
                list(FILTER _srcs EXCLUDE REGEX "^\\$<")
                set_property(SOURCE ${_srcs} TARGET_DIRECTORY ${_t} APPEND PROPERTY OBJECT_DEPENDS ${DAS_BOOTSTRAP_DIR}/das.profdata)
            endif()
        endforeach()
        get_property(_dirs DIRECTORY ${dir} PROPERTY SUBDIRECTORIES)
        foreach(_d ${_dirs})
            DAS_TRAIN_BEFORE_BUILD(${_d})
        endforeach()
    endfunction()
    DAS_TRAIN_BEFORE_BUILD(${PROJECT_SOURCE_DIR})
endif()
