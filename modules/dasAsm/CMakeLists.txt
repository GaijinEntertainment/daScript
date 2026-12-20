IF(NOT DAS_ASM_INCLUDED)
    SET(DAS_ASM_INCLUDED TRUE)
    MESSAGE(STATUS "dasAsm module included.")

    ADD_MODULE_DAS_FROM_DESCRIPTOR(asm asm)

    install(DIRECTORY ${PROJECT_SOURCE_DIR}/modules/dasAsm/asm
        DESTINATION ${DAS_INSTALL_MODULESDIR}/dasAsm
        FILES_MATCHING
        PATTERN "*.das"
    )
    install(FILES ${PROJECT_SOURCE_DIR}/modules/dasAsm/.das_module
        DESTINATION ${DAS_INSTALL_MODULESDIR}/dasAsm
    )
    set_property(GLOBAL APPEND PROPERTY DAS_ARCH_EXTRACT_SPECS
        "modules/dasAsm/asm|modules/dasAsm|${DAS_INSTALL_MODULESDIR}/dasAsm")

    if(NOT DAS_TOOLS_DISABLED)
        das_lane_dastest_target(run_tests_dasasm COMMENT "Testing dasAsm"
            FILES
                modules/dasAsm/tests/test_asm_x64.das
                modules/dasAsm/tests/test_jit_x64.das
                modules/dasAsm/tests/test_jit_x64_intrin.das
                modules/dasAsm/tests/test_jit_x64_lanes.das
                modules/dasAsm/tests/uncategorized.das
        )
    endif()

ENDIF()
