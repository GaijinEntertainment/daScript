if(DAS_TOOLS_DISABLED)
    return()
endif()

function(das_lane_python name comment)
    set(_cmds)
    foreach(_args IN LISTS ARGN)
        string(REPLACE " " ";" _args "${_args}")
        list(APPEND _cmds COMMAND ${DAS_PYTHON} ${_args})
    endforeach()
    add_custom_target(${name} ${_cmds} WORKING_DIRECTORY ${PROJECT_SOURCE_DIR} COMMENT "${comment}")
endfunction()

das_lane_python(check_workflow_matrix "Testing the workflow matrix and role conditions" "ci/test_ci_matrix.py")
das_lane_python(check_shipped_skills "Testing the shipped-skills gate" "ci/test_check_shipped_skills.py")
das_lane_python(check_md_ascii "Markdown ASCII gate" "ci/test_fix_md_ascii.py" "ci/fix_md_ascii.py --check")
das_lane_python(check_wheel_repack "Testing the pip wheel repack" "ci/test_wheel_build.py")
das_lane_python(check_rpm_spec "Testing the rpm spec render" "ci/test_rpm_build.py")
das_lane_python(check_deb_control "Testing the deb control render" "ci/test_deb_build.py")
das_lane_python(check_manifest_render "Testing the Homebrew and scoop manifest render" "ci/test_render_manifests.py")
das_lane_python(check_runner_info "Testing the runner info cache-size lines" "ci/test_runner_info.py")
das_lane_python(check_cmake_helpers "Testing the CMake helper scripts" "ci/test_cmake_helpers.py"
    "ci/test_openssl_build.py")
das_lane_python(check_local_slot "Testing the self-hosted runner local cache slot" "ci/test_local_slot.py")
das_lane_python(check_ninja_log_report "Testing the ninja log report" "ci/test_ninja_log_report.py")
das_lane_python(check_tree_sitter_parse_sources "Testing the tree-sitter source parse selection"
    "ci/test_tree_sitter_parse_sources.py")

add_custom_target(check_bundle_smoke
COMMAND ${CMAKE_COMMAND} -E rm -rf ${CMAKE_BINARY_DIR}/daslang_bundle
COMMAND ${CMAKE_COMMAND} --install ${CMAKE_BINARY_DIR} --prefix ${CMAKE_BINARY_DIR}/daslang_bundle --config $<CONFIG> --strip
COMMAND bash ${PROJECT_SOURCE_DIR}/ci/smoke_test_bundle.sh ${CMAKE_BINARY_DIR}/daslang_bundle ${CMAKE_CXX_COMPILER}
WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
COMMENT "Installing the release bundle and smoke-testing it"
DEPENDS daslang libDaScript libDaScript_runtime libDaScriptDyn libDaScriptDyn_runtime libUriParser libUriParserDyn
)

if(TARGET cpp-mcp)
    add_custom_target(make_cpp_mcp_bundle
        COMMAND bash ${PROJECT_SOURCE_DIR}/ci/make_cpp_mcp_bundle.sh ${PROJECT_SOURCE_DIR}/dist/cpp-mcp
        DEPENDS cpp-mcp
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
        COMMENT "Assembling the cpp-mcp bundle"
    )
    add_custom_target(check_cpp_mcp_bundle
        COMMAND bash ${PROJECT_SOURCE_DIR}/ci/smoke_test_cpp_mcp.sh ${PROJECT_SOURCE_DIR}/dist/cpp-mcp
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
        COMMENT "Smoke-testing the cpp-mcp bundle"
    )
    add_dependencies(check_cpp_mcp_bundle make_cpp_mcp_bundle)
endif()

if(TARGET daslang_static)
    add_das_target(run_eastl_smoke
        COMMAND $<TARGET_FILE:daslang_static> examples/clargs/main.das -- --name ci -r 1
        DEPENDS daslang_static
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
        COMMENT "Smoke-running the EASTL-config daslang_static"
    )
endif()

add_executable(virtual_host EXCLUDE_FROM_ALL virtual_host/main.cpp)
target_link_libraries(virtual_host PRIVATE libDaScript ${SRC_LIBRARIES})
SETUP_CPP11(virtual_host)
add_das_target(run_virtual_host
    COMMAND $<TARGET_FILE:virtual_host> ${PROJECT_SOURCE_DIR}
    DEPENDS virtual_host
    WORKING_DIRECTORY ${CMAKE_BINARY_DIR}
    COMMENT "Running scripts in a host whose files are virtual"
)

if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    add_custom_target(check_nano_arm
        COMMAND ${CMAKE_COMMAND} -S ${PROJECT_SOURCE_DIR}/nano/arm -B ${CMAKE_BINARY_DIR}/nano-arm
            -G "${CMAKE_GENERATOR}"
            -DCMAKE_TOOLCHAIN_FILE=${PROJECT_SOURCE_DIR}/cmake/arm-none-eabi.cmake
            -DDASLANG_HOST_EXE=$<TARGET_FILE:daslang>
        COMMAND ${CMAKE_COMMAND} --build ${CMAKE_BINARY_DIR}/nano-arm
        DEPENDS daslang
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
        COMMENT "Cross-compiling nano for cortex-m4"
    )
endif()

function(das_lane_group name comment)
    set(_deps)
    set(_skipped)
    foreach(_t IN LISTS ARGN)
        if(TARGET ${_t})
            list(APPEND _deps ${_t})
        else()
            list(APPEND _skipped ${_t})
        endif()
    endforeach()
    if(_skipped)
        message(STATUS "${name}: this configure defines no ${_skipped}")
    endif()
    add_custom_target(${name} COMMENT "${comment}")
    if(_deps)
        add_dependencies(${name} ${_deps})
    endif()
endfunction()

set(DAS_EXTENDED_CORE
    check_workflow_matrix check_shipped_skills check_md_ascii check_wheel_repack check_manifest_render
    check_ninja_log_report check_cmake_helpers
    check_local_slot
    check_example_games check_dasllama_site run_tests_bench_updater
    run_tests_pr_babysit check_dasgen run_tests_review_md run_tests_dastest
    check_lint_tree check_lint_dasllama check_ast_verify_changed check_line_length check_gated_das check_review_gates
    check_standalone_exes check_format check_format_exe run_utils_tests
    run_tests_dap_bridge)
if(NOT WIN32)
    # check_model_mint: its test stands in a shell script for daslang, which Windows cannot exec;
    # check_rpm_spec, check_deb_control: Linux packages, and their fixtures' exec bits mean nothing on NTFS
    # check_tree_sitter_parse_sources: its test stands in a shell script for tree-sitter
    # check_runner_info: its test runs a bash script, and python's `bash` on Windows is WSL's
    list(APPEND DAS_EXTENDED_CORE check_model_mint check_rpm_spec check_deb_control
        check_tree_sitter_parse_sources check_runner_info)
endif()

set(DAS_EXTENDED_MODULES
    run_tests_dasllama_env_registry run_tests_llvm_env_registry run_tests_glfw_touch
    run_tests_dasllama_facade_lint run_tests_dasllama_llm run_tests_dasllama_llm_homes run_tests_dasllama_box_ident run_tests_boulder_dash
    run_tests_mcp_tools run_tests_dasweb_verify run_tests_dasllama_ladder
    run_tests_dasweb_buildd run_tests_dasweb_playground run_sequence_smoke run_example_main
    run_tests_dasllama_server run_tests_dasllama_convert run_tests_serdeser run_tests_static run_tests_daslr1)
if(TARGET run_tests_dasopenai)
    list(APPEND DAS_EXTENDED_MODULES run_tests_dasopenai)
endif()
if(TARGET run_tests_llvm_jit_backend)
    list(APPEND DAS_EXTENDED_MODULES run_tests_llvm_jit_backend run_tests_llvm_exe run_tests_llvm_tune)
endif()
if(APPLE)
    list(APPEND DAS_EXTENDED_MODULES run_tests_llvm_vector_math)
endif()

set(DAS_EXTENDED_NIGHTLY run_examples dry_run_tutorials)
if(TARGET run_tests_llvm_tune_slow)
    list(APPEND DAS_EXTENDED_NIGHTLY run_tests_llvm_tune_slow)
endif()
if(NOT WIN32)
    list(APPEND DAS_EXTENDED_NIGHTLY check_doc_verify)
endif()
if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
    list(APPEND DAS_EXTENDED_NIGHTLY check_nano_arm check_ast_verify_tree run_coverage)
endif()

das_lane_group(run_extended_pr "Running the extended checks of a pull request" ${DAS_EXTENDED_CORE} ${DAS_EXTENDED_MODULES})
das_lane_group(run_extended_core "Running the extended checks (core)" ${DAS_EXTENDED_CORE})
das_lane_group(run_extended_modules "Running the extended checks (modules)" ${DAS_EXTENDED_MODULES})
# Checks whose answer does not depend on the host. A linux cell runs each of them, so a windows
# configure leaves them out of run_extended_all.
set(DAS_EXTENDED_HOST_INDEPENDENT
    check_workflow_matrix check_shipped_skills check_md_ascii check_wheel_repack check_manifest_render
    check_ninja_log_report check_example_games check_dasllama_site check_dasgen
    check_lint_tree check_lint_dasllama check_ast_verify_changed check_line_length check_review_gates
    check_format run_tests_dasllama_facade_lint)
set(_extended_all ${DAS_EXTENDED_CORE} ${DAS_EXTENDED_MODULES} ${DAS_EXTENDED_NIGHTLY})
if(WIN32)
    list(REMOVE_ITEM _extended_all ${DAS_EXTENDED_HOST_INDEPENDENT})
    message(STATUS "run_extended_all: a windows configure leaves out ${DAS_EXTENDED_HOST_INDEPENDENT}")
endif()
das_lane_group(run_extended_all "Running every extended check" ${_extended_all})
# run_extended_all in two jobs, both cut from _extended_all so they drop what a platform drops
# from it; a check outside DAS_EXTENDED_CORE and DAS_EXTENDED_NIGHTLY falls to the modules half.
set(_extended_all_modules ${_extended_all})
list(REMOVE_ITEM _extended_all_modules ${DAS_EXTENDED_CORE} ${DAS_EXTENDED_NIGHTLY})
set(_extended_all_core ${_extended_all})
list(REMOVE_ITEM _extended_all_core ${_extended_all_modules})
das_lane_group(run_extended_all_core "Running every extended check but the module suites" ${_extended_all_core})
das_lane_group(run_extended_all_modules "Running the module suites of every extended check" ${_extended_all_modules})

if(TARGET daslang_static-aot)
    add_custom_target(check_aot_prebuilt
        COMMAND ${CMAKE_COMMAND} -DAOT_COMPILER=$<TARGET_FILE:daslang_static-aot>
            -DRECORDS_ROOT=${CMAKE_BINARY_DIR}/daslang_static-aot_records.das -DDAS_ROOT=${PROJECT_SOURCE_DIR}
            -P ${CMAKE_CURRENT_SOURCE_DIR}/check_aot_prebuilt.cmake
        DEPENDS daslang_static-aot
        COMMENT "Checking that daslang_static-aot serves every daslib function prebuilt")
endif()

# The dasLLVM vector-math rail pins vecmath's answers on Apple silicon; the extended checks have
# no macOS cell, so the darwin build cells run it.
set(DAS_BUILD_LANE_APPLE "")
if(APPLE AND TARGET run_tests_llvm_vector_math AND NOT CMAKE_BUILD_TYPE STREQUAL "Debug")
    list(APPEND DAS_BUILD_LANE_APPLE run_tests_llvm_vector_math)
endif()
# The dasAsm tests pin the JIT's answers to the interpreter's bit for bit, NaN comparisons
# included; a fast-math interpreter answers differently, so the fast-math cell skips them.
set(DAS_BUILD_LANE_DASASM "")
if(TARGET run_tests_jit_asm AND NOT DAS_FAST_MATH AND TARGET run_tests_dasasm)
    list(APPEND DAS_BUILD_LANE_DASASM run_tests_dasasm)
endif()
set(DAS_BUILD_LANE_MATH_BITS "")
if(TARGET run_tests_math_bits AND NOT CMAKE_BUILD_TYPE STREQUAL "Debug")
    list(APPEND DAS_BUILD_LANE_MATH_BITS run_tests_math_bits)
endif()
das_lane_group(run_build "Running the build lane"
    run_tests_sweeps test-small run_tests_aot_subset check_aot_prebuilt ${DAS_BUILD_LANE_APPLE}
    ${DAS_BUILD_LANE_DASASM} ${DAS_BUILD_LANE_MATH_BITS})
das_lane_group(run_build_nightly "Running the build lane's nightly sweeps"
    run_tests_slow run_backend_sweeps test_aot_subset run_tests_watchdog run_tests_dasllama_compile)
das_lane_group(run_build_sanitizers "Running the sanitizer lane"
    run_tests_interpreter test-small)
das_lane_group(run_build_clangcl "Running the clang-cl lane"
    run_build run_tests_aot)
das_lane_group(run_build_mingw "Running the mingw lane"
    run_build run_tests_aot check_clangbind_fresh run_tests_cbind_const_preproc)
# The isolated retry of a lane whose sweep failed: the workflow chains `<lane> || <lane>_isolated`
# (cmake has no retry primitive inside one target). ctest is not retried: test-small_isolated
# replays the result the first pass recorded, and runs ctest only when the first pass never did.
if(TARGET test-small_isolated)
    get_target_property(_test_small_deps test-small MANUALLY_ADDED_DEPENDENCIES)
    if(_test_small_deps)
        add_dependencies(test-small_isolated ${_test_small_deps})
    endif()
endif()
das_lane_group(run_build_isolated "Retrying the build lane's sweeps in isolated mode"
    run_tests_sweeps_isolated test-small_isolated run_tests_aot_subset check_aot_prebuilt
    ${DAS_BUILD_LANE_APPLE} ${DAS_BUILD_LANE_DASASM} ${DAS_BUILD_LANE_MATH_BITS})
das_lane_group(run_build_sanitizers_isolated "Retrying the sanitizer lane's sweep in isolated mode"
    run_tests_interpreter_isolated test-small_isolated)
das_lane_group(run_build_mingw_isolated "Retrying the mingw lane's sweeps in isolated mode"
    run_build_isolated run_tests_aot check_clangbind_fresh run_tests_cbind_const_preproc)
das_lane_group(run_site "Running the site lane's checks"
    run_imgui2rst run_vulkan2rst stage_doc_assets)
das_lane_group(run_nightly "Running everything CI runs only on the cron"
    run_build_nightly ${DAS_EXTENDED_NIGHTLY})
das_lane_group(run_all "Running every lane this configure can build"
    run_extended_all run_doc run_build run_build_nightly)

# A lane runs daslang against the tree's own shared modules and descriptors. Under a single
# ninja invocation a relink lands while another lane is reading that module, and its descriptor
# manifest (keyed on dep size and hash) goes stale mid-read. CI never sees this: it builds in
# one step and tests in the next. The edge goes on every leaf, not on the groups - a dependency
# of a group is a sibling of its members and ninja may still run them together.
add_custom_target(das_build_products COMMENT "Building what the lanes load at runtime")
add_dependencies(das_build_products daslang)
get_property(_das_modules GLOBAL PROPERTY DAS_SHARED_MODULE_TARGETS)
if(_das_modules)
    add_dependencies(das_build_products ${_das_modules})
endif()
# the hosts and probe libraries tests load by name: tests/dasbind's [extern] bindings dlopen
# dasbind_probe, and a sweep that only compiles the corpus (the sanitizer backend job) still
# has to resolve them
foreach(_host daslang-live watchdog dasbind_probe)
    if(TARGET ${_host})
        add_dependencies(das_build_products ${_host})
    endif()
endforeach()
# what the extended checks compile and nothing they run: the nightly's hosted job that refreshes the
# sccache slot of the hosted jobs
das_lane_group(run_extended_seed "Compiling what the extended checks run"
    das_build_products daslang_static)
foreach(_lane ${DAS_EXTENDED_CORE} ${DAS_EXTENDED_MODULES} ${DAS_EXTENDED_NIGHTLY}
              test-small test-small_isolated test-big check_bundle_smoke check_aot_prebuilt
              run_tests_interpreter run_tests_interpreter_isolated
              run_tests_jit run_tests_jit_isolated run_tests_watchdog
              run_tests_jit_asm run_tests_jit_asm_isolated run_tests_dasasm
              run_tests_aot run_tests_aot_subset run_tests_llvm_aot run_tests_math_bits
              run_tests_slow run_standalone_sweep_aot standalone_sweep_jit
              check_ast_verify_tree check_lint_tree run_examples dry_run_tutorials
              check_docs_generated run_imgui2rst run_vulkan2rst stage_doc_assets)
    if(TARGET ${_lane})
        add_dependencies(${_lane} das_build_products)
    endif()
endforeach()
