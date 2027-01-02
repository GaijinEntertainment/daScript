if(EMSCRIPTEN OR ANDROID OR IOS OR DAS_NO_FILEIO)
    return()
endif()

add_executable(test_spawn_inheritance test_spawn_inheritance.cpp)
target_link_libraries(test_spawn_inheritance PRIVATE
    libDaScript ${SRC_LIBRARIES} ${DAS_MODULES_LIBS})
target_include_directories(test_spawn_inheritance PRIVATE
    ${NEED_MODULES_PATH})
SETUP_CPP11(test_spawn_inheritance)
set_target_properties(test_spawn_inheritance PROPERTIES
    FOLDER "tests-cpp/big")

add_test(NAME spawn_inheritance COMMAND test_spawn_inheritance
    WORKING_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR})
set_tests_properties(spawn_inheritance PROPERTIES LABELS "small" TIMEOUT 30)
add_dependencies(test-small test_spawn_inheritance)
