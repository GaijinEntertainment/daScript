# The probe library tests/dasbind binds through [extern]: C functions whose argument shapes
# reach past the callee's registers. Built only on a host that builds and dlopens a shared
# library at test time - the mobile and wasm targets that also run the extern path share an
# ABI with a desktop lane that does - and placed in <dasroot>/lib, which dasbind's library search
# tries ahead of the system's own, so the test names it by bare file name everywhere.
if(NOT CMAKE_SIZEOF_VOID_P EQUAL 8 OR EMSCRIPTEN OR ANDROID OR IOS)
    return()
endif()

add_library(dasbind_probe SHARED probe/dasbind_probe.cpp)
set(_dasbind_probe_dir "${PROJECT_SOURCE_DIR}/lib")
set_target_properties(dasbind_probe PROPERTIES
    PREFIX ""
    LIBRARY_OUTPUT_DIRECTORY "${_dasbind_probe_dir}"
    RUNTIME_OUTPUT_DIRECTORY "${_dasbind_probe_dir}"
    LIBRARY_OUTPUT_DIRECTORY_DEBUG "${_dasbind_probe_dir}"
    LIBRARY_OUTPUT_DIRECTORY_MINSIZEREL "${_dasbind_probe_dir}"
    LIBRARY_OUTPUT_DIRECTORY_RELEASE "${_dasbind_probe_dir}"
    LIBRARY_OUTPUT_DIRECTORY_RELWITHDEBINFO "${_dasbind_probe_dir}"
    RUNTIME_OUTPUT_DIRECTORY_DEBUG "${_dasbind_probe_dir}"
    RUNTIME_OUTPUT_DIRECTORY_MINSIZEREL "${_dasbind_probe_dir}"
    RUNTIME_OUTPUT_DIRECTORY_RELEASE "${_dasbind_probe_dir}"
    RUNTIME_OUTPUT_DIRECTORY_RELWITHDEBINFO "${_dasbind_probe_dir}"
)

# A second library under the probe's file name, in a directory of its own. The lookup test names
# that directory to a child in one place of dasbind's search and the tree's lib in another, and
# checks which of the two the child bound.
# The probe depends on it, so every target list that builds the probe builds the decoy too.
add_library(dasbind_probe_decoy SHARED probe/dasbind_probe_decoy.cpp)
add_dependencies(dasbind_probe dasbind_probe_decoy)
set(_dasbind_decoy_dir "${PROJECT_SOURCE_DIR}/lib/dasbind_decoy")
set(_dasbind_decoy_archive_dir "${CMAKE_CURRENT_BINARY_DIR}/dasbind_decoy")
set_target_properties(dasbind_probe_decoy PROPERTIES
    PREFIX ""
    OUTPUT_NAME dasbind_probe
    LIBRARY_OUTPUT_DIRECTORY "${_dasbind_decoy_dir}"
    RUNTIME_OUTPUT_DIRECTORY "${_dasbind_decoy_dir}"
    ARCHIVE_OUTPUT_DIRECTORY "${_dasbind_decoy_archive_dir}"
    PDB_OUTPUT_DIRECTORY "${_dasbind_decoy_archive_dir}"
    LIBRARY_OUTPUT_DIRECTORY_DEBUG "${_dasbind_decoy_dir}"
    LIBRARY_OUTPUT_DIRECTORY_MINSIZEREL "${_dasbind_decoy_dir}"
    LIBRARY_OUTPUT_DIRECTORY_RELEASE "${_dasbind_decoy_dir}"
    LIBRARY_OUTPUT_DIRECTORY_RELWITHDEBINFO "${_dasbind_decoy_dir}"
    RUNTIME_OUTPUT_DIRECTORY_DEBUG "${_dasbind_decoy_dir}"
    RUNTIME_OUTPUT_DIRECTORY_MINSIZEREL "${_dasbind_decoy_dir}"
    RUNTIME_OUTPUT_DIRECTORY_RELEASE "${_dasbind_decoy_dir}"
    RUNTIME_OUTPUT_DIRECTORY_RELWITHDEBINFO "${_dasbind_decoy_dir}"
    ARCHIVE_OUTPUT_DIRECTORY_DEBUG "${_dasbind_decoy_archive_dir}"
    ARCHIVE_OUTPUT_DIRECTORY_MINSIZEREL "${_dasbind_decoy_archive_dir}"
    ARCHIVE_OUTPUT_DIRECTORY_RELEASE "${_dasbind_decoy_archive_dir}"
    ARCHIVE_OUTPUT_DIRECTORY_RELWITHDEBINFO "${_dasbind_decoy_archive_dir}"
)
