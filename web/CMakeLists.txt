cmake_minimum_required (VERSION 3.24)
project (DAS)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

option(DAS_FLEX_BISON_DISABLED "Disable FLEX/BISON stage" ON)
option(DAS_CLANG_BIND_DISABLED "Disable dasClangBind (libclang bindings, C/C++ parsing)" ON)
option(DAS_LLVM_DISABLED "Disable dasLLVM (llvm bindings)" ON)
option(DAS_CUDA_DISABLED "Disable dasCUDA (a browser has no CUDA driver)" ON)
option(DAS_HV_DISABLED "Disable dasHV (websokets,http server and client)" ON)
# dasGLFW + dasOpenGL are ENABLED on web: dasGLFW binds glfw* at link-time (emcc
# -sUSE_GLFW=3 supplies the symbols; the module's CMakeLists takes its EMSCRIPTEN
# branch — no GLFW source build), and dasOpenGL's gl* late-externs resolve via
# emscripten_webgl_get_proc_address (gate (b), module_builtin_dasbind.cpp). This is
# the WebGL2/GL-on-the-web rail.
option(DAS_GLFW_DISABLED "Disable dasGLFW (GLFW window for graphics apps)" OFF)
# dasAudio ENABLED on web: miniaudio's emscripten backend uses the Web Audio API
# (ScriptProcessorNode), whose audio callback runs on the main thread — so the
# whole strudel/audio stack runs single-threaded (no -pthread / SharedArrayBuffer).
# strudel's main-thread playback mode (strudel_tick) is non-blocking; the device
# callback and strudel_tick are the same thread. Statically linked into
# daslang_static; the audio/strudel .das halves are embedded below.
option(DAS_AUDIO_DISABLED "Disable dasAudio (Miniaudio sound library)" OFF)
option(DAS_STDDLG_DISABLED "Disable dasStdDlg (File new,open,save etc dialogs)" ON)
# dasStbImage ENABLED on web: opengl_boost requires `stbimage` (and opengl_ttf
# requires stbimage/stbimage_ttf) for texture/font loading. It vendors pure stb
# headers (no system deps) so it cross-compiles to wasm cleanly.
option(DAS_STBIMAGE_DISABLED "Disable dasStbImage (StbImage bindings, image loading and saving)" OFF)

option(DAS_PUGIXML_DISABLED "Disable dasPUGIXML (xml parsing library)" ON)
option(DAS_SQLITE_DISABLED "Disable dasSQLITE (sqlite3 library)" ON)

add_compile_options(-msimd128)
add_compile_options(-mnontrapping-fptoint)
# vecmath's wasm backend (include/vecmath/dag_vecMath_wasm.h) selects itself on __wasm_simd128__; no -msse* compat layer is needed.
# modules/dasLLVM/ARCHITECTURE_TARGET_FEATURES.md#wasm-feature-string
option(DAS_WASM_RELAXED_SIMD "Build wasm output with relaxed SIMD (fused v_madd; Safari refuses a module with any relaxed opcode)" OFF)
if(DAS_WASM_RELAXED_SIMD)
    add_compile_options(-mrelaxed-simd)
endif()

# wasm64 (memory64): 8-byte pointers. With a 64-bit host, host-ptr-size ==
# target-ptr-size, so the JIT/AOT cross-compile bakes correct layouts (no
# pointer-width mismatch). Build the runtime archive with this ON and point
# DAS_WEB_OUTPUT_DIR at a separate dir (e.g. web/output64) so it does not
# collide with the wasm32 archive — they are ABI-incompatible. Archives compile
# -sMEMORY64=1; every link (this file's, dasLLVM link_wasm, daspkg release wasm)
# passes -sMEMORY64=2: 8-byte pointers over a 32-bit memory, so engines without
# memory64 (WebKit) run it.
option(DAS_WASM_MEMORY64 "Build wasm output for memory64 (8-byte pointers)" OFF)
if(DAS_WASM_MEMORY64)
    add_compile_options(-sMEMORY64=1)
    add_link_options(-sMEMORY64=2)
endif()

# Threads: build the runtime/modules with -pthread so std::thread (new_thread,
# JobQue workers, parallel_for) map to real Web Workers backed by SharedArrayBuffer.
# ABI-incompatible with a non-pthread build (TLS model, shared memory, +atomics),
# so it MUST go to a separate DAS_WEB_OUTPUT_DIR (e.g. web/output64mt) and the
# das→wasm cross-compile object must add +atomics,+bulk-memory to match
# (llvm_jit_common.das write_wasm). The serving page must send COOP same-origin +
# COEP require-corp for the SharedArrayBuffer to instantiate. Verified that
# -sMEMORY64=1 -pthread -fwasm-exceptions all coexist in emsdk 5.0.7 (probe).
option(DAS_WASM_PTHREADS "Build wasm output with -pthread (real worker threads, needs SharedArrayBuffer/COOP+COEP)" OFF)
if(DAS_WASM_PTHREADS)
    add_compile_options(-pthread)
    # -sSHARED_MEMORY pins initial memory (no auto-grow at startup), so it must be
    # large enough for daslang's static data + embedded daslib (~55MB). 128MB gives
    # headroom; ALLOW_MEMORY_GROWTH still lets the heap grow past it at runtime.
    add_link_options(-pthread -sPTHREAD_POOL_SIZE=16 -sINITIAL_MEMORY=134217728)
    # The AudioWorklet is a Wasm Worker (not a pthread): a contended pthread_mutex futex-aborts it.
    # __wrap_emscripten_futex_wait (in libDaScript_runtime) busy-polls the worklet instead. Mirror the
    # daspkg release-wasm link (utils/daspkg/commands.das) so CMake-built threaded web apps get it too.
    add_link_options(-Wl,--wrap=emscripten_futex_wait)
    # AudioWorklet backend for dasAudio (mixer on the dedicated audio thread).
    # WASM_WORKERS backs the worklet thread; AUDIO_WORKLET enables the API. No
    # -sASYNCIFY (incompatible with -fwasm-exceptions) — the non-blocking
    # ma_device_init patch removes the only code that needed it. Matched by
    # MA_ENABLE_AUDIO_WORKLETS on libDasModuleAudio (modules/dasAudio/CMakeLists).
    add_link_options(-sAUDIO_WORKLET=1 -sWASM_WORKERS=1)
endif()

# Modern wasm EH (try_table/exnref). DAS_ENABLE_EXCEPTIONS routes daslang
# error paths through C++ throw instead of setjmp/longjmp.
add_compile_options(-fwasm-exceptions -sWASM_LEGACY_EXCEPTIONS=0)
add_link_options(-fwasm-exceptions -sWASM_LEGACY_EXCEPTIONS=0)
add_compile_definitions(DAS_ENABLE_EXCEPTIONS _EMSCRIPTEN_VER)

add_link_options(
    # Default STACK_SIZE is 64KB, not enough for daslang.
    -sSTACK_SIZE=4MB
    -sEXPORTED_RUNTIME_METHODS=callMain,FS
    # INVOKE_RUN needed to disable running daslang on initialization
    # (it will print help message and exit).
    -sINVOKE_RUN=0
    # NODEFS required for mounting the host filesystem in Node.js tests.
    -sFORCE_FILESYSTEM=1
    -lnodefs.js
    # Allow heap to grow beyond the default 16MB cap.
    -sALLOW_MEMORY_GROWTH=1
)

# WebGL2 / GLFW link profile for the GL-on-the-web rail.
#   -sUSE_GLFW=3                 emcc's JS reimplementation of the GLFW3 API (canvas/DOM/WebGL);
#                               supplies the glfw* symbols dasGLFW binds at link time.
#   -sFULL_ES3 / MAX_WEBGL=2    GLES3/WebGL2 emulation — the WebGL2 portable floor (no compute/SSBO).
#   -sGL_ENABLE_GET_PROC_ADDRESS emscripten_webgl_get_proc_address (gate (b)) — how dasOpenGL's
#                               gl* late-externs resolve on wasm. Default-on, set explicitly.
# Only daslang_static (Model A interpreter-in-wasm) links in this scope; the standalone
# cross-compiled examples are linked by the host daslang and are unaffected.
add_link_options(
    -sUSE_GLFW=3
    -sFULL_ES3=1
    -sMAX_WEBGL_VERSION=2
    -sGL_ENABLE_GET_PROC_ADDRESS=1
)
# embed daslang standard library into wasm binary.
# SHELL: keeps the --embed-file + path pair atomic — without it, CMake folds
# repeated --embed-file flags into one token (drops the second), so the second
# directory becomes a positional arg to em++ and the embed silently fails.
add_link_options("SHELL:--embed-file ${CMAKE_CURRENT_SOURCE_DIR}/../daslib@daslib")
# Exclude modules whose native dependencies are not linked in the WASM build.
# spoof + its only consumer linked_list both require peg/peg (dasPEG module),
# which is not linked here. Embedding them gives users a confusing
# "module peg/peg not found" compile error; better to fail at the require
# itself with "module not found".
add_link_options("SHELL:--exclude-file */daslib/spoof.das")
add_link_options("SHELL:--exclude-file */daslib/linked_list.das")
# Build residue inside the embedded source trees is not source: the AOT emitter's C++ under
# _aot_generated/ and the JIT's .cache/daslang/ caches land beside the .das files in a
# working checkout and outweigh them twenty to one (daslib: 3.6 MB of .das against 50 MB of
# generated C++ and 45 MB of cache). Every embedded tree in this scope carries the exclusion.
add_link_options("SHELL:--exclude-file */_aot_generated/*")
add_link_options("SHELL:--exclude-file */.cache/*")
add_link_options("SHELL:--exclude-file */.jitted_scripts/*")
add_link_options("SHELL:--exclude-file */_llvm_aot_generated/*")
# embed dastest runner so the playground's Test button can invoke
# /dastest/dastest.das against user-authored [test] functions.
add_link_options("SHELL:--embed-file ${CMAKE_CURRENT_SOURCE_DIR}/../dastest@dastest")

# Embed the GL module .das source trees so the interpreter-in-wasm can `require`
# them at runtime (the native fs resolver looks for
# getDasRoot()/modules/<dir>/<subdir>/<name>.das — fs_file_info.cpp). The native
# C++ bindings (libDasModuleGlfw, dasOpenGL) are linked in; these are the matching
# .das halves. Mounted at /modules/<dir>/<subdir> to mirror the desktop layout.
#   glfw/glfw_boost, glfw/glfw_live           -> modules/dasGlfw/dasglfw
#   opengl/*, live/opengl_live                -> modules/dasOpenGL/opengl
#   glsl/glsl_opengl                          -> modules/dasOpenGL/glsl
#   glsl/glsl_common, glsl/glsl_internal      -> modules/dasGlsl/glsl
add_link_options("SHELL:--embed-file ${CMAKE_CURRENT_SOURCE_DIR}/../modules/dasGlfw/dasglfw@modules/dasGlfw/dasglfw")
add_link_options("SHELL:--embed-file ${CMAKE_CURRENT_SOURCE_DIR}/../modules/dasOpenGL/opengl@modules/dasOpenGL/opengl")
add_link_options("SHELL:--embed-file ${CMAKE_CURRENT_SOURCE_DIR}/../modules/dasOpenGL/glsl@modules/dasOpenGL/glsl")
add_link_options("SHELL:--embed-file ${CMAKE_CURRENT_SOURCE_DIR}/../modules/dasGlsl/glsl@modules/dasGlsl/glsl")
#   stbimage, stbimage/stbimage_boost, stbimage/stbimage_ttf -> modules/dasStbImage/stbimage
add_link_options("SHELL:--embed-file ${CMAKE_CURRENT_SOURCE_DIR}/../modules/dasStbImage/stbimage@modules/dasStbImage/stbimage")
# Embed the HUD font so cache_font("{get_das_root()}/modules/dasStbImage/fonts/
# droidsansmono.ttf") resolves in the interpreter. opengl_ttf asserts a non-empty
# font bitmap, so a missing .ttf kills the script in init() — that is why the
# arcanoid/pac-man playground samples (and any TTF-using example) showed a black
# canvas. Mounted at /modules/dasStbImage/fonts: get_das_root() is "." on wasm and
# the MEMFS cwd is "/", so the loader's "./modules/..." resolves to the embed.
add_link_options("SHELL:--embed-file ${CMAKE_CURRENT_SOURCE_DIR}/../modules/dasStbImage/fonts@modules/dasStbImage/fonts")

# Embed the dasGLTF .das source tree (a pure-daslang glTF 2.0 loader — no native
# library; its dependencies stbimage / json_boost / base64 / fio / opengl / glsl are
# already embedded or linked above). The native fs resolver looks for
# getDasRoot()/modules/dasGLTF/gltf/<name>.das, so mount at /modules/dasGLTF/gltf.
# Used by the OpenGL glTF PBR capstone playground card (gl_12_gltf).
add_link_options("SHELL:--embed-file ${CMAKE_CURRENT_SOURCE_DIR}/../modules/dasGLTF/gltf@modules/dasGLTF/gltf")

# Embed the dasAudio .das source trees (the matching halves of the statically
# linked libDasModuleAudio). The native fs resolver looks for
# getDasRoot()/modules/dasAudio/<subdir>/<name>.das (fs_file_info.cpp,
# NATIVE_MODULE), so mount them at /modules/dasAudio/<subdir> to mirror desktop.
#   audio/audio_boost, audio/audio_wav        -> modules/dasAudio/audio
#   strudel/*                                 -> modules/dasAudio/strudel
add_link_options("SHELL:--embed-file ${CMAKE_CURRENT_SOURCE_DIR}/../modules/dasAudio/audio@modules/dasAudio/audio")
add_link_options("SHELL:--embed-file ${CMAKE_CURRENT_SOURCE_DIR}/../modules/dasAudio/strudel@modules/dasAudio/strudel")

# The imgui family bound into the interpreter — the furier + path_tracer_lab
# playground cards run their .das in the interpreter-in-wasm. dasImgui is in-tree;
# dasImguiImplot / dasImguiNodeEditor are still external (cloned into modules/;
# fresh clone = no .daspkg_standalone marker) and the root modules glob absorbs
# their both-worlds CMakeLists: the superbuild branch registers the C++ modules +
# `imgui/<name>` boost paths and builds the static archives from source in-build
# (linked into daslang_static via DAS_MODULES_LIBS — no prebuilt-archive wiring
# — dasImgui's own superbuild branch does the same in-tree). Here we embed
# the matching .das halves at the paths the superbuild registrations resolve
# (modules/<dir>/<subfolder>/<name>.das), plus the harness font and the dasLiveHost
# live/* halves the imgui harness requires (in-tree, registered but not embedded
# otherwise). Each gate mirrors the root glob's marker check so a daspkg-installed
# (standalone-built) checkout is not half-embedded.
SET(_ext_modules_dir "${CMAKE_CURRENT_SOURCE_DIR}/../modules")
IF(EXISTS "${_ext_modules_dir}/dasImgui" AND NOT EXISTS "${_ext_modules_dir}/dasImgui/.daspkg_standalone")
    MESSAGE(STATUS "web: embedding dasImgui widgets + font into daslang_static")
    add_link_options("SHELL:--embed-file ${_ext_modules_dir}/dasImgui/widgets@modules/dasImgui/widgets")
    add_link_options("SHELL:--embed-file ${_ext_modules_dir}/dasImgui/font/JetBrainsMono-Regular.ttf@modules/dasImgui/font/JetBrainsMono-Regular.ttf")
    add_link_options("SHELL:--embed-file ${_ext_modules_dir}/dasLiveHost/live@modules/dasLiveHost/live")
ENDIF()
IF(EXISTS "${_ext_modules_dir}/dasImguiImplot" AND NOT EXISTS "${_ext_modules_dir}/dasImguiImplot/.daspkg_standalone")
    MESSAGE(STATUS "web: embedding dasImguiImplot daslib into daslang_static")
    add_link_options("SHELL:--embed-file ${_ext_modules_dir}/dasImguiImplot/daslib@modules/dasImguiImplot/daslib")
ENDIF()
IF(EXISTS "${_ext_modules_dir}/dasImguiNodeEditor" AND NOT EXISTS "${_ext_modules_dir}/dasImguiNodeEditor/.daspkg_standalone")
    MESSAGE(STATUS "web: embedding dasImguiNodeEditor daslib into daslang_static")
    add_link_options("SHELL:--embed-file ${_ext_modules_dir}/dasImguiNodeEditor/daslib@modules/dasImguiNodeEditor/daslib")
ENDIF()

IF(DEFINED DAS_CONFIG_INCLUDE_DIR)
    INCLUDE_DIRECTORIES(${DAS_CONFIG_INCLUDE_DIR})
ENDIF()

set_property(GLOBAL PROPERTY USE_FOLDERS ON)

set(DAS_WEB_OUTPUT_DIR ${CMAKE_CURRENT_SOURCE_DIR}/output
    CACHE PATH "Directory where daslang.wasm and web UI assets are written")

add_subdirectory(.. ${CMAKE_BINARY_DIR}/daslang_src EXCLUDE_FROM_ALL)
# All we need in web is daslang_static.wasm.
set_target_properties(daslang_static PROPERTIES
    EXCLUDE_FROM_ALL FALSE
    RUNTIME_OUTPUT_DIRECTORY ${DAS_WEB_OUTPUT_DIR})

# Pin EVERY wasm archive into web/output/lib. The root CMakeLists resets
# CMAKE_ARCHIVE_OUTPUT_DIRECTORY inside the subdirectory scope to the repo's
# lib/ — shared with the native build, so each build silently overwrites the
# other's archives and the loser's next link dies on foreign object format
# ("archive member '/' not a mach-o file" natively; a wasm-ld reject here).
# dasLLVM (link_wasm) auto-locates the runtime archive from this path.
function(das_pin_wasm_archives dir)
    get_property(_subdirs DIRECTORY ${dir} PROPERTY SUBDIRECTORIES)
    foreach(_sub ${_subdirs})
        das_pin_wasm_archives(${_sub})
    endforeach()
    get_property(_targets DIRECTORY ${dir} PROPERTY BUILDSYSTEM_TARGETS)
    foreach(_t ${_targets})
        get_target_property(_type ${_t} TYPE)
        if(_type STREQUAL "STATIC_LIBRARY")
            set_target_properties(${_t} PROPERTIES
                ARCHIVE_OUTPUT_DIRECTORY ${DAS_WEB_OUTPUT_DIR}/lib)
        endif()
    endforeach()
endfunction()
das_pin_wasm_archives(${CMAKE_CURRENT_SOURCE_DIR}/..)
set_target_properties(libDaScript_runtime PROPERTIES
    EXCLUDE_FROM_ALL FALSE)

# Copy web UI assets to output at build time. The OpenGL deferred-shading sample
# fetches mesh + PBR textures from tutorials/_assets/ at runtime (see its
# .das.assets.json manifest + main.js preloadSampleAssets); stage them at the
# repo-relative path the manifest names so the playground can fetch them.
add_custom_target(copy_web_ui ALL
    COMMAND ${CMAKE_COMMAND} -E copy_directory
        ${CMAKE_CURRENT_SOURCE_DIR}/examples/ui
        ${DAS_WEB_OUTPUT_DIR}
    COMMAND ${CMAKE_COMMAND} -E copy_directory
        ${CMAKE_CURRENT_SOURCE_DIR}/../tutorials/_assets
        ${DAS_WEB_OUTPUT_DIR}/tutorials/_assets
    COMMENT "Copying web UI to ${DAS_WEB_OUTPUT_DIR}"
)

# Stage everything site/playground/ needs for local-dev preview:
#   - vendored UI sources (main.js/css, jquery)        from web/examples/ui/src/
#   - sample bundles (data.json, hello.das, ...)       from web/examples/ui/samples/
#   - WASM artifact (daslang_static.{js,wasm})         from daslang_static target
# Files land alongside the committed site/playground/index.html + forge-skin.css
# + playground-*.js. The destination dir is .gitignore'd for these artifacts —
# see site/.gitignore. After `ninja`, `cd site && python3 -m http.server 8000`
# serves /playground/ with no extra cp.
set(SITE_PLAYGROUND_DIR ${CMAKE_CURRENT_SOURCE_DIR}/../site/playground)
set(SITE_FILES_WASM_DIR ${CMAKE_CURRENT_SOURCE_DIR}/../site/files/wasm)
add_custom_target(stage_site_playground ALL
    COMMAND ${CMAKE_COMMAND} -E copy_directory
        ${CMAKE_CURRENT_SOURCE_DIR}/examples/ui/src
        ${SITE_PLAYGROUND_DIR}
    COMMAND ${CMAKE_COMMAND} -E copy_directory
        ${CMAKE_CURRENT_SOURCE_DIR}/examples/ui/samples
        ${SITE_PLAYGROUND_DIR}/samples
    # The dasImgui showcase samples (furier, path_tracer_lab) are generated from the canonical
    # examples/graphics sources — no committed copies. Must run AFTER the samples copy_directory
    # above (which would otherwise overwrite them). data.json lists them; they only run in the
    # threaded daslang_static interpreter (imgui family cloned into modules/ + DAS_WASM_PTHREADS).
    COMMAND ${CMAKE_COMMAND}
        -DREPO=${CMAKE_CURRENT_SOURCE_DIR}/..
        -DDEST=${SITE_PLAYGROUND_DIR}/samples/examples
        -P ${CMAKE_CURRENT_SOURCE_DIR}/stage_playground_imgui_samples.cmake
    COMMAND ${CMAKE_COMMAND} -E copy_directory
        ${CMAKE_CURRENT_SOURCE_DIR}/../tutorials/_assets
        ${SITE_PLAYGROUND_DIR}/tutorials/_assets
    COMMAND ${CMAKE_COMMAND} -E copy
        ${DAS_WEB_OUTPUT_DIR}/daslang_static.js
        ${DAS_WEB_OUTPUT_DIR}/daslang_static.wasm
        ${SITE_PLAYGROUND_DIR}/
    COMMAND ${CMAKE_COMMAND} -E make_directory ${SITE_FILES_WASM_DIR}
    COMMAND ${CMAKE_COMMAND} -E copy
        ${DAS_WEB_OUTPUT_DIR}/daslang_static.js
        ${DAS_WEB_OUTPUT_DIR}/daslang_static.wasm
        ${SITE_FILES_WASM_DIR}/
    DEPENDS daslang_static
    COMMENT "Staging site/playground/ and site/files/wasm/ for local-dev preview"
)

# Host daslang sub-build (outer is emsdk), drives .das→.wasm cross-compile.
include(ExternalProject)
find_program(DAS_WASMTIME wasmtime)
set(_repo ${CMAKE_CURRENT_SOURCE_DIR}/..)

# DAS_HOST_DASLANG_OVERRIDE: reuse a pre-built host daslang (with dasLLVM + the
# glfw/opengl shared modules) instead of building one here via ExternalProject.
# CI (pages.yml) builds ONE games-capable host and points BOTH the game release
# (daspkg release wasm) and this compute cross-compile at it — so the two don't
# clobber bin/daslang with different configs, and the host is built once. Leave
# unset locally to auto-build a tooling host (LLVM on, glfw off — compute only).
if(DAS_HOST_DASLANG_OVERRIDE)
    set(DAS_HOST_DASLANG ${DAS_HOST_DASLANG_OVERRIDE})
    add_custom_target(host_daslang)   # no-op so `DEPENDS host_daslang` resolves to the prebuilt binary
else()
    find_program(DAS_HOST_CC  NAMES clang gcc   REQUIRED)
    find_program(DAS_HOST_CXX NAMES clang++ g++ REQUIRED)
    set(_host_compiler_args)
    set(_host_abi_args)
    if(NOT CMAKE_HOST_WIN32)
        set(_host_compiler_args
            -DCMAKE_C_COMPILER:FILEPATH=${DAS_HOST_CC}
            -DCMAKE_CXX_COMPILER:FILEPATH=${DAS_HOST_CXX})
        # Match the wasm TARGET's C++ ABI so cross-compiled handled-type layouts
        # (Context, jobque, std::string-bearing structs) bake identically. The
        # emscripten target is libc++ + C++ exceptions (-fwasm-exceptions +
        # DAS_ENABLE_EXCEPTIONS, top of this file); the default Linux host is
        # libstdc++ + setjmp, whose std::string (32 vs 24) / std::mutex (80 vs 40)
        # / exception layouts diverge -> the JIT bakes wrong handled-type offsets
        # and sizes. Building the cross-compile host libc++ + DAS_ENABLE_EXCEPTIONS
        # makes host==target layout (verified: drops handled-type divergence to
        # zero on every runtime-live type; only the compiler-only Program residual
        # remains). _LIBCPP_DISABLE_DEPRECATION_WARNINGS keeps -Werror happy with
        # libc++ deprecations (codecvt_utf8 in dasUnitTest).
        # -stdlib=libc++ requires clang; the find_program above prefers clang but
        # can fall back to gcc, which rejects -stdlib=libc++. Only apply the libc++
        # ABI args when the host compiler is clang; otherwise warn that the layouts
        # may diverge (degraded but builds) rather than hard-failing the sub-build.
        if(DAS_HOST_CXX MATCHES "clang")
            set(_host_abi_args
                "-DCMAKE_CXX_FLAGS:STRING=-stdlib=libc++ -D_LIBCPP_DISABLE_DEPRECATION_WARNINGS"
                "-DDAS_CPP_EXCEPTIONS=ON"
                "-DCMAKE_EXE_LINKER_FLAGS:STRING=-stdlib=libc++"
                "-DCMAKE_SHARED_LINKER_FLAGS:STRING=-stdlib=libc++")
        else()
            message(WARNING "host_daslang: clang not found (using ${DAS_HOST_CXX}); building the wasm cross-compile host with the default stdlib + setjmp — handled-type layouts may diverge from the libc++ emscripten target. Install clang for ABI parity.")
        endif()
    endif()
    ExternalProject_Add(host_daslang
        EXCLUDE_FROM_ALL TRUE
        SOURCE_DIR       ${CMAKE_CURRENT_SOURCE_DIR}/..
        INSTALL_COMMAND  ""
        BUILD_BYPRODUCTS ${CMAKE_CURRENT_SOURCE_DIR}/../bin/daslang
        STEP_TARGETS     build
        CMAKE_CACHE_ARGS -DCMAKE_TOOLCHAIN_FILE:STRING=
                         ${_host_compiler_args}
                         ${_host_abi_args}
                         -DCMAKE_BUILD_TYPE:STRING=Release
                         -DDAS_LLVM_DISABLED:BOOL=OFF
                         -DDAS_PUGIXML_DISABLED:BOOL=OFF
                         # dasGlfw pulls find_package(OpenGL REQUIRED) at configure
                         # time. This auto-built sub-build is tooling-only (drives
                         # .das→wasm codegen via dasLLVM — no graphics needed).
                         -DDAS_GLFW_DISABLED:BOOL=ON
                         -DDAS_HV_DISABLED:BOOL=ON
        BUILD_COMMAND    ${CMAKE_COMMAND} --build <BINARY_DIR> --target daslang --parallel)
    set(DAS_HOST_DASLANG ${_repo}/bin/daslang)
    # The host build runs its own job pool, so no em++ compile runs beside it: the two pools would add up.
    if(DAS_WASM_MEMORY64)
        add_dependencies(libDaScript_runtime host_daslang)
    endif()
endif()

# Cross-compile web playground example scripts to wasm via the host daslang.
set(_web_ex_src ${CMAKE_CURRENT_SOURCE_DIR}/examples/ui/samples/examples)
set(_web_ex_out ${DAS_WEB_OUTPUT_DIR}/samples/examples)

add_custom_target(all_wasm)
set(_wasm_run_cmds)
# Compute playground samples cross-compile to wasm64 ONLY. wasm32 cross-compile is
# unsupported: the 64-bit host bakes 8-byte-pointer layouts the wasm32 runtime reads
# as 4 — these samples only ever "worked" at wasm32 by dodging that bug class. So the
# whole cross-compile is gated on DAS_WASM_MEMORY64 (the web/build64 config). The
# default wasm32 web build ships only daslang_static, which interprets these same .das
# sources on-target (no host-baked layouts, nothing to dodge).
#
# Each name maps to web/examples/ui/samples/examples/<name>.das. Names match
# the bench `name` slug emitted by dasProfile (and the playground `?example=`
# URL param), with hyphens replaced by underscores (`spectral-norm` →
# `spectral_norm`) so they're valid CMake target stems.
if(DAS_WASM_MEMORY64)
    foreach(ex hello loop func table_sort f2s tree
            dict sha256 exp f2i fib_loop fib_recursive mandelbrot
            nbodies particles primes queen spectral_norm)
        add_custom_command(OUTPUT ${_web_ex_out}/${ex}.wasm
            COMMAND ${CMAKE_COMMAND} -E make_directory ${_web_ex_out}
            COMMAND ${DAS_HOST_DASLANG} -exe -output ${_web_ex_out}/${ex}
                    ${_web_ex_src}/${ex}.das --
                    --jit-target=wasm64-unknown-emscripten
                    --jit-runtime-lib=$<TARGET_FILE:libDaScript_runtime>
            DEPENDS ${_web_ex_src}/${ex}.das host_daslang libDaScript_runtime
            WORKING_DIRECTORY ${_repo}
            COMMENT "Cross-compile ${ex} → wasm64" VERBATIM)
        add_custom_target(${ex}_web_wasm DEPENDS ${_web_ex_out}/${ex}.wasm)
        add_dependencies(all_wasm ${ex}_web_wasm)
        if(DAS_WASMTIME)
            list(APPEND _wasm_run_cmds
                COMMAND ${CMAKE_COMMAND} -E echo "=== ${ex}.wasm ==="
                COMMAND ${DAS_WASMTIME} -W exceptions=y -W memory64=y ${_web_ex_out}/${ex}.wasm)
        endif()
    endforeach()
endif()

if(DAS_WASMTIME)
    add_custom_target(run_wasm_examples
        ${_wasm_run_cmds}
        DEPENDS all_wasm
        COMMENT "Run cross-compiled wasm64 examples under wasmtime")
endif()

# Stage example .wasm into site/playground for local-dev preview (gitignored).
# make_directory _web_ex_out first so copy_directory is a clean no-op when the
# foreach produced nothing (non-memory64 build).
if(DEFINED ENV{EMSDK_NODE})
    set(DAS_WEB_NODE $ENV{EMSDK_NODE})
elseif(EXISTS "${EMSCRIPTEN_ROOT_PATH}/em-config")
    execute_process(COMMAND "${EMSCRIPTEN_ROOT_PATH}/em-config" NODE_JS
        OUTPUT_VARIABLE DAS_WEB_NODE OUTPUT_STRIP_TRAILING_WHITESPACE)
endif()
if(NOT DAS_WEB_NODE)
    find_program(DAS_WEB_NODE NAMES node REQUIRED)
endif()
add_custom_target(run_web_tests
    COMMAND ${DAS_WEB_NODE} --experimental-wasm-exnref test/dastest_wasm.js ../ ${DAS_WEB_OUTPUT_DIR}
    COMMAND ${DAS_WEB_NODE} --experimental-wasm-exnref ${DAS_WEB_OUTPUT_DIR}/tests/test_vecmath_native.js
    COMMAND ${DAS_WEB_NODE} --experimental-wasm-exnref ${DAS_WEB_OUTPUT_DIR}/tests/test_vecmath_scalar.js
    COMMAND ${DAS_WEB_NODE} --experimental-wasm-exnref ${DAS_WEB_OUTPUT_DIR}/tests/test_vecmath_unfused.js
    WORKING_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}
    COMMENT "Running tests/language and the vecmath battery under node")
foreach(_t daslang_static test_vecmath_native test_vecmath_scalar test_vecmath_unfused)
    if(TARGET ${_t})
        add_dependencies(run_web_tests ${_t})
    endif()
endforeach()

# tests/ARCHITECTURE.md#math-bits-strict
set(_web_math_rows ${CMAKE_CURRENT_BINARY_DIR}/math_bits_rows)
set(_web_daslang ${DAS_WEB_NODE} --experimental-wasm-exnref test/daslang_wasm.js ../ ${DAS_WEB_OUTPUT_DIR} ${_web_math_rows})
add_custom_target(run_web_math_tests
    COMMAND ${CMAKE_COMMAND} -E rm -rf ${_web_math_rows}
    COMMAND ${CMAKE_COMMAND} -E make_directory ${_web_math_rows}
    COMMAND ${_web_daslang} /repo/dastest/dastest.das -- --color --timeout=0 --test /repo/tests/math/strict_math.das
    COMMAND ${_web_daslang} -no-module-cache /repo/tests/math_bits/_program_strict.das -- interpreted /scratch
    COMMAND ${CMAKE_COMMAND} -E md5sum ${_web_math_rows}/in_x.v1.f32
    COMMAND ${_web_daslang} /repo/tests/math_bits/_compare.das -- --dumped /scratch
    WORKING_DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}
    COMMENT "Running the strict math tests and comparing the strict rows with _strict_bits.txt under node")
if(TARGET daslang_static)
    add_dependencies(run_web_math_tests daslang_static)
endif()

add_custom_target(stage_site_playground_wasm
    COMMAND ${CMAKE_COMMAND} -E make_directory ${_web_ex_out}
    COMMAND ${CMAKE_COMMAND} -E make_directory ${_repo}/site/playground/samples/examples
    COMMAND ${CMAKE_COMMAND} -E copy_directory ${_web_ex_out} ${_repo}/site/playground/samples/examples
    DEPENDS all_wasm
    COMMENT "Staging wasm64 example .wasm into site/playground/")
