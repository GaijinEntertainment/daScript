# MODE=record runs the small ctest label and writes RESULT. MODE=replay is a lane's isolated retry:
# when the lane's first pass already recorded a result, that result stands and ctest does not rerun.
if(MODE STREQUAL "replay" AND EXISTS "${RESULT}")
    file(READ "${RESULT}" _recorded)
    message("test-small: the lane's first pass ran ctest; its result stands: ${_recorded}")
    if(NOT _recorded STREQUAL "passed")
        message(FATAL_ERROR "test-small failed in the lane's first pass")
    endif()
    return()
endif()
file(REMOVE "${RESULT}")
execute_process(
    COMMAND "${CTEST}" --build-config "${CONFIG}" -L small --output-on-failure
    WORKING_DIRECTORY "${BINARY_DIR}"
    RESULT_VARIABLE _rc)
if(_rc EQUAL 0)
    file(WRITE "${RESULT}" "passed")
else()
    file(WRITE "${RESULT}" "failed (${_rc})")
    message(FATAL_ERROR "test-small: ctest failed (${_rc})")
endif()
