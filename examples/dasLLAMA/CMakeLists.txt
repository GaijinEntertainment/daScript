### dasLLAMA AOT host: the daslang command-line binary with the engine's CPU modules compiled
### to C++ ahead of time and linked in - the portable tier without the JIT.
###
###   cmake --build build --target dasllama_aot
###
### Opt-in (EXCLUDE_FROM_ALL): ~90 AOT TUs. The GPU tiers, the LLVM IR generators and the
### exchange server are not AOT'd - they interpret as scaffolding (the Vulkan classes alone
### emit 40 MB of C++), and a call from AOT'd code into them is inlined C++ regardless.
###
### The same target exists in the wasm64 web build (web/CMakeLists.txt adds this tree as a
### subdirectory): the repo's HOST daslang generates the C++ (the `daslang` target is a .wasm
### there), em++ compiles it, and the engine's das files embed into MEMFS beside daslib -
### web/output64/dasllama_aot.{js,wasm}, driven by examples/dasLLAMA/wasm/run_node.js. No
### LLVM module is embedded, so `require ?llvm` is false and nothing in it is JIT-stamped.
### wasm32 is out: the host bakes 8-byte-pointer layouts into the generated C++.

IF(DAS_LLAMA_INCLUDED AND NOT ${DAS_AOT_EXAMPLES_DISABLED} AND NOT (WIN32 AND CMAKE_SIZEOF_VOID_P EQUAL 4) AND NOT (EMSCRIPTEN AND NOT DAS_WASM_MEMORY64))
    if(EMSCRIPTEN)
        if(DEFINED DAS_HOST_DASLANG_OVERRIDE)
            set(DASLLAMA_AOT_TOOL ${DAS_HOST_DASLANG_OVERRIDE})
        else()
            set(DASLLAMA_AOT_TOOL ${PROJECT_SOURCE_DIR}/bin/daslang)
        endif()
    else()
        set(DASLLAMA_AOT_TOOL daslang)
    endif()

    FILE(GLOB DASLLAMA_AOT_ENGINE_FILES RELATIVE ${PROJECT_SOURCE_DIR} CONFIGURE_DEPENDS "modules/dasLLAMA/dasllama/*.das")
    list(FILTER DASLLAMA_AOT_ENGINE_FILES EXCLUDE REGEX "dasllama_(vulkan|metal|math_vulkan|exchange)")
    if(NOT DAS_ACCELERATE_INCLUDED)
        # the Accelerate driver's C++ calls the das_accelerate binding by symbol; without the
        # module (every non-Apple build, wasm included) the guarded require never loads it
        list(FILTER DASLLAMA_AOT_ENGINE_FILES EXCLUDE REGEX "dasllama_math_accelerate")
    endif()

    # the daslib modules the CPU path calls at run time that libDaScriptAot does not carry
    SET(DASLLAMA_AOT_DASLIB_FILES
        daslib/aarch64_neon.das
        daslib/x64_avx.das
        daslib/x64_amx.das
        daslib/f16_cvt.das
        daslib/fp4_cvt.das
        daslib/jobque_boost.das
        daslib/jobque_profile.das
        daslib/fio.das
        daslib/array_boost.das
        daslib/math_bits.das
        daslib/sha_256.das
        daslib/archive.das
        daslib/clargs.das
        daslib/env_registry.das
        daslib/tty.das
        daslib/toml.das
        daslib/safe_addr.das
    )

    # an edit to any engine module changes its dependents' semantic hashes: every engine TU
    # regenerates on every engine edit (the daslib glob is a global dependency already). The
    # generator reads each C++ module's aotRequire out of the loaded shared module, so those
    # are inputs too - a module without the override AOT-disables its whole require closure
    FILE(GLOB DASLLAMA_AOT_ALL_ENGINE_FILES CONFIGURE_DEPENDS "${PROJECT_SOURCE_DIR}/modules/dasLLAMA/dasllama/*.das")
    SET(DAS_AOT_EXTRA_DEPENDS ${DASLLAMA_AOT_ALL_ENGINE_FILES})
    if(NOT EMSCRIPTEN)
        LIST(APPEND DAS_AOT_EXTRA_DEPENDS ${DAS_DYN_MODULES_LIBS})
    endif()
    set(_aot_set dasllama_aot)
    if(EMSCRIPTEN)
        set(_aot_set dasllama_aot_wasm64)
    endif()
    add_custom_target(${_aot_set}_engine)
    SET(DASLLAMA_AOT_ENGINE_GENERATED_SRC)
    DAS_AOT_LIB("${DASLLAMA_AOT_ENGINE_FILES}" DASLLAMA_AOT_ENGINE_GENERATED_SRC ${_aot_set}_engine ${DASLLAMA_AOT_TOOL})
    add_custom_target(${_aot_set}_daslib)
    SET(DASLLAMA_AOT_DASLIB_GENERATED_SRC)
    DAS_AOT_LIB("${DASLLAMA_AOT_DASLIB_FILES}" DASLLAMA_AOT_DASLIB_GENERATED_SRC ${_aot_set}_daslib ${DASLLAMA_AOT_TOOL})
    unset(DAS_AOT_EXTRA_DEPENDS)
    if(EMSCRIPTEN)
        # examples/dasLLAMA/ARCHITECTURE_WASM.md#aot-host-layout
        set(_host_layout_src ${CMAKE_BINARY_DIR}/dasllama_aot_host_layout.cpp)
        add_custom_target(dasllama_aot_host_layout_gen
            COMMAND ${DASLLAMA_AOT_TOOL} ${PROJECT_SOURCE_DIR}/examples/dasLLAMA/wasm/host_layout.das -- ${_host_layout_src}
            BYPRODUCTS ${_host_layout_src}
            WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
            VERBATIM)
        add_library(dasllama_aot_host_layout OBJECT EXCLUDE_FROM_ALL ${_host_layout_src})
        ADD_DEPENDENCIES(dasllama_aot_host_layout_gen host_daslang)
        ADD_DEPENDENCIES(dasllama_aot_host_layout dasllama_aot_host_layout_gen)
        ADD_DEPENDENCIES(${_aot_set}_engine_genaot dasllama_aot_host_layout)
        ADD_DEPENDENCIES(${_aot_set}_daslib_genaot dasllama_aot_host_layout)
        SETUP_CPP11(dasllama_aot_host_layout)
    endif()
    SOURCE_GROUP_FILES("aot generated" DASLLAMA_AOT_ENGINE_GENERATED_SRC)
    SOURCE_GROUP_FILES("aot generated" DASLLAMA_AOT_DASLIB_GENERATED_SRC)

    add_executable(dasllama_aot EXCLUDE_FROM_ALL ${DAS_DASCRIPT_MAIN_SRC}
        ${DASLLAMA_AOT_ENGINE_GENERATED_SRC}
        ${DASLLAMA_AOT_DASLIB_GENERATED_SRC}
    )
    target_sources(dasllama_aot PRIVATE ${PROJECT_SOURCE_DIR}/src/misc/alloc_tracker_overrides.cpp)
    if(EMSCRIPTEN)
        # libDaScriptAot's stubs are generated by the `daslang` target, a .wasm here - the thirteen
        # daslib modules it carries interpret in this host instead (none is on the inference path)
        TARGET_LINK_LIBRARIES(dasllama_aot libDaScript ${SRC_LIBRARIES} ${DAS_MODULES_LIBS})
        ADD_DEPENDENCIES(dasllama_aot ${_aot_set}_engine ${_aot_set}_daslib)
        set_target_properties(dasllama_aot PROPERTIES RUNTIME_OUTPUT_DIRECTORY ${DAS_WEB_OUTPUT_DIR})
        # the engine's das files and its descriptor ride MEMFS beside daslib (the web build embeds
        # daslib and the other module trees for every executable in its scope)
        target_link_options(dasllama_aot PRIVATE
            "SHELL:--embed-file ${PROJECT_SOURCE_DIR}/modules/dasLLAMA/dasllama@modules/dasLLAMA/dasllama"
            "SHELL:--embed-file ${PROJECT_SOURCE_DIR}/modules/dasLLAMA/.das_module@modules/dasLLAMA/.das_module"
            # ENV joins the web build's callMain,FS: the node driver sets the engine's knobs
            # (DASLLAMA_IMAGE=0 - a mint under the wasm identity must not land beside the model)
            -sEXPORTED_RUNTIME_METHODS=callMain,FS,ENV
            # the engine's ~100 AOT TUs carry their type tables as static data on top of the
            # embedded sources: the web build's 128 MB initial heap is short of it (growth stays on)
            -sINITIAL_MEMORY=536870912)
    else()
        TARGET_LINK_LIBRARIES(dasllama_aot libDaScriptAot ${SRC_LIBRARIES} ${DAS_MODULES_LIBS})
        ADD_DEPENDENCIES(dasllama_aot libDaScriptAot ${_aot_set}_engine ${_aot_set}_daslib)
    endif()
    # the engine's AOT TUs include the C++ headers of every module in their require closure
    # (dasAudio's miniaudio, dasMinfft, dasVulkan's volk) - test_aot's dirs and defines plus volk
    target_include_directories(dasllama_aot PRIVATE ${NEED_MODULES_PATH} ${AUDIO_INCLUDE_DIR} ${CIPIC_HRTF_INCLUDE_DIR}
        ${PROJECT_SOURCE_DIR}/modules/dasMinfft/minfft
        ${PROJECT_SOURCE_DIR}/modules/dasVulkan/vendor/volk
        ${PROJECT_SOURCE_DIR}/modules/dasVulkan/vendor/Vulkan-Headers/include)
    target_compile_definitions(dasllama_aot PRIVATE MINFFT_SINGLE HRTF_SAMPLE_RATE=${DAS_AUDIO_SAMPLE_RATE})
    SETUP_CPP11(dasllama_aot)
ENDIF()
