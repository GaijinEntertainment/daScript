include_guard(GLOBAL)

	IF(WIN32 AND MSVC)
		set(_OSSL_CACHE "${OPENSSL_ROOT_DIR}")
		find_package(OpenSSL QUIET)
		IF(NOT OpenSSL_FOUND)
			include("${CMAKE_CURRENT_LIST_DIR}/openssl_build.cmake")
			if(NOT _OSSL_CACHE)
				set(_OSSL_CACHE "$ENV{DASLANG_OPENSSL_DIR}")
			endif()
			if(NOT _OSSL_CACHE)
				set(_OSSL_CACHE "${CMAKE_BINARY_DIR}/openssl")
			endif()
			if(${CMAKE_SIZEOF_VOID_P} EQUAL 8)
				set(OPENSSL_ARCH "VC-WIN64A")
			else()
				set(OPENSSL_ARCH "VC-WIN32")
			endif()
			set(_OSSL_COMPILER "${CMAKE_C_COMPILER}")
			if(CMAKE_CXX_COMPILER_ID STREQUAL "Clang")
				unset(_OSSL_COMPILER)
				find_program(_OSSL_COMPILER NAMES cl REQUIRED
					NO_CACHE)
			endif()
			file(SHA256 "${_OSSL_COMPILER}" _OSSL_COMPILER_HASH)
			file(SHA256 "${CMAKE_CURRENT_LIST_DIR}/openssl_build.cmake"
				_OSSL_RECIPE_HASH)
			set(_OSSL_IDENTITY "${_OSSL_RECIPE_HASH}|${OPENSSL_ARCH}|")
			string(APPEND _OSSL_IDENTITY
				"${_OSSL_COMPILER}|${_OSSL_COMPILER_HASH}|")
			foreach(_tool IN ITEMS lib.exe link.exe nasm.exe perl.exe)
				unset(_OSSL_TOOL)
				find_program(_OSSL_TOOL NAMES "${_tool}" NO_CACHE)
				if(_OSSL_TOOL)
					file(SHA256 "${_OSSL_TOOL}" _OSSL_TOOL_HASH)
					string(APPEND _OSSL_IDENTITY
						"${_OSSL_TOOL}|${_OSSL_TOOL_HASH}|")
				endif()
			endforeach()
			foreach(_name IN ITEMS INCLUDE LIB CL _CL_ LINK _LINK_
				CFLAGS CPPFLAGS LDFLAGS ASFLAGS ARFLAGS
				VCToolsVersion WindowsSDKVersion UCRTVersion
				WindowsSdkDir UniversalCRTSdkDir)
				string(APPEND _OSSL_IDENTITY "${_name}=$ENV{${_name}}|")
			endforeach()
			string(SHA256 _OSSL_KEY "${_OSSL_IDENTITY}")
			set(OPENSSL_ROOT_DIR "${_OSSL_CACHE}/${_OSSL_KEY}")
			set(OPENSSL_INCLUDE_DIR ${OPENSSL_ROOT_DIR}/include)
			set(OPENSSL_LIBRARIES ${OPENSSL_ROOT_DIR}/lib)
			set(OPENSSL_LIBRARIES_FILES ${OPENSSL_ROOT_DIR}/lib/libcrypto.lib ${OPENSSL_ROOT_DIR}/lib/libssl.lib)
			message(STATUS "OpenSSL: source cache ${OPENSSL_ROOT_DIR}")
			add_custom_target(openssl_build
				COMMAND "${CMAKE_COMMAND}"
					"-DOPENSSL_ROOT_DIR=${OPENSSL_ROOT_DIR}"
					"-DOPENSSL_ARCH=${OPENSSL_ARCH}"
					"-DOPENSSL_COMPILER=${_OSSL_COMPILER}"
					"-DOPENSSL_WORK=${CMAKE_BINARY_DIR}/openssl-work"
					-P "${CMAKE_CURRENT_LIST_DIR}/openssl_build.cmake"
				BYPRODUCTS ${OPENSSL_LIBRARIES_FILES}
				VERBATIM
			)
			list(APPEND OPENSSL_LIBRARIES_FILES Crypt32.lib)
			SET(OPENSSL_FROM_SOURCES TRUE)
		ELSE()
			MESSAGE(STATUS "OpenSSL: using prebuilt OpenSSL ${OPENSSL_VERSION} (include: ${OPENSSL_INCLUDE_DIR}) - skipping source build")
			SET(OPENSSL_LIBRARIES_FILES OpenSSL::Crypto OpenSSL::SSL)
		ENDIF()

	ELSE()
		# POSIX + mingw (clang-mingw / gcc-mingw): use system OpenSSL.
		IF(WIN32 AND NOT DEFINED OPENSSL_ROOT_DIR)
			# FindOpenSSL.cmake on Windows is MSVC-centric and doesn't look in
			# the mingw sysroot by default. Derive the sysroot from the C
			# compiler path: <SYSROOT>/bin/clang.exe -> <SYSROOT>. clang64
			# ships <SYSROOT>/lib/libcrypto.dll.a + libssl.dll.a, which
			# find_package then locates correctly with this hint.
			get_filename_component(_MINGW_BIN ${CMAKE_C_COMPILER} DIRECTORY)
			get_filename_component(OPENSSL_ROOT_DIR ${_MINGW_BIN} DIRECTORY)
		ENDIF()
		IF(APPLE)
			# Homebrew's OpenSSL dylibs carry absolute install names under /opt/homebrew, so a
			# module that links them loads only on a box with that Homebrew tree. The static
			# archives beside them fold OpenSSL into the linked shared module, and a daspkg
			# bundle or an SDK install runs on a Mac with no Homebrew at all.
			SET(OPENSSL_USE_STATIC_LIBS TRUE)
		ENDIF()
		find_package(OpenSSL QUIET)
		SET(OPENSSL_LIBRARIES_FILES OpenSSL::Crypto OpenSSL::SSL)
	ENDIF()

# DAS_OPENSSL_FOUND gates every includer; DAS_OPENSSL_MISSING says why it is off.
SET(DAS_OPENSSL_FOUND TRUE)
SET(DAS_OPENSSL_MISSING "")
IF(NOT OPENSSL_FROM_SOURCES)
	IF(NOT OpenSSL_FOUND)
		SET(DAS_OPENSSL_FOUND FALSE)
		SET(DAS_OPENSSL_MISSING "OpenSSL not found (install the OpenSSL development package or set OPENSSL_ROOT_DIR)")
	ELSEIF(OPENSSL_VERSION VERSION_LESS "1.1.1")
		SET(DAS_OPENSSL_FOUND FALSE)
		SET(DAS_OPENSSL_MISSING "OpenSSL ${OPENSSL_VERSION} is older than 1.1.1")
	ENDIF()
ENDIF()


function(das_link_openssl target)
    target_include_directories(${target} SYSTEM PRIVATE ${OPENSSL_INCLUDE_DIR})
    target_link_libraries(${target} PRIVATE ${OPENSSL_LIBRARIES_FILES})
    if(WIN32)
        target_link_libraries(${target} PRIVATE ws2_32 crypt32)
    endif()
    if(TARGET openssl_build)
        add_dependencies(${target} openssl_build)
    endif()
endfunction()

function(das_copy_openssl_runtime target module_folder)
	IF(WIN32)
		# Shared OpenSSL DLLs must be beside the executable during builds and
		# beside the module in installs for Windows to load ${target}.shared_module.
		# The MSVC source build is static, so its DLL globs remain empty.
		FILE(GLOB _DAS_HV_OPENSSL_DLLS
			"${OPENSSL_ROOT_DIR}/bin/libssl-*.dll"
			"${OPENSSL_ROOT_DIR}/bin/libcrypto-*.dll")
		IF(NOT _DAS_HV_OPENSSL_DLLS AND OPENSSL_INCLUDE_DIR)
			# vcpkg layout: <triplet-root>/include + <triplet-root>/bin DLLs.
			FILE(GLOB _DAS_HV_OPENSSL_DLLS
				"${OPENSSL_INCLUDE_DIR}/../bin/libssl-*.dll"
				"${OPENSSL_INCLUDE_DIR}/../bin/libcrypto-*.dll")
		ENDIF()
		IF(_DAS_HV_OPENSSL_DLLS)
			IF(CMAKE_CONFIGURATION_TYPES)
				SET(_DAS_HV_COPY_DIR "${EXECUTABLE_OUTPUT_PATH}/$<CONFIG>")
			ELSE()
				SET(_DAS_HV_COPY_DIR "${EXECUTABLE_OUTPUT_PATH}")
			ENDIF()
			ADD_CUSTOM_COMMAND(TARGET ${target} POST_BUILD
				COMMAND ${CMAKE_COMMAND} -E copy_if_different
					${_DAS_HV_OPENSSL_DLLS}
					"${_DAS_HV_COPY_DIR}/"
			)
			install(FILES ${_DAS_HV_OPENSSL_DLLS}
				DESTINATION ${DAS_INSTALL_MODULESDIR}/${module_folder}
			)
		ELSEIF(NOT MSVC)
			MESSAGE(WARNING "${module_folder}: no libssl/libcrypto DLLs found under ${OPENSSL_ROOT_DIR}/bin — ${target}.shared_module may fail to load at runtime")
		ENDIF()
	ENDIF()

endfunction()
