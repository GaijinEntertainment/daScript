# tests/ARCHITECTURE.md#math-bits
if(NOT TARGET daslang OR DAS_FAST_MATH)
    return()
endif()

set(_tiers "")
set(_hosts daslang)
if(NOT DAS_LLVM_DISABLED)
    list(APPEND _tiers --llvm)
endif()
if(TARGET run_tests_jit_asm)
    list(APPEND _tiers --dasasm)
endif()
if(TARGET test_aot_subset)
    list(APPEND _tiers --aot $<TARGET_FILE:test_aot_subset>)
    list(APPEND _hosts test_aot_subset)
endif()
if(NOT _tiers)
    return()
endif()

add_das_target(run_tests_math_bits
    COMMAND $<TARGET_FILE:daslang> ${CMAKE_CURRENT_SOURCE_DIR}/_compare.das -- ${_tiers}
    DEPENDS ${_hosts}
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Comparing the bits of the math functions in every tier"
)
