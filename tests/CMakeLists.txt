# Test-runner targets, one per execution mode, invoked by CI lanes via
# `cmake --build build --target run_tests_<mode>`. Added from the root via
# add_subdirectory(tests) after daslang exists. The test_aot binary itself is
# built by tests/aot/CMakeLists.txt, include()d from the root earlier.
# Each mode has a primary target (fast path) and an _isolated variant
# (--isolated-mode, one context per test). CI chains them as the flaky-test
# retry: `ninja run_tests_X || ninja run_tests_X_isolated`.
# cmake has no OR/retry primitive inside a single target, so the `||` lives in CI.
# NOTE: --timeout is dastest's GLOBAL suite watchdog (wall clock for the whole
# run), not per test. The defaults below fit every lane whose interpreter sweep
# lands well inside them; a lane that needs more says so at configure time via
# -DDAS_TEST_TIMEOUT / -DDAS_TEST_TIMEOUT_ISOLATED rather than inflating the
# budget everywhere - a watchdog only catches a hang while it is still tight.
# The lanes that need it run the sweep at about half speed on their own - the
# RelWithDebInfo Windows nightly (DAS_TRACK_ALLOC with the free list off, its
# budget set in nightly.yml), the unoptimized Windows Debug cell and the linux
# sanitizer cells (ci/ci_matrix.py) - and ride a hosted runner that swings
# another ~1.4x night to night.

# What a fast-math build sweeps: under JIT the folders whose tests have a HOST_FAST_MATH arm,
# under AOT the three of them test_aot_subset carries.
set(_DAS_FAST_MATH_JIT_DIRS)
foreach(_dir flatten jit jit_tests language math optimization spirv type_lattice)
    list(APPEND _DAS_FAST_MATH_JIT_DIRS ${PROJECT_SOURCE_DIR}/tests/${_dir})
endforeach()
set(_DAS_FAST_MATH_AOT_DIRS ${PROJECT_SOURCE_DIR}/tests/language ${PROJECT_SOURCE_DIR}/tests/optimization
    ${PROJECT_SOURCE_DIR}/tests/math)

if(NOT DAS_TOOLS_DISABLED)
    set(DAS_TEST_TIMEOUT 1800 CACHE STRING
        "dastest global suite watchdog, seconds, for run_tests_interpreter")
    set(DAS_TEST_TIMEOUT_ISOLATED 5400 CACHE STRING
        "dastest global suite watchdog, seconds, for run_tests_interpreter_isolated")
    set(DAS_TEST_TIMEOUT_AOT 1800 CACHE STRING
        "dastest global suite watchdog, seconds, for run_tests_aot and run_tests_aot_subset")

    set(_DAS_DASTEST  ${PROJECT_SOURCE_DIR}/dastest/dastest.das)
    set(_DAS_TEST_DIR ${PROJECT_SOURCE_DIR}/tests)
    set(_DAS_TEST_COMMON --color --failures-only --test ${_DAS_TEST_DIR} --cache-dir ${DAS_TEST_CACHE_DIR})

    set(_DAS_TEST_HOSTS daslang dastest_cache_guard)
    foreach(_host daslang-live watchdog dasbind_probe)
        if(TARGET ${_host})
            list(APPEND _DAS_TEST_HOSTS ${_host})
        endif()
    endforeach()
    add_custom_target(das_test_hosts)
    add_dependencies(das_test_hosts ${_DAS_TEST_HOSTS})

    # A sweep of tests/ and its isolated retry, <name> and <name>_isolated; ARGN goes to daslang
    # ahead of dastest's own arguments.
    function(das_test_sweep name comment)
        add_das_target(${name}
            COMMAND ${DAS_SANITIZER_ENV} $<TARGET_FILE:daslang> ${_DAS_DASTEST} ${ARGN} -- ${_DAS_TEST_COMMON} --timeout ${DAS_TEST_TIMEOUT}
            DEPENDS ${_DAS_TEST_HOSTS}
            WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
            COMMENT "Running tests (${comment})"
        )
        add_das_target(${name}_isolated
            COMMAND ${DAS_SANITIZER_ENV} $<TARGET_FILE:daslang> ${_DAS_DASTEST} ${ARGN} -- ${_DAS_TEST_COMMON} --isolated-mode --timeout ${DAS_TEST_TIMEOUT_ISOLATED}
            DEPENDS ${_DAS_TEST_HOSTS}
            WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
            COMMENT "Running tests (${comment}, isolated retry)"
        )
    endfunction()

    das_test_sweep(run_tests_interpreter "interpreter")

    # The x86-64 JIT of dasAsm, named through the jit_driver policy, so a build that has LLVM
    # sweeps it too.
    if(DAS_ASM_INCLUDED AND NOT APPLE AND CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|AMD64|amd64)$"
            AND CMAKE_SIZEOF_VOID_P EQUAL 8)
        das_test_sweep(run_tests_jit_asm "JIT, dasAsm"
            -jit -jit-driver ${PROJECT_SOURCE_DIR}/modules/dasAsm/asm/just_in_time_x64_asm.das)
    endif()

    if(NOT DAS_LLVM_DISABLED)
        set(_DAS_JIT_FLAGS ${DAS_JIT_LINKER_STRING} ${DAS_JIT_PATH_TO_LINKER} $<IF:$<CONFIG:Debug>,--jit-opt-level=0,--jit-opt-level=3>)
        # A flag, not DAS_JIT_BASELINE: a test's child process inherits the variable, and one that
        # cross-compiles for another architecture refuses the class.
        set(DAS_TEST_JIT_CPU_CLASS "" CACHE STRING
            "CPU class the JIT sweeps build for (x86-avx2, ...); empty is the host's own CPU")
        if(DAS_TEST_JIT_CPU_CLASS)
            list(APPEND _DAS_JIT_FLAGS --jit-target-arch=${DAS_TEST_JIT_CPU_CLASS})
        endif()

        # The sanitizer runtimes read these from the environment of the process under test, so
        # the target carries them - otherwise every caller repeats them and they drift apart.
        # detect_leaks=0 for the JIT sweep: it exits through exit(), running no destructors.
        set(_DAS_SAN_ENV ${DAS_SANITIZER_ENV})
        if(DAS_SANITIZER_ENV)
            list(APPEND _DAS_SAN_ENV "ASAN_OPTIONS=detect_leaks=0")
        endif()

        # A sanitizer lane sweeps tests/language and tests/optimization only: the whole suite
        # under asan/tsan/ubsan costs ~10 minutes more without proportionate coverage. A fast-math
        # build sweeps its own folder list.
        set(_DAS_JIT_TEST_DIRS ${_DAS_TEST_DIR})
        if(DAS_USE_SANITIZER AND NOT DAS_USE_SANITIZER STREQUAL "none")
            set(_DAS_JIT_TEST_DIRS ${_DAS_TEST_DIR}/language ${_DAS_TEST_DIR}/optimization)
        elseif(DAS_FAST_MATH)
            set(_DAS_JIT_TEST_DIRS ${_DAS_FAST_MATH_JIT_DIRS})
        endif()
        list(TRANSFORM _DAS_JIT_TEST_DIRS PREPEND "--test;" OUTPUT_VARIABLE _DAS_JIT_TEST_ARGS)
        set(_DAS_JIT_COMMON --color --failures-only ${_DAS_JIT_TEST_ARGS} --cache-dir ${DAS_TEST_CACHE_DIR})

        set(DAS_TEST_JIT_TIMEOUT 1800 CACHE STRING
            "dastest global suite watchdog, seconds, for run_tests_jit")
        set(DAS_TEST_JIT_TIMEOUT_ISOLATED 3600 CACHE STRING
            "dastest global suite watchdog, seconds, for run_tests_jit_isolated")
        # One ninja edge per 16 test files, so ninja -j is the only parallelism. jit.exe fills the
        # dll cache first; it fails on files needing modules it lacks, so its exit code is ignored.
        list(TRANSFORM _DAS_JIT_TEST_DIRS APPEND "/*.das" OUTPUT_VARIABLE _jit_globs)
        file(GLOB_RECURSE _jit_files CONFIGURE_DEPENDS ${_jit_globs})
        das_drop_underscore_prefixed(_jit_files)
        set(_jit_chunks)
        set(_aot_chunks)
        list(TRANSFORM LLVM_AOT_TEST_FILES PREPEND ${PROJECT_SOURCE_DIR}/ OUTPUT_VARIABLE _aot_files)
        DAS_CHUNKS(_jit_batches 16 ${_jit_files})
        foreach(_n ${_jit_batches})
            set(_chunk ${_jit_batches_${_n}})
            list(TRANSFORM _chunk PREPEND "--test-only;" OUTPUT_VARIABLE _only)
            add_custom_command(OUTPUT jit_chunk_${_n}
                COMMAND $<TARGET_FILE_DIR:daslang>/jit.exe ${_chunk} ${_DAS_JIT_FLAGS} || ${CMAKE_COMMAND} -E true
                COMMAND ${_DAS_SAN_ENV} $<TARGET_FILE:daslang> ${_DAS_DASTEST} -jit -- ${_DAS_JIT_FLAGS} ${_DAS_JIT_COMMON} ${_only} --timeout ${DAS_TEST_JIT_TIMEOUT}
                DEPENDS daslang jit_exe ${_DAS_TEST_HOSTS}
                WORKING_DIRECTORY ${PROJECT_SOURCE_DIR})
            set_source_files_properties(jit_chunk_${_n} PROPERTIES SYMBOLIC TRUE)
            list(APPEND _jit_chunks jit_chunk_${_n})
            # the same chunk for LLVM-AOT, cut to the files test_llvm_aot carries objects for
            set(_other ${_chunk})
            list(REMOVE_ITEM _other ${_aot_files})
            set(_aot ${_chunk})
            list(REMOVE_ITEM _aot ${_other})
            if(TARGET test_llvm_aot AND _aot)
                list(TRANSFORM _aot PREPEND "--test-only;" OUTPUT_VARIABLE _only)
                add_custom_command(OUTPUT llvm_aot_chunk_${_n}
                    COMMAND ${DAS_SANITIZER_ENV} $<TARGET_FILE:test_llvm_aot> ${_DAS_DASTEST} -- --use-aot --color --failures-only --timeout 1800 ${_only} ${_DAS_JIT_TEST_ARGS}
                    DEPENDS test_llvm_aot
                    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR})
                set_source_files_properties(llvm_aot_chunk_${_n} PROPERTIES SYMBOLIC TRUE)
                list(APPEND _aot_chunks llvm_aot_chunk_${_n})
            endif()
        endforeach()
        add_custom_target(run_tests_jit DEPENDS ${_jit_chunks} COMMENT "Running tests (JIT, chunked)")
        if(TARGET test_llvm_aot)
            add_custom_target(run_tests_llvm_aot DEPENDS ${_aot_chunks} COMMENT "Running tests (LLVM-AOT, chunked)")
        endif()
        add_das_target(run_tests_jit_isolated
            COMMAND ${_DAS_SAN_ENV} $<TARGET_FILE:daslang> ${_DAS_DASTEST} -jit -- ${_DAS_JIT_FLAGS} ${_DAS_JIT_COMMON} --isolated-mode --timeout ${DAS_TEST_JIT_TIMEOUT_ISOLATED}
            DEPENDS ${_DAS_TEST_HOSTS}
            WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
            COMMENT "Running tests (JIT, isolated retry)"
        )
        add_das_target(run_tests_jit_in_memory
            COMMAND $<TARGET_FILE:daslang> ${_DAS_DASTEST} -jit -- --jit-opt-level=0 --policy jit_dll_mode=false --color --failures-only --test ${_DAS_TEST_DIR}/language --test ${_DAS_TEST_DIR}/jit_tests --cache-dir ${DAS_TEST_CACHE_DIR} --timeout ${DAS_TEST_JIT_TIMEOUT}
            DEPENDS ${_DAS_TEST_HOSTS}
            WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
            COMMENT "Running tests (JIT in memory, -O0)"
        )
    endif()

    # tests/watchdog waits on supervised children for minutes, so the sweeps skip the folder
    # (tests/.das_test) and the nightly runs it through this target.
    if(TARGET watchdog)
        set(_DAS_WATCHDOG_TEST --color --failures-only --test ${_DAS_TEST_DIR}/watchdog --timeout ${DAS_TEST_TIMEOUT})
        set(_watchdog_jit)
        if(NOT DAS_LLVM_DISABLED AND NOT CMAKE_BUILD_TYPE STREQUAL "Debug")
            set(_watchdog_jit COMMAND $<TARGET_FILE:daslang> ${_DAS_DASTEST} -jit -- ${_DAS_JIT_FLAGS} ${_DAS_WATCHDOG_TEST})
        endif()
        add_das_target(run_tests_watchdog
            COMMAND $<TARGET_FILE:daslang> ${_DAS_DASTEST} -- ${_DAS_WATCHDOG_TEST}
            ${_watchdog_jit}
            DEPENDS daslang watchdog
            WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
            COMMENT "Running tests/watchdog (interpreter, then JIT)"
        )
    endif()
endif()

# test_aot only exists when tests + AOT examples are enabled (tests/aot/CMakeLists.txt).
# The full binary is EXCLUDE_FROM_ALL; this target builds it on demand (nightly CI,
# preflight --full).
if(TARGET test_aot)
    # Under a sanitizer the sweep leaves out the folders that test the compiler and the tools:
    # their files compile programs and launch daslang children, so their time is the compiler's,
    # multiplied by the sanitizer, and the interpreter sweep of the same cell already runs them.
    set(_DAS_AOT_SWEEP_EXCLUDE "")
    if(DAS_USE_SANITIZER AND NOT DAS_USE_SANITIZER STREQUAL "none")
        foreach(_dir lsp lint module_cache dastest mcp)
            list(APPEND _DAS_AOT_SWEEP_EXCLUDE --exclude tests/${_dir}/)
        endforeach()
    endif()
    add_das_target(run_tests_aot
        COMMAND ${DAS_SANITIZER_ENV} $<TARGET_FILE:test_aot> ${PROJECT_SOURCE_DIR}/dastest/dastest.das -- --use-aot --color --failures-only --timing-outliers 30 --timeout ${DAS_TEST_TIMEOUT_AOT} ${_DAS_AOT_SWEEP_EXCLUDE} --test ${PROJECT_SOURCE_DIR}/tests
        DEPENDS test_aot
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
        COMMENT "Running tests (AOT)"
    )
endif()

# Fast AOT run over tests/language and tests/optimization (and tests/math in a fast-math build),
# against the subset binary that per-PR CI already builds as part of ALL. The build lane runs it;
# its own result cache serves it until the subset binary changes.
if(TARGET test_aot_subset)
    set(_aot_subset_test_dirs ${PROJECT_SOURCE_DIR}/tests/language ${PROJECT_SOURCE_DIR}/tests/optimization)
    if(DAS_FAST_MATH)
        set(_aot_subset_test_dirs ${_DAS_FAST_MATH_AOT_DIRS})
    endif()
    list(TRANSFORM _aot_subset_test_dirs PREPEND "--test;" OUTPUT_VARIABLE _aot_subset_test_args)
    add_das_target(run_tests_aot_subset
        COMMAND ${DAS_SANITIZER_ENV} $<TARGET_FILE:test_aot_subset> ${PROJECT_SOURCE_DIR}/dastest/dastest.das -- --use-aot --color --failures-only --timeout ${DAS_TEST_TIMEOUT_AOT} ${_aot_subset_test_args} --cache-dir ${DAS_TEST_AOT_CACHE_DIR}
        DEPENDS test_aot_subset dastest_aot_cache_guard
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
        COMMENT "Running tests (AOT subset)"
    )
endif()

add_subdirectory(standalone-sweep)
add_subdirectory(math_bits)

if(NOT DAS_TOOLS_DISABLED)

set(_lane_lsan "LSAN_OPTIONS=suppressions=${PROJECT_SOURCE_DIR}/.github/lsan_suppressions.txt")
set(_lane_san_env ${_lane_lsan}
    "TSAN_OPTIONS=suppressions=${PROJECT_SOURCE_DIR}/.github/tsan_suppressions.txt"
    "UBSAN_OPTIONS=print_stacktrace=1")

function(das_lane_dastest name comment)
    set(_cmds)
    foreach(_f IN LISTS ARGN)
        list(APPEND _cmds COMMAND $<TARGET_FILE:daslang> ${PROJECT_SOURCE_DIR}/dastest/dastest.das --
             --color --failures-only --test ${PROJECT_SOURCE_DIR}/${_f})
    endforeach()
    add_custom_target(${name} ${_cmds} DEPENDS daslang
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR} COMMENT "${comment}")
endfunction()

function(das_ci_sweeps out isolated)
    set(_deps)
    set(_jit run_tests_jit)
    set(_jit_asm run_tests_jit_asm)
    set(_interp run_tests_interpreter)
    if(isolated)
        set(_jit run_tests_jit_isolated)
        set(_jit_asm run_tests_jit_asm_isolated)
        set(_interp run_tests_interpreter_isolated)
    endif()
    if(TARGET ${_jit} AND NOT CMAKE_BUILD_TYPE STREQUAL "Debug")
        list(APPEND _deps ${_jit})
    endif()
    if(NOT DAS_USE_SANITIZER OR DAS_USE_SANITIZER STREQUAL "none")
        list(APPEND _deps ${_interp})
        if(TARGET ${_jit_asm} AND NOT CMAKE_BUILD_TYPE STREQUAL "Debug")
            list(APPEND _deps ${_jit_asm})
        endif()
    endif()
    set(${out} ${_deps} PARENT_SCOPE)
endfunction()

das_ci_sweeps(_ci_sweeps OFF)

das_ci_sweeps(_ci_sweeps_isolated ON)

add_custom_target(run_tests_sweeps COMMENT "Running the per-PR sweeps")
if(NOT "${_ci_sweeps}" STREQUAL "")
    add_dependencies(run_tests_sweeps ${_ci_sweeps})
endif()

add_custom_target(run_tests_sweeps_isolated COMMENT "Running the per-PR sweeps")
if(NOT "${_ci_sweeps_isolated}" STREQUAL "")
    add_dependencies(run_tests_sweeps_isolated ${_ci_sweeps_isolated})
endif()

add_das_target(run_tests_static
    COMMAND $<TARGET_FILE:daslang_static> ${PROJECT_SOURCE_DIR}/dastest/dastest.das -- --color --failures-only --test ${PROJECT_SOURCE_DIR}/tests
    DEPENDS daslang_static
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Running tests (daslang_static)"
)

add_das_target(run_tests_serdeser
    COMMAND $<TARGET_FILE:daslang> ${PROJECT_SOURCE_DIR}/dastest/dastest.das -- --color --failures-only --test ${PROJECT_SOURCE_DIR}/tests --ser ${CMAKE_CURRENT_BINARY_DIR}/serialized.bin --timeout 1200
    COMMAND $<TARGET_FILE:daslang> ${PROJECT_SOURCE_DIR}/dastest/dastest.das -- --color --failures-only --test ${PROJECT_SOURCE_DIR}/tests --deser ${CMAKE_CURRENT_BINARY_DIR}/serialized.bin --timeout 1200
    DEPENDS daslang
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Running tests (serialize, then deserialize)"
)



add_custom_target(run_tests_slow COMMENT "Running the full AOT suite and the big C++ tests")
if(TARGET run_tests_aot)
    add_dependencies(run_tests_slow run_tests_aot)
endif()
if(TARGET test-big)
    add_dependencies(run_tests_slow test-big)
endif()

if(NOT _ci_backend)
    set(_ci_backend COMMAND ${CMAKE_COMMAND} -E true)
endif()
add_custom_target(run_backend_sweeps COMMENT "Running the nightly backend sweeps")
foreach(_t run_standalone_sweep_aot run_tests_llvm_aot standalone_sweep_jit)
    if(TARGET ${_t} AND CMAKE_SIZEOF_VOID_P EQUAL 8)
        add_dependencies(run_backend_sweeps ${_t})
    endif()
endforeach()

file(GLOB_RECURSE _ci_ast_verify_files RELATIVE ${PROJECT_SOURCE_DIR} CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/tests/*.das)
list(FILTER _ci_ast_verify_files EXCLUDE REGEX "(^|/)(cant_|failed_|invalid_)[^/]*$")
set(_ci_ast_verify_stamps)
list(LENGTH _ci_ast_verify_files _ci_ast_verify_count)
math(EXPR _ci_ast_verify_size "(${_ci_ast_verify_count} + 63) / 64")
DAS_CHUNKS(_ci_ast_verify_batches ${_ci_ast_verify_size} ${_ci_ast_verify_files})
foreach(_n ${_ci_ast_verify_batches})
    set(_chunk ${_ci_ast_verify_batches_${_n}})
    list(TRANSFORM _chunk PREPEND "--file;" OUTPUT_VARIABLE _args)
    list(TRANSFORM _chunk PREPEND "${PROJECT_SOURCE_DIR}/" OUTPUT_VARIABLE _deps)
    set(_stamp ${CMAKE_CURRENT_BINARY_DIR}/ast_verify/chunk_${_n}.stamp)
    add_custom_command(
        OUTPUT ${_stamp}
        COMMAND $<TARGET_FILE:daslang> ./utils/ast-verify/main.das -- ${_args}
        COMMAND ${CMAKE_COMMAND} -E touch ${_stamp}
        DEPENDS daslang ${_deps} ${PROJECT_SOURCE_DIR}/utils/ast-verify/main.das
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
        COMMENT "ast-verify chunk ${_n}"
    )
    list(APPEND _ci_ast_verify_stamps ${_stamp})
endforeach()
add_custom_target(check_ast_verify_tree
    DEPENDS ${_ci_ast_verify_stamps}
    COMMENT "Compiling tests/ with --ast-verify-batch"
)

endif()
