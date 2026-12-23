# CI lane targets: verify formatting / regenerated-bindings freshness. Both run
# daslang interpreted (no LLVM), so define them before the DAS_LLVM_DISABLED
# early-return below.
file(GLOB_RECURSE _das_format_inputs
    ${PROJECT_SOURCE_DIR}/daslib/*.das ${PROJECT_SOURCE_DIR}/dastest/*.das
    ${PROJECT_SOURCE_DIR}/tests/*.das ${PROJECT_SOURCE_DIR}/utils/*.das
    ${PROJECT_SOURCE_DIR}/examples/*.das ${PROJECT_SOURCE_DIR}/tutorials/*.das
    ${PROJECT_SOURCE_DIR}/modules/*.das ${PROJECT_SOURCE_DIR}/benchmarks/*.das)
add_das_target(check_format
    COMMAND $<TARGET_FILE:daslang> ${PROJECT_SOURCE_DIR}/utils/das-fmt/dasfmt.das -- --path ${PROJECT_SOURCE_DIR}/ --verify --exclude-mask ${CMAKE_BINARY_DIR}
    DEPENDS daslang ${_das_format_inputs}
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Verifying .das formatting (das-fmt --verify)"
)

add_custom_target(check_dasgen
    COMMAND $<TARGET_FILE:daslang> ${PROJECT_SOURCE_DIR}/utils/internal/dasgen/gen_bind.das
    COMMAND git diff --exit-code -- ${PROJECT_SOURCE_DIR}/src/builtin/ast_gen.inc ${PROJECT_SOURCE_DIR}/src/builtin/debugapi_gen.inc
    DEPENDS daslang
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Checking generated builtin .inc files are up to date (dasgen)"
)

# check_lint_tree lints DAS_CHUNKS of the tree in parallel, each chunk one process that compiles the
# shared modules its files require once. LINT019 needs every compile's nolint
set(_lint_roots daslib utils modules tutorials examples tests src)
list(TRANSFORM _lint_roots PREPEND "${PROJECT_SOURCE_DIR}/" OUTPUT_VARIABLE _lint_globs)
list(TRANSFORM _lint_globs APPEND "/*.das")
file(GLOB_RECURSE _lint_files RELATIVE ${PROJECT_SOURCE_DIR} CONFIGURE_DEPENDS ${_lint_globs})
list(FILTER _lint_files EXCLUDE REGEX "(^|/)(\\.[^/]*|node_modules|_[^/]*)(/|$)")
# modules/dasLLAMA and modules/dasLLAMA_LLM lint in check_lint_dasllama - one process over both instead of its engine graph compiled per chunk
list(FILTER _lint_files EXCLUDE REGEX "^modules/dasLLAMA(_LLM)?/")
list(LENGTH _lint_files _lint_count)
math(EXPR _lint_size "(${_lint_count} + 127) / 128")
set(_lint_daslib_files ${_lint_files})
list(FILTER _lint_daslib_files INCLUDE REGEX "^daslib/")
list(FILTER _lint_daslib_files EXCLUDE REGEX "^daslib/just_in_time[.]das$")
list(FILTER _lint_files EXCLUDE REGEX "^daslib/")
list(APPEND _lint_files daslib/just_in_time.das)
DAS_CHUNKS(_lint_chunks ${_lint_size} ${_lint_files})
DAS_CHUNKS(_lint_daslib_chunks ${_lint_size} ${_lint_daslib_files})
# the depfile names what each lint compile read; the .lint_config files and rule documents lint reads while it runs are listed here
file(GLOB _lint_run_inputs ${PROJECT_SOURCE_DIR}/*.md ${PROJECT_SOURCE_DIR}/.lint_config)
list(TRANSFORM _lint_roots PREPEND "${PROJECT_SOURCE_DIR}/" OUTPUT_VARIABLE _lint_input_globs)
list(TRANSFORM _lint_input_globs APPEND "/*.md" OUTPUT_VARIABLE _lint_md_globs)
list(TRANSFORM _lint_input_globs APPEND "/.lint_config" OUTPUT_VARIABLE _lint_config_globs)
file(GLOB_RECURSE _lint_tree_inputs CONFIGURE_DEPENDS ${_lint_md_globs} ${_lint_config_globs})
list(FILTER _lint_tree_inputs EXCLUDE REGEX "/(\\.[^/]+|node_modules)/")
list(APPEND _lint_run_inputs ${_lint_tree_inputs})
set(_lint_targets)
foreach(_n ${_lint_chunks})
    add_das_target(lint_tree_chunk_${_n}
        COMMAND $<TARGET_FILE:daslang> ./utils/lint/main.das -- ${_lint_chunks_${_n}} -q --silent
        DEPENDS daslang ${_lint_run_inputs} WORKING_DIRECTORY ${PROJECT_SOURCE_DIR})
    list(APPEND _lint_targets lint_tree_chunk_${_n})
endforeach()
foreach(_n ${_lint_daslib_chunks})
    add_das_target(lint_daslib_chunk_${_n}
        COMMAND $<TARGET_FILE:daslang> ./utils/lint/main.das -- ${_lint_daslib_chunks_${_n}} -q --silent --cop no_aliasing=true --cop no_global_variables=true
        DEPENDS daslang ${_lint_run_inputs} WORKING_DIRECTORY ${PROJECT_SOURCE_DIR})
    list(APPEND _lint_targets lint_daslib_chunk_${_n})
endforeach()
# LINT036 reads Markdown alone: one walk from the root, where no chunk's folder walk reaches;
# no stamp, since no input list names every document it reads
add_custom_target(lint_doc_numbers
    COMMAND $<TARGET_FILE:daslang> ./utils/lint/main.das -- ARCHITECTURE.md --enable LINT036 -q --silent
    DEPENDS daslang
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Checking every Markdown file for numbered sections and citations by number (LINT036)"
)
list(APPEND _lint_targets lint_doc_numbers)
add_custom_target(check_lint_tree DEPENDS ${_lint_targets})
file(GLOB_RECURSE _lint_dasllama_files CONFIGURE_DEPENDS ${PROJECT_SOURCE_DIR}/modules/dasLLAMA/*.das ${PROJECT_SOURCE_DIR}/modules/dasLLAMA_LLM/*.das)
add_das_target(check_lint_dasllama
    COMMAND $<TARGET_FILE:daslang> ./utils/lint/main.das -- modules/dasLLAMA modules/dasLLAMA_LLM -q --silent
    DEPENDS daslang ${_lint_run_inputs} ${_lint_dasllama_files} WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Linting modules/dasLLAMA and modules/dasLLAMA_LLM in one process, its engine graph compiled once")

set(_dupe_paths -p daslib -p utils -p src)
file(GLOB _dupe_entries LIST_DIRECTORIES true RELATIVE ${PROJECT_SOURCE_DIR} ${PROJECT_SOURCE_DIR}/modules/*/*)
foreach(_e IN LISTS _dupe_entries)
    if(_e MATCHES "\\.das$" OR (IS_DIRECTORY ${PROJECT_SOURCE_DIR}/${_e} AND NOT _e MATCHES "/(tutorials|examples)$"))
        list(APPEND _dupe_paths -p ${_e})
    endif()
endforeach()
add_custom_target(check_duplicates
    COMMAND $<TARGET_FILE:daslang> utils/detect-dupe/main.das -- ${_dupe_paths} --no-fuzzy --min-tokens 64
    DEPENDS daslang
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Reporting exact duplicate function bodies across daslib, utils, src and modules")

# watchdog: the supervisor as a standalone context on the full runtime - libDaScript, dasHV,
# dasStdDlg (the tray icon) and dasStbImage (the icon file's PNG decoder) as static archives, no
# compiler, no shared module, no lock on the files it deploys (the shape of
# examples/standalone/06_full_runtime). Lands in bin/ and installs beside daslang. It needs no
# LLVM, so it sits above the -exe utilities' early return; the module targets exist only when
# their modules are enabled and included.
if(TARGET libDasModuleHV AND TARGET libDasModuleStdDlg AND TARGET libDasModuleStbImage)
    set(WATCHDOG_GEN "${CMAKE_CURRENT_BINARY_DIR}/_watchdog_ctx_generated")
    file(MAKE_DIRECTORY "${WATCHDOG_GEN}")
    file(GLOB WATCHDOG_DAS_SOURCES CONFIGURE_DEPENDS "${PROJECT_SOURCE_DIR}/utils/watchdog/*.das")
    add_custom_command(
        OUTPUT "${WATCHDOG_GEN}/main.das.cpp" "${WATCHDOG_GEN}/main.das.h"
        COMMAND $<TARGET_FILE:daslang>
            "${PROJECT_SOURCE_DIR}/utils/aot/main.das"
            -- -ctx "${PROJECT_SOURCE_DIR}/utils/watchdog/main.das"
            "${WATCHDOG_GEN}/"
        DEPENDS daslang
            ${WATCHDOG_DAS_SOURCES}
            "${PROJECT_SOURCE_DIR}/utils/aot/main.das"
            "${PROJECT_SOURCE_DIR}/daslib/aot_standalone.das"
            "${PROJECT_SOURCE_DIR}/daslib/aot_cpp.das"
        "${PROJECT_SOURCE_DIR}/daslib/c_api_header.das"
        WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}"
        COMMENT "Standalone AOT (full runtime): watchdog"
        VERBATIM
    )
    add_executable(watchdog
        "${PROJECT_SOURCE_DIR}/utils/watchdog/main.cpp" "${WATCHDOG_GEN}/main.das.cpp")
    target_include_directories(watchdog PRIVATE
        "${WATCHDOG_GEN}"
        ${NEED_MODULES_PATH}
        "${PROJECT_SOURCE_DIR}/modules/dasHV/hv/$<CONFIG>/include")
    target_link_libraries(watchdog PRIVATE libDaScript ${SRC_LIBRARIES} libDasModuleHV libDasModuleStdDlg libDasModuleStbImage)
    SETUP_CPP11(watchdog)
    SETUP_BIN_RPATH(watchdog)
    set_target_properties(watchdog PROPERTIES
        RUNTIME_OUTPUT_DIRECTORY ${PROJECT_SOURCE_DIR}/bin
        FOLDER "utils")
    if(NOT MSVC AND CMAKE_BUILD_TYPE STREQUAL "Release")
        add_custom_command(TARGET watchdog POST_BUILD
            COMMAND ${CMAKE_STRIP} $<TARGET_FILE:watchdog>
            COMMENT "Stripping watchdog")
    endif()
    # A multi-config generator lands the exe in bin/<Config>/; the checked-in LSP plugin manifest
    # and every other hand-written spelling name bin/watchdog, so the built exe is copied there too
    get_property(_DAS_WATCHDOG_MULTI_CONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
    if(_DAS_WATCHDOG_MULTI_CONFIG)
        add_custom_command(TARGET watchdog POST_BUILD
            COMMAND ${CMAKE_COMMAND} -E copy_if_different $<TARGET_FILE:watchdog> ${PROJECT_SOURCE_DIR}/bin/$<TARGET_FILE_NAME:watchdog>
            COMMENT "Copying watchdog to bin/")
    endif()
    INSTALL(TARGETS watchdog RUNTIME DESTINATION ${DAS_INSTALL_BINDIR})
    add_test(NAME watchdog_smoke
        COMMAND ${CMAKE_COMMAND}
            -DWATCHDOG=$<TARGET_FILE:watchdog>
            -DDASLANG=$<TARGET_FILE:daslang>
            -DDAS_ROOT=${PROJECT_SOURCE_DIR}
            -DWORK_DIR=${CMAKE_CURRENT_BINARY_DIR}/watchdog_smoke
            -P ${PROJECT_SOURCE_DIR}/utils/watchdog/smoke_test.cmake)
    set_tests_properties(watchdog_smoke PROPERTIES LABELS "small" TIMEOUT 120)
    if(TARGET test-small)
        add_dependencies(test-small watchdog)
    endif()
endif()


set(_lane_util_bin ${UTIL_BIN_DIR})


das_lane_dastest_target(run_tests_daspkg COMMENT "Testing daspkg"
    FILES utils/daspkg/test_daspkg_names_versions.das utils/daspkg/test_daspkg_cli.das
          utils/daspkg/test_daspkg_lockfile.das utils/daspkg/test_daspkg_commands.das
          utils/daspkg/test_daspkg_install.das utils/daspkg/test_daspkg_index.das
          utils/daspkg/test_daspkg_manifest.das utils/daspkg/test_daspkg_release.das
          utils/daspkg/uncategorized.das
    ARGS --timeout 600)
add_custom_target(run_daspkg_tests
    COMMAND $<TARGET_FILE:daslang> ${PROJECT_SOURCE_DIR}/dastest/dastest.das -- --color --failures-only
            --test ${PROJECT_SOURCE_DIR}/utils/daspkg/test_daspkg_git.das --timeout 1200
    COMMAND ${CMAKE_COMMAND} -DDASLANG=$<TARGET_FILE:daslang> -DROOT=${PROJECT_SOURCE_DIR}
            -DOUT=${CMAKE_CURRENT_BINARY_DIR} -P ${PROJECT_SOURCE_DIR}/utils/daspkg/index_sweep.cmake
    DEPENDS daslang
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Testing daspkg: the unit and fixture-repo suites, then every daspkg-index package at default-branch HEAD"
    USES_TERMINAL
)
add_dependencies(run_daspkg_tests run_tests_daspkg)

if(NOT DAS_SQLITE_DISABLED)
    set(BENCH_STAND_OUT ${CMAKE_BINARY_DIR}/bench-stand CACHE PATH "Where run_bench_stand writes runs/ and site/")
    set(BENCH_STAND_ARGS "" CACHE STRING "Extra benchctl run arguments, e.g. --filter core/math/ --repeat 1")
    # the jit lane runs `daslang -jit`; a linked test_llvm_aot host is picked up when a box built
    # one, but the night never builds it - its LLVM-AOT corpus batches same-named modules
    set(_bench_stand_deps daslang)
    foreach(_t test_aot_bench dasModuleSQLITE dasModulePUGIXML dasModuleAudio dasModuleMinfft
            dasModuleTerminal dasModuleUnitTest dasModuleLLVM)
        if(TARGET ${_t})
            list(APPEND _bench_stand_deps ${_t})
        endif()
    endforeach()
    add_custom_target(run_bench_stand
        COMMAND ${CMAKE_COMMAND} -DDASLANG=$<TARGET_FILE:daslang> -DROOT=${PROJECT_SOURCE_DIR}
                -DOUT=${BENCH_STAND_OUT} "-DARGS=${BENCH_STAND_ARGS}"
                -P ${PROJECT_SOURCE_DIR}/utils/internal/bench-stand/stand.cmake
        DEPENDS ${_bench_stand_deps}
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
        COMMENT "Benchmarking the tree into ${BENCH_STAND_OUT}"
        USES_TERMINAL
    )
endif()

das_lane_dastest_target(run_tests_mcp_tools
    COMMENT "Testing the MCP tools"
    FILES utils/mcp/test_tools_arch_discover.das utils/mcp/test_tools_build.das
          utils/mcp/test_tools_corpus.das utils/mcp/test_tools_cpp.das
          utils/mcp/test_tools_format.das utils/mcp/test_tools_launch.das
          utils/mcp/test_tools_lint.das utils/mcp/test_tools_load_module.das
          utils/mcp/test_tools_modules.das utils/mcp/test_tools_navigation.das
          utils/mcp/test_tools_project_root.das utils/mcp/test_tools_search.das
          utils/mcp/uncategorized.das utils/mcp/uncategorized_no_aot.das
)

das_lane_dastest_target(run_tests_dap_bridge COMMENT "Testing the DAP MCP bridge"
    FILES utils/dap/test_dap_bridge.das ARGS --timeout 900)

das_lane_dastest_target(run_tests_review_md COMMENT "Testing review-md discovery, the make-pr gates and preflight"
    FILES utils/internal/review-md/test_scan.das utils/internal/review-md/uncategorized.das
          utils/internal/review-md/test_walkers.das utils/internal/make-pr/test_gates.das
          utils/internal/preflight/tests)

das_lane_dastest_target(run_tests_dastest COMMENT "Testing dastest's own suite" FILES dastest/tests)

das_lane_dastest_target(run_tests_pr_babysit COMMENT "Testing the pr-babysit verdict core"
    FILES utils/internal/pr-babysit/uncategorized.das)

set(_ci_dasweb_playground)
foreach(_s test_samples_store test_curated_import test_playground_config test_playground_server test_build_queue test_build_artifacts test_build_endpoints)
    list(APPEND _ci_dasweb_playground utils/internal/dasweb-playground/${_s}.das)
endforeach()
das_lane_dastest_target(run_tests_dasweb_playground COMMENT "Testing dasweb-playground" FILES ${_ci_dasweb_playground})

set(_ci_dasllama_ladder)
foreach(_s test_ladder_store test_ladder_config test_ladder_server test_deploy_caddy)
    list(APPEND _ci_dasllama_ladder utils/internal/dasllama-ladder/${_s}.das)
endforeach()
das_lane_dastest_target(run_tests_dasllama_ladder COMMENT "Testing dasllama-ladder" FILES ${_ci_dasllama_ladder})

set(_ci_dasweb_buildd)
foreach(_s test_buildd_config test_buildd_core test_buildd_client uncategorized)
    list(APPEND _ci_dasweb_buildd utils/internal/dasweb-buildd/${_s}.das)
endforeach()
das_lane_dastest_target(run_tests_dasweb_buildd COMMENT "Testing dasweb-buildd" FILES ${_ci_dasweb_buildd})

add_das_target(run_tests_dasweb_verify
    COMMAND $<TARGET_FILE:daslang> ${PROJECT_SOURCE_DIR}/dastest/dastest.das -- --color --failures-only --test ${PROJECT_SOURCE_DIR}/utils/internal/dasweb-verify/test_verify_core.das
    COMMAND $<TARGET_FILE:daslang> ./utils/internal/dasweb-verify/main.das
    DEPENDS daslang
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Testing dasweb-verify and compiling the curated samples"
)

add_custom_target(check_review_gates
    COMMAND $<TARGET_FILE:daslang> ./utils/internal/review-md/all.das
    DEPENDS daslang
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Running every REVIEW.das gate"
)

add_das_target(check_gated_das
    COMMAND $<TARGET_FILE:daslang> utils/internal/preflight/main.das -- --only ci-das
    DEPENDS daslang
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Compiling the CI-only das surface (ci_only_das.txt)"
)

add_das_target(check_ast_verify_changed
    COMMAND ${CMAKE_COMMAND} -E env DAS_LOG_LEVEL=info $<TARGET_FILE:daslang> ./utils/ast-verify/main.das -- --changed
    DEPENDS daslang
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Running --ast-verify-batch over the .das files changed against origin/DAS_CI_BASE_REF"
)

add_custom_target(check_line_length
    COMMAND $<TARGET_FILE:daslang> ./utils/internal/line-length/main.das
    DEPENDS daslang
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Checking the line length of the lines changed against origin/master"
)

# key on the GENERATOR, not the compiler: MSVC+Ninja (release CI) is single-config, so its exes land in plain bin/
get_property(_DAS_UTILS_MULTI_CONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(_DAS_UTILS_MULTI_CONFIG)
    set(UTIL_BIN_DIR ${PROJECT_SOURCE_DIR}/bin/${CMAKE_CFG_INTDIR})
else()
    set(UTIL_BIN_DIR ${PROJECT_SOURCE_DIR}/bin)
endif()

# each shipped tool is a copy of daslang: started under a tool's name, daslang runs that tool as `daslang -tool <name>`
set(DAS_UTILS_SHIPPED_EXES lint daspkg dascov detect-dupe das-fmt dastest)
if(NOT DAS_SQLITE_DISABLED)
    list(APPEND DAS_UTILS_SHIPPED_EXES benchctl)
endif()
set(_das_shipped_exe_copies)
foreach(util ${DAS_UTILS_SHIPPED_EXES})
    list(APPEND _das_shipped_exe_copies
        COMMAND ${CMAKE_COMMAND} -E copy_if_different $<TARGET_FILE:daslang> $<TARGET_FILE_DIR:daslang>/${util}.exe)
    # the installed daslang, not the build tree's: install(TARGETS) rewrote its rpath to the bundle's lib/
    install(CODE "
        set(_das_bin \"\$ENV{DESTDIR}\${CMAKE_INSTALL_PREFIX}/${DAS_INSTALL_BINDIR}\")
        message(STATUS \"Installing: \${_das_bin}/${util}.exe\")
        execute_process(COMMAND \"\${CMAKE_COMMAND}\" -E copy \"\${_das_bin}/$<TARGET_FILE_NAME:daslang>\" \"\${_das_bin}/${util}.exe\"
            RESULT_VARIABLE _das_copy_rc)
        if(NOT _das_copy_rc EQUAL 0)
            message(FATAL_ERROR \"could not copy the installed daslang to \${_das_bin}/${util}.exe\")
        endif()
    ")
endforeach()
add_custom_target(das_shipped_exes ALL
    ${_das_shipped_exe_copies}
    DEPENDS daslang
    COMMENT "Copying daslang beside itself as each shipped tool exe")

# every arm spawns the lint tool as a child; a Windows Debug child runs past dastest's suite
# timeout, so that cell leaves the ctest out and run_utils_tests keeps the file
if(NOT DAS_TESTS_DISABLED AND NOT (WIN32 AND CMAKE_BUILD_TYPE STREQUAL "Debug"))
    file(GLOB _lint_project_tests CONFIGURE_DEPENDS
        ${PROJECT_SOURCE_DIR}/utils/lint/tests/module_cache/project_*.das)
    foreach(_test ${_lint_project_tests})
        get_filename_component(_name ${_test} NAME_WE)
        add_test(NAME lint_${_name} COMMAND daslang
            -no-module-cache ${PROJECT_SOURCE_DIR}/dastest/dastest.das --
            --test ${_test} --failures-only)
        set_tests_properties(lint_${_name} PROPERTIES LABELS "small"
            WORKING_DIRECTORY ${PROJECT_SOURCE_DIR})
    endforeach()
    add_dependencies(test-small daslang)
endif()

if(DAS_LLVM_DISABLED)
    return()
endif()

# internal drivers built with daslang -exe (needs LLVM); entries are paths relative to utils/,
# the exe/target name is the basename
set(DAS_UTILS
    internal/jit
)

# Collect daslib and LLVM daslib sources as dependencies. jit is a compiler-
# driver: edits anywhere under modules/dasLLVM/ (llvm_exe.das,
# llvm_jit_run.das, bindings/*.das) must trigger a jit.exe rebuild. Use a
# recursive glob so subdirs are covered.
file(GLOB DASLIB_SOURCES ${PROJECT_SOURCE_DIR}/daslib/*.das)
file(GLOB_RECURSE DASLLVM_DASLIB_SOURCES ${PROJECT_SOURCE_DIR}/modules/dasLLVM/*.das)

foreach(util_path ${DAS_UTILS})
    get_filename_component(util ${util_path} NAME)
    set(UTIL_MAIN ${PROJECT_SOURCE_DIR}/utils/${util_path}/main.das)

    # --jit-register-all-modules: the exe compiles daslang at run time, so a require of math/fio/ast_core/... resolves
    add_custom_command(
        OUTPUT  ${UTIL_BIN_DIR}/${util}.exe
        COMMAND daslang -exe -output ${UTIL_BIN_DIR}/${util}.exe ${UTIL_MAIN}
                -- --jit-register-all-modules
                ${DAS_JIT_LINKER_STRING}
        DEPENDS ${UTIL_MAIN} daslang ${DASLIB_SOURCES} ${DASLLVM_DASLIB_SOURCES}
        WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
        COMMENT "Building ${util} executable (daslang -exe)"
    )

    add_custom_target(${util}_exe DEPENDS ${UTIL_BIN_DIR}/${util}.exe)
endforeach()

add_custom_target(all_utils_exe ALL)
foreach(util_path ${DAS_UTILS})
    get_filename_component(util ${util_path} NAME)
    add_dependencies(all_utils_exe ${util}_exe)
endforeach()

# Prewarm the JIT dll cache for the whole test tree. The walk applies tests/.das_test, so the
# module-gated folders follow the build's module set; gc stays excluded by name because the
# filter skips it only on a `-jit` argv, which jit.exe does not carry (heap_collect can't see
# jitted-frame locals). Reuses the jit_exe target built by the foreach above (bin/jit.exe, built
# with --jit-register-all-modules). Run explicitly:
#   ninja jit_cache_all_tests
add_custom_target(jit_cache_all_tests
    COMMAND ${UTIL_BIN_DIR}/jit.exe ${PROJECT_SOURCE_DIR}/tests --parallel 0 $<IF:$<CONFIG:Debug>,--jit-opt-level=0,--jit-opt-level=3> --exclude gc
    DEPENDS jit_exe
    WORKING_DIRECTORY ${UTIL_BIN_DIR}
    COMMENT "JIT-compiling tests/ into the .cache/daslang folder"
)

# Deletes every cached JIT artifact the DAS_JIT_MANIFEST directory does not name: run it after the
# test runs that recorded there (modules/dasLLVM/ARCHITECTURE_CODEGEN_IDENTITY.md#jit-cache-sweep).
add_custom_target(jit_cache_sweep
    COMMAND ${CMAKE_COMMAND} -E env DAS_LOG_LEVEL=info ${UTIL_BIN_DIR}/jit.exe --sweep
    DEPENDS jit_exe
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Deleting the cached JIT artifacts DAS_JIT_MANIFEST does not name"
)

SET(DAS_UTILS_TO_TEST
    internal/arch-extract/tests
    dascov
    lint
    detect-dupe
    find-dupe/tests
    gen1-to-gen2/tests
    internal/hygiene
    internal/preflight/tests
    internal/ast-fuzz
    benchctl/tests
    internal/requirefix
    internal/test-release
    internal/line-length/test_line_length.das
    internal/test-audit/uncategorized_no_aot.das
    common/tests
    daspkg/test_daspkg_names_versions.das
    daspkg/test_daspkg_cli.das
    daspkg/test_daspkg_lockfile.das
    daspkg/test_daspkg_commands.das
    daspkg/test_daspkg_install.das
    daspkg/test_daspkg_index.das
    daspkg/test_daspkg_manifest.das
    daspkg/test_daspkg_release.das
    daspkg/uncategorized.das
    daslang/tests
    dasllama-server/uncategorized.das
    watchdog/tests
)

set(_utils_tests_grammar "")
if(NOT DAS_TREE_SITTER_DISABLED)
    set(_utils_tests_grammar tree_sitter_daslang)
endif()
FOREACH(_das ${DAS_UTILS_TO_TEST})
    LIST(APPEND _run_utils_tests
        COMMAND ${CMAKE_COMMAND} -E echo "Running tests ${_das}"
        COMMAND daslang ${PROJECT_SOURCE_DIR}/dastest/dastest.das -- --color --failures-only --test ${PROJECT_SOURCE_DIR}/utils/${_das}
        DEPENDS ${_utils_tests_grammar}
    )
ENDFOREACH()

SET(DAS_UTILS_TO_COMPILE
    dasllama-server/test_openai_server.das
    dasllama-server/test_openai_server_mtp.das
)

FOREACH(_das ${DAS_UTILS_TO_COMPILE})
    LIST(APPEND _run_utils_tests
        COMMAND ${CMAKE_COMMAND} -E echo "Compiling tests ${_das}"
        COMMAND daslang ${PROJECT_SOURCE_DIR}/dastest/dastest.das -- --color --failures-only --compile-only --test ${PROJECT_SOURCE_DIR}/utils/${_das}
    )
ENDFOREACH()

add_das_target(run_utils_tests
    ${_run_utils_tests}
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Running utils tests"
)
# what the suites run against. preflight builds this target and runs the suites itself, beside
# its other lanes, from the list below: a line is `test <path>` or `compile <path>`
add_custom_target(run_utils_tests_products)
add_dependencies(run_utils_tests_products daslang ${_utils_tests_grammar} das_shipped_exes)
add_dependencies(run_utils_tests run_utils_tests_products)
set(_utils_tests_list "")
foreach(_das ${DAS_UTILS_TO_TEST})
    string(APPEND _utils_tests_list "test utils/${_das}\n")
endforeach()
foreach(_das ${DAS_UTILS_TO_COMPILE})
    string(APPEND _utils_tests_list "compile utils/${_das}\n")
endforeach()
file(WRITE ${CMAKE_BINARY_DIR}/run_utils_tests.txt "${_utils_tests_list}")

# -exe codegen check: the exes sit in bin/ for the runtime library, never under a shipped tool's name
add_das_target(check_standalone_exes
    COMMAND $<TARGET_FILE:daslang> -exe -output ${PROJECT_SOURCE_DIR}/bin/das-fmt-standalone.exe ./utils/das-fmt/dasfmt.das
    COMMAND $<TARGET_FILE:daslang> -exe -output ${PROJECT_SOURCE_DIR}/bin/das-lint.exe ./utils/lint/main.das
    DEPENDS daslang
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Building the standalone das-fmt and das-lint executables"
)
add_custom_target(check_format_exe
    COMMAND ${PROJECT_SOURCE_DIR}/bin/das-fmt-standalone.exe --path ${PROJECT_SOURCE_DIR}/ --verify --exclude-mask ${CMAKE_BINARY_DIR}
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Verifying .das formatting with the standalone das-fmt"
)
add_dependencies(check_format_exe check_standalone_exes)
# the lint suites spawn bin/das-lint.exe when a fresh one is there (lint/tests/_lint_cli.das);
# built first, so a lane never meets a half-written exe or a stale one
add_dependencies(run_utils_tests_products check_standalone_exes)
# the lint_project_* ctests spawn the lint tool some thirty times a file: the exe starts at once,
# the script form compiles the tool on every spawn and outruns dastest's suite watchdog
if(TARGET test-small)
    add_dependencies(test-small check_standalone_exes)
endif()

add_das_target(run_coverage
    COMMAND $<TARGET_FILE:daslang> ${PROJECT_SOURCE_DIR}/dastest/dastest.das -- --cov-path ${CMAKE_CURRENT_BINARY_DIR}/coverage.lcov --color --failures-only --test ${PROJECT_SOURCE_DIR}/tests/language --timeout 1800
    COMMAND $<TARGET_FILE:daslang> -tool dascov ${CMAKE_CURRENT_BINARY_DIR}/coverage.lcov --exclude tests/language
    DEPENDS daslang
    WORKING_DIRECTORY ${PROJECT_SOURCE_DIR}
    COMMENT "Coverage of tests/language (dastest --cov-path + dascov)"
)
