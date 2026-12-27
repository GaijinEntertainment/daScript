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
    das_lane_dastest_target(run_tests_dasllama_llm COMMENT "Testing the LLM scheduler, the slot book and its extra cache, the model files, a picture tower, a baked image and dasllama-server over the fake model"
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
endif()
