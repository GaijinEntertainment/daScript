IF(NOT DAS_LLAMA_LLM_INCLUDED)
    SET(DAS_LLAMA_LLM_INCLUDED TRUE)
    MESSAGE(STATUS "dasLLAMA_LLM module included.")

    ADD_MODULE_DAS_FROM_DESCRIPTOR(dasllama_llm dasllama_llm)

    install(DIRECTORY ${PROJECT_SOURCE_DIR}/modules/dasLLAMA_LLM/dasllama_llm
            ${PROJECT_SOURCE_DIR}/modules/dasLLAMA_LLM/llama
            ${PROJECT_SOURCE_DIR}/modules/dasLLAMA_LLM/qwen35
        DESTINATION ${DAS_INSTALL_MODULESDIR}/dasLLAMA_LLM
        FILES_MATCHING
        PATTERN "*.das"
    )
    install(FILES ${PROJECT_SOURCE_DIR}/modules/dasLLAMA_LLM/.das_module
        DESTINATION ${DAS_INSTALL_MODULESDIR}/dasLLAMA_LLM
    )
    set_property(GLOBAL APPEND PROPERTY DAS_ARCH_EXTRACT_SPECS
        "modules/dasLLAMA_LLM/dasllama_llm|modules/dasLLAMA_LLM|${DAS_INSTALL_MODULESDIR}/dasLLAMA_LLM")
ENDIF()

if(NOT DAS_TOOLS_DISABLED)
    foreach(_home CPU CUDA Vulkan Metal)
        string(TOUPPER ${_home} _flag)
        string(TOLOWER ${_home} _dir)
        if(_home STREQUAL "CPU" OR (NOT DAS_${_flag}_DISABLED AND CMAKE_SIZEOF_VOID_P EQUAL 8
                AND (APPLE OR NOT _home STREQUAL "Metal")
                AND (NOT DEFINED DAS_MODULES_INCLUDE OR "das${_home}" IN_LIST DAS_MODULES_INCLUDE)))
            file(GLOB _home_tests RELATIVE ${PROJECT_SOURCE_DIR} ${PROJECT_SOURCE_DIR}/modules/dasLLAMA_LLM/tests/${_dir}/test_*.das)
            list(APPEND DAS_LLAMA_LLM_HOME_TESTS ${_home_tests})
        endif()
    endforeach()
    das_lane_dastest_target(run_tests_dasllama_llm COMMENT "Testing the LLM scheduler, the slot book and its extra cache, the model files, a baked image and dasllama-server over the fake model"
        JIT_FILES
            modules/dasLLAMA/tests/test_weight_image.das
            modules/dasLLAMA_LLM/tests/test_extra_cache.das
            modules/dasLLAMA_LLM/tests/test_llama_file.das
            modules/dasLLAMA_LLM/tests/test_mem_plan.das
            modules/dasLLAMA_LLM/tests/test_qwen35_file.das
            modules/dasLLAMA_LLM/tests/test_qwen35_tower.das
            modules/dasLLAMA_LLM/tests/test_scheduler.das
            modules/dasLLAMA_LLM/tests/test_slots.das
            utils/dasllama-server/test_fake_server.das)
    # the tests that open no model file; a home's batch runs them all (CLAUDE.md)
    das_lane_dastest_target(run_tests_dasllama_llm_homes COMMENT "Testing each home of the LLM families over files made up there"
        JIT_FILES ${DAS_LLAMA_LLM_HOME_TESTS} ARGS --test-names test_made_)
endif()
