execute_process(
    COMMAND "${AOT_COMPILER}" -compile-only "${RECORDS_ROOT}"
    WORKING_DIRECTORY "${DAS_ROOT}"
    RESULT_VARIABLE _rc
    OUTPUT_VARIABLE _out
    ERROR_VARIABLE _out)
if(NOT _rc EQUAL 0)
    message(FATAL_ERROR "daslang_static-aot failed to compile every daslib module (${_rc}):\n${_out}")
endif()
if(_out MATCHES "has no prebuilt code")
    message(FATAL_ERROR "a daslib function served from the binary interprets:\n${_out}")
endif()
