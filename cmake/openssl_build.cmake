cmake_minimum_required(VERSION 3.24)

function(das_openssl_fingerprint root output)
    foreach(name IN ITEMS include/openssl/ssl.h include/openssl/opensslv.h
            lib/libssl.lib lib/libcrypto.lib)
        if(NOT EXISTS "${root}/${name}")
            set(${output} "" PARENT_SCOPE)
            return()
        endif()
    endforeach()
    file(GLOB_RECURSE files RELATIVE "${root}"
        "${root}/include/*" "${root}/lib/*.lib")
    list(SORT files)
    set(identity "")
    foreach(name IN LISTS files)
        file(SHA256 "${root}/${name}" digest)
        string(APPEND identity "${name}:${digest}\n")
    endforeach()
    string(SHA256 digest "${identity}")
    set(${output} "${digest}" PARENT_SCOPE)
endfunction()

function(das_openssl_complete root output)
    set(${output} FALSE PARENT_SCOPE)
    if(EXISTS "${root}/complete")
        file(READ "${root}/complete" expected)
        das_openssl_fingerprint("${root}" actual)
        if(actual AND actual STREQUAL expected)
            set(${output} TRUE PARENT_SCOPE)
        endif()
    endif()
endfunction()

function(das_openssl_download url hash path)
    file(DOWNLOAD "${url}" "${path}" EXPECTED_HASH "${hash}"
        TLS_VERIFY ON INACTIVITY_TIMEOUT 60 TIMEOUT 600 STATUS status)
    list(GET status 0 code)
    if(NOT code EQUAL 0)
        message(FATAL_ERROR "OpenSSL download failed: ${status}")
    endif()
endfunction()

function(das_openssl_workers output)
    set(workers "$ENV{CMAKE_BUILD_PARALLEL_LEVEL}")
    if(workers STREQUAL "")
        cmake_host_system_information(RESULT workers QUERY NUMBER_OF_LOGICAL_CORES)
    elseif(NOT workers MATCHES "^[1-9][0-9]*$")
        message(FATAL_ERROR "Invalid CMAKE_BUILD_PARALLEL_LEVEL: ${workers}")
    endif()
    set(${output} "${workers}" PARENT_SCOPE)
endfunction()

function(das_openssl_compile source jom workers)
    set(include "$ENV{INCLUDE}")
    set(kept)
    foreach(path IN LISTS include)
        file(TO_CMAKE_PATH "${path}" normalized)
        string(TOLOWER "${normalized}" normalized)
        if(NOT normalized MATCHES "/lib/clang/")
            list(APPEND kept "${path}")
        endif()
    endforeach()
    set(ENV{INCLUDE} "${kept}")
    execute_process(COMMAND perl Configure "${OPENSSL_ARCH}" no-shared
        no-makedepend no-tests -FS "CC=${OPENSSL_COMPILER}" --libdir=lib
        "--prefix=${OPENSSL_ROOT_DIR}" "--openssldir=${OPENSSL_ROOT_DIR}"
        WORKING_DIRECTORY "${source}" COMMAND_ERROR_IS_FATAL ANY)
    message(STATUS "OpenSSL: JOM build with ${workers} workers")
    execute_process(COMMAND "${jom}" -j "${workers}" build_sw
        WORKING_DIRECTORY "${source}" COMMAND_ERROR_IS_FATAL ANY)
    execute_process(COMMAND "${jom}" -j "${workers}" install_sw
        WORKING_DIRECTORY "${source}" COMMAND_ERROR_IS_FATAL ANY)
    das_openssl_fingerprint("${OPENSSL_ROOT_DIR}" fingerprint)
    if(NOT fingerprint)
        message(FATAL_ERROR "OpenSSL installation is incomplete")
    endif()
    file(WRITE "${OPENSSL_ROOT_DIR}/complete" "${fingerprint}")
endfunction()

function(das_openssl_build)
    das_openssl_workers(workers)
    get_filename_component(cache "${OPENSSL_ROOT_DIR}" DIRECTORY)
    file(MAKE_DIRECTORY "${cache}")
    file(LOCK "${cache}/build.lock" GUARD FUNCTION TIMEOUT 3600)
    das_openssl_complete("${OPENSSL_ROOT_DIR}" complete)
    if(complete)
        message(STATUS "OpenSSL: reusing ${OPENSSL_ROOT_DIR}")
        return()
    endif()
    file(REMOVE_RECURSE "${OPENSSL_ROOT_DIR}")
    file(MAKE_DIRECTORY "${OPENSSL_ROOT_DIR}")
    find_program(jom NAMES jom)
    if(NOT jom)
        set(jom "${cache}/jom-1.1.7/jom.exe")
        if(NOT EXISTS "${jom}")
            das_openssl_download(
                "https://download.qt.io/official_releases/jom/jom_1_1_7.zip"
                "SHA512=f48ffee06d10012100adf7bf89059a5fee17d97a7f7cb25d0e216be939c366f26014688107d9ed4ce43845a2bea2601d22813df462358c87449723e297f14677"
                "${cache}/jom.zip")
            file(ARCHIVE_EXTRACT INPUT "${cache}/jom.zip"
                DESTINATION "${cache}/jom-1.1.7")
            file(REMOVE "${cache}/jom.zip")
        endif()
    endif()
    file(REMOVE_RECURSE "${OPENSSL_WORK}")
    file(MAKE_DIRECTORY "${OPENSSL_WORK}")
    das_openssl_download(
        "https://www.openssl.org/source/openssl-3.5.1.tar.gz"
        "SHA256=529043b15cffa5f36077a4d0af83f3de399807181d607441d734196d889b641f"
        "${OPENSSL_WORK}/source.tar.gz")
    file(ARCHIVE_EXTRACT INPUT "${OPENSSL_WORK}/source.tar.gz"
        DESTINATION "${OPENSSL_WORK}")
    das_openssl_compile("${OPENSSL_WORK}/openssl-3.5.1" "${jom}" "${workers}")
    file(REMOVE_RECURSE "${OPENSSL_WORK}")
endfunction()

if(CMAKE_SCRIPT_MODE_FILE STREQUAL CMAKE_CURRENT_LIST_FILE)
    das_openssl_build()
endif()
