# Lives under big/ because each arm is a standalone exe (the scalar-forced TU's
# vec4f is a different type than the one libDaScript was compiled with, so
# neither arm can link libDaScript or join the small glob exe), but labelled
# "small" so the per-PR CI lane runs both backends. Both arms pin precise math: the rows
# assert IEEE NaN, tie and out-of-range answers, which a fast-math build is free to fold.

add_executable(test_vecmath_scalar test_vecmath_backend.cpp)
target_compile_definitions(test_vecmath_scalar PRIVATE _TARGET_SIMD_SCALAR=1 EXPECT_SCALAR=1)
target_compile_options(test_vecmath_scalar PRIVATE ${DAS_PRECISE_MATH_FLAG})
target_include_directories(test_vecmath_scalar PRIVATE ${PROJECT_SOURCE_DIR}/include)
SETUP_CPP11(test_vecmath_scalar)
set_target_properties(test_vecmath_scalar PROPERTIES FOLDER "tests-cpp/big")

add_test(NAME vecmath_scalar COMMAND test_vecmath_scalar
         WORKING_DIRECTORY ${PROJECT_SOURCE_DIR})
set_tests_properties(vecmath_scalar PROPERTIES LABELS "small")
add_dependencies(test-small test_vecmath_scalar)

# The native arm only exists where a native SIMD backend can be selected: under
# DAS_VECMATH_SCALAR (or on a host with no SIMD ISA) its EXPECT_NATIVE tripwire
# would fail the build by design.
if(NOT DAS_VECMATH_SCALAR)
    add_executable(test_vecmath_native test_vecmath_backend.cpp)
    target_compile_definitions(test_vecmath_native PRIVATE EXPECT_NATIVE=1)
    target_compile_options(test_vecmath_native PRIVATE ${DAS_PRECISE_MATH_FLAG})
    target_include_directories(test_vecmath_native PRIVATE ${PROJECT_SOURCE_DIR}/include)
    SETUP_CPP11(test_vecmath_native)
    set_target_properties(test_vecmath_native PROPERTIES FOLDER "tests-cpp/big")

    add_test(NAME vecmath_native COMMAND test_vecmath_native
             WORKING_DIRECTORY ${PROJECT_SOURCE_DIR})
    set_tests_properties(vecmath_native PROPERTIES LABELS "small")
    add_dependencies(test-small test_vecmath_native)
endif()

# The fast-math arms run the functions that carry steps fast math must not reorder, unfused.
set(_fast_math_arms test_vecmath_fast_math_scalar)
if(NOT DAS_VECMATH_SCALAR)
    list(APPEND _fast_math_arms test_vecmath_fast_math)
endif()
foreach(_arm ${_fast_math_arms})
    add_executable(${_arm} test_vecmath_fast_math.cpp)
    target_compile_definitions(${_arm} PRIVATE VECMATH_NO_FMA=1)
    target_compile_options(${_arm} PRIVATE ${DAS_FAST_MATH_FLAG})
    target_include_directories(${_arm} PRIVATE ${PROJECT_SOURCE_DIR}/include)
    SETUP_CPP11(${_arm})
    set_target_properties(${_arm} PROPERTIES FOLDER "tests-cpp/big")
endforeach()
target_compile_definitions(test_vecmath_fast_math_scalar PRIVATE _TARGET_SIMD_SCALAR=1)

add_test(NAME vecmath_fast_math_scalar COMMAND test_vecmath_fast_math_scalar
         WORKING_DIRECTORY ${PROJECT_SOURCE_DIR})
set_tests_properties(vecmath_fast_math_scalar PROPERTIES LABELS "small")
add_dependencies(test-small test_vecmath_fast_math_scalar)
if(NOT DAS_VECMATH_SCALAR)
    add_test(NAME vecmath_fast_math COMMAND test_vecmath_fast_math
             WORKING_DIRECTORY ${PROJECT_SOURCE_DIR})
    set_tests_properties(vecmath_fast_math PROPERTIES LABELS "small")
    add_dependencies(test-small test_vecmath_fast_math)
endif()

if(NOT DAS_VECMATH_SCALAR)
    add_executable(test_vecmath_unfused test_vecmath_unfused.cpp)
    target_compile_definitions(test_vecmath_unfused PRIVATE VECMATH_NO_FMA=1)
    target_compile_options(test_vecmath_unfused PRIVATE ${DAS_PRECISE_MATH_FLAG})
    if(NOT MSVC)
        target_compile_options(test_vecmath_unfused PRIVATE -ffp-contract=off)
    endif()
    target_include_directories(test_vecmath_unfused PRIVATE ${PROJECT_SOURCE_DIR}/include)
    SETUP_CPP11(test_vecmath_unfused)
    set_target_properties(test_vecmath_unfused PROPERTIES FOLDER "tests-cpp/big")

    add_test(NAME vecmath_unfused COMMAND test_vecmath_unfused
             WORKING_DIRECTORY ${PROJECT_SOURCE_DIR})
    set_tests_properties(vecmath_unfused PROPERTIES LABELS "small")
    add_dependencies(test-small test_vecmath_unfused)
endif()

# LINK_OPTIONS replaces the web scope's inherited flags: embedded daslib and -sINVOKE_RUN=0 belong to the
# interpreter binary, not a standalone test; the ABI flags the objects were compiled with stay.
if(EMSCRIPTEN)
    set(_wasm_link_options -fwasm-exceptions -sWASM_LEGACY_EXCEPTIONS=0)
    if(DAS_WASM_MEMORY64)
        list(APPEND _wasm_link_options -sMEMORY64=2)
    endif()
    if(DAS_WASM_PTHREADS)
        list(APPEND _wasm_link_options -pthread)
    endif()
    set(_wasm_arms test_vecmath_scalar ${_fast_math_arms})
    if(NOT DAS_VECMATH_SCALAR)
        target_compile_definitions(test_vecmath_native PRIVATE EXPECT_WASM=1)
        list(APPEND _wasm_arms test_vecmath_native test_vecmath_unfused)
    endif()
    foreach(_arm ${_wasm_arms})
        set_target_properties(${_arm} PROPERTIES
            LINK_OPTIONS "${_wasm_link_options}"
            RUNTIME_OUTPUT_DIRECTORY ${DAS_WEB_OUTPUT_DIR}/tests)
    endforeach()
endif()
