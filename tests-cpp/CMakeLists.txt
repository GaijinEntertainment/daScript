# tests-cpp — daslang C++ test infrastructure
#
# Layout:
#   small/test_*.cpp                 — globbed into a single doctest exe
#   big/<name>/CMakeLists.txt        — auto-discovered; one or more standalone exes per dir
#   3rdparty/doctest/                — vendored single-header doctest + cmake helper
#
# `enable_testing()` lives in the top-level CMakeLists.txt (it's a CMake hard
# requirement that it be at top scope for `ninja test` to work).

# ── doctest as a header-only INTERFACE library ──────────────────────────────
add_library(doctest INTERFACE)
target_include_directories(doctest INTERFACE ${CMAKE_CURRENT_SOURCE_DIR}/3rdparty)
include(${CMAKE_CURRENT_SOURCE_DIR}/3rdparty/doctest/doctest.cmake)

# ── Small tests: one default executable, glob in test_*.cpp ─────────────────
# CONFIGURE_DEPENDS makes Ninja/Make/MSBuild rescan the dir each build (CMake 3.12+).
# Glob `test_*.cpp` (not `*.cpp`) to skip editor temp files (`.#foo.cpp`, `foo.cpp~`).
file(GLOB SMALL_SOURCES CONFIGURE_DEPENDS small/test_*.cpp)

# One TU is built the way an embedder builds the runtime - fast math on - so the is_nan /
# is_finite helpers are gated under the flag that folds them. MSVC is TRUE for clang-cl too.
if(MSVC)
    set(DAS_FAST_MATH_FLAG /fp:fast)
else()
    set(DAS_FAST_MATH_FLAG -ffast-math)
endif()
set_source_files_properties(small/test_isnan_fastmath.cpp PROPERTIES COMPILE_OPTIONS ${DAS_FAST_MATH_FLAG})
# its twin is the precise half and #errors on __FAST_MATH__, so it pins the mode instead of
# inheriting the build's - DAS_FAST_MATH=ON would otherwise stop tests-cpp compiling
if(MSVC)
    set(DAS_PRECISE_MATH_FLAG /fp:precise)
else()
    set(DAS_PRECISE_MATH_FLAG -fno-fast-math)
endif()
set_source_files_properties(small/test_isnan_fastmath_region.cpp PROPERTIES COMPILE_OPTIONS ${DAS_PRECISE_MATH_FLAG})
# the byte-for-byte compare against fmt reads fmt's own float printing, which a fast-math TU
# folds (NaN as inf, -0 as 0): the reference is only a reference under precise math
set_source_files_properties(small/test_float2string.cpp PROPERTIES COMPILE_OPTIONS ${DAS_PRECISE_MATH_FLAG})
if(DAS_FAST_MATH)
    set_property(SOURCE small/test_float2string.cpp APPEND PROPERTY COMPILE_DEFINITIONS DAS_FMT_ORACLE_IS_FAST_MATH=1)
endif()

add_executable(tests-cpp-small doctest_main.cpp ${SMALL_SOURCES})
target_link_libraries(tests-cpp-small PRIVATE
    doctest libDaScript ${SRC_LIBRARIES} ${DAS_MODULES_LIBS})
target_include_directories(tests-cpp-small PRIVATE ${NEED_MODULES_PATH})
SETUP_CPP11(tests-cpp-small)
set_target_properties(tests-cpp-small PROPERTIES FOLDER "tests-cpp")

# A module-shaped shared library with a wrong (and a missing) vintage stamp, which
# test_register_dynamic_module.cpp feeds to the loader; it links nothing.
add_library(test_vintage_probe MODULE small/vintage_probe_module.cpp)
set_target_properties(test_vintage_probe PROPERTIES FOLDER "tests-cpp" PREFIX "")
target_compile_definitions(tests-cpp-small PRIVATE
    DAS_VINTAGE_PROBE_PATH="$<TARGET_FILE:test_vintage_probe>")
add_dependencies(tests-cpp-small test_vintage_probe)

# Register each TEST_CASE as its own ctest entry.
# Note: this version of doctest.cmake (v2.4.11) uses POST_BUILD discovery only
# (no DISCOVERY_MODE option). For cross-compile targets that can't execute
# the host binary at build time, bump doctest to a release that supports
# `DISCOVERY_MODE PRE_TEST` and add the flag here.
doctest_discover_tests(tests-cpp-small
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    PROPERTIES LABELS "small")

add_test(NAME cmake_cxx_flags_once
    COMMAND ${CMAKE_COMMAND} -P ${CMAKE_CURRENT_SOURCE_DIR}/small/cxx_flags_once.cmake)
set_tests_properties(cmake_cxx_flags_once PROPERTIES LABELS "small")

if(TARGET daslang_static-aot)
    add_test(NAME daslang_aot_prebuilt
        COMMAND ${CMAKE_COMMAND} -DAOT_COMPILER=${EXECUTABLE_OUTPUT_PATH}daslang_static-aot${CMAKE_EXECUTABLE_SUFFIX}
            -DRECORDS_ROOT=${CMAKE_BINARY_DIR}/daslang_static-aot_records.das -DDAS_ROOT=${PROJECT_SOURCE_DIR}
            -P ${CMAKE_CURRENT_SOURCE_DIR}/small/daslang_aot_prebuilt.cmake)
    set_tests_properties(daslang_aot_prebuilt PROPERTIES LABELS "small" SKIP_REGULAR_EXPRESSION "SKIP: ")
endif()

# ── Aggregate run targets (defined BEFORE big-test subdirs so they can register deps) ─
# `ninja test` (or `ctest`) runs everything by default. These two run subsets.
# --build-config $<CONFIG> is required for multi-config generators (MSVC, Xcode);
# single-config generators ignore the flag harmlessly.
set(_lane_lsan "LSAN_OPTIONS=suppressions=${PROJECT_SOURCE_DIR}/.github/lsan_suppressions.txt")

set(_test_small_result ${CMAKE_BINARY_DIR}/test-small.result)
file(REMOVE ${_test_small_result})
foreach(_mode record replay)
    set(_target test-small)
    if(_mode STREQUAL "replay")
        set(_target test-small_isolated)
    endif()
    add_custom_target(${_target}
        COMMAND ${CMAKE_COMMAND} -E env ${_lane_lsan} ${CMAKE_COMMAND} -DMODE=${_mode}
            -DCTEST=${CMAKE_CTEST_COMMAND} -DCONFIG=$<CONFIG> -DBINARY_DIR=${CMAKE_BINARY_DIR}
            -DRESULT=${_test_small_result} -P ${CMAKE_CURRENT_SOURCE_DIR}/run_test_small.cmake
        WORKING_DIRECTORY ${CMAKE_BINARY_DIR}
        DEPENDS tests-cpp-small)
endforeach()

add_custom_target(test-big
    COMMAND ${CMAKE_COMMAND} -E env ${_lane_lsan} ${CMAKE_CTEST_COMMAND} --build-config $<CONFIG> -L big -E memory_model_4gb --output-on-failure
    WORKING_DIRECTORY ${CMAKE_BINARY_DIR})

# ── Big tests: each big/<name>/CMakeLists.txt is auto-picked-up ─────────────
# Glob `big/*/CMakeLists.txt` (not directories) so adding a CMakeLists to a
# pre-existing-but-empty dir triggers a re-glob without manual `cmake` re-run.
file(GLOB BIG_CMAKELISTS CONFIGURE_DEPENDS big/*/CMakeLists.txt)
foreach(_cml ${BIG_CMAKELISTS})
    get_filename_component(_dir ${_cml} DIRECTORY)
    add_subdirectory(${_dir})
endforeach()
