set(NANO_OWN_SRC
    ${NANO_SOURCES_DIR}/src/nano_context.cpp
    ${NANO_SOURCES_DIR}/src/nano_format.cpp
    ${NANO_SOURCES_DIR}/src/nano_nothrow.cpp
    ${NANO_SOURCES_DIR}/src/nano_stubs.cpp
    ${NANO_SOURCES_DIR}/src/nano_string_writer.cpp
)

set(NANO_SHARED_SRC
    ${DASLANG_NANO_ROOT}/src/misc/hal.cpp
    ${DASLANG_NANO_ROOT}/src/misc/memory_model.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/aot_library.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/builtin_array_ops.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/builtin_runtime_ops.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/cpu_supports.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/data_walker.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/debug_info.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/escape_string.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/fused_math.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/fused_math_kernels.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/heap.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/name_lookup.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/runtime_array.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/runtime_iterator.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/runtime_table.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/simulate_gc_pod.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/standalone_ctx_utils.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/strict_math.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/strict_math_matrix.cpp
)

# include/daScript/simulate/ARCHITECTURE_STRICT_MATH.md#strict-source-flags
if(CMAKE_CXX_COMPILER_ID MATCHES "Clang" AND MSVC)
    set(NANO_STRICT_MATH_FLAGS "/clang:-fno-fast-math;/clang:-ffp-contract=off")
elseif(NOT MSVC)
    set(NANO_STRICT_MATH_FLAGS "-fno-fast-math;-ffp-contract=off")
elseif(CMAKE_SIZEOF_VOID_P EQUAL 4)
    set(NANO_STRICT_MATH_FLAGS "/arch:SSE2")
endif()
if(NOT MSVC AND NOT EMSCRIPTEN AND CMAKE_SIZEOF_VOID_P EQUAL 4 AND CMAKE_SYSTEM_PROCESSOR MATCHES "86")
    list(APPEND NANO_STRICT_MATH_FLAGS -msse2 -mfpmath=sse)
endif()
set_source_files_properties(
    ${DASLANG_NANO_ROOT}/src/simulate/strict_math.cpp
    ${DASLANG_NANO_ROOT}/src/simulate/strict_math_matrix.cpp
    PROPERTIES COMPILE_OPTIONS "${NANO_STRICT_MATH_FLAGS}")
