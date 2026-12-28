# tests/ARCHITECTURE.md#math-bits
if(NOT TARGET daslang OR DAS_FAST_MATH)
    return()
endif()

set(_jits "")
set(_hosts daslang)
if(NOT DAS_LLVM_DISABLED)
    list(APPEND _jits --llvm)
endif()
if(TARGET run_tests_jit_asm)
    list(APPEND _jits --dasasm)
endif()
set(_tiers ${_jits})
if(TARGET test_aot_subset)
    list(APPEND _tiers --aot $<TARGET_FILE:test_aot_subset>)
    list(APPEND _hosts test_aot_subset)
endif()

set(_compare $<TARGET_FILE:daslang> ${CMAKE_CURRENT_SOURCE_DIR}/_compare.das --)
set(_plain "")
if(_tiers)
    set(_plain COMMAND ${_compare} ${_tiers})
endif()

add_das_target(run_tests_math_bits
    COMMAND ${_compare} --strict ${_jits}
    ${_plain}
    DEPENDS ${_hosts}
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Comparing the bits of the math functions in every tier"
)
