# Select one complete, pinned Bootlin compiler collection before project().
# Linux builds deliberately have no host-compiler fallback.

if(NOT DEFINED PID0_TARGET_ID OR PID0_TARGET_ID STREQUAL "")
  message(FATAL_ERROR "PID0_TARGET_ID is required for the lifecycle Linux toolchain")
endif()
# Use the same vendored helper set as configure.sh and fuzz-smoke.sh.
cmake_path(SET CPKT_LIFECYCLE_SCRIPTS_DIR NORMALIZE "${CMAKE_CURRENT_LIST_DIR}/../../scripts")
list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES PID0_TARGET_ID CPKT_LIFECYCLE_SCRIPTS_DIR)

set(PID0_TOOLCHAIN_RESOLVER "${CPKT_LIFECYCLE_SCRIPTS_DIR}/cpkt-toolchains.sh")
if(NOT EXISTS "${PID0_TOOLCHAIN_RESOLVER}")
  message(FATAL_ERROR "missing lifecycle toolchain resolver: ${PID0_TOOLCHAIN_RESOLVER}")
endif()

execute_process(
  COMMAND bash "${PID0_TOOLCHAIN_RESOLVER}" discover "${PID0_TARGET_ID}"
  RESULT_VARIABLE pid0_discover_result
  OUTPUT_VARIABLE pid0_description
  ERROR_VARIABLE pid0_discover_error
)
if(NOT pid0_discover_result EQUAL 0)
  message(FATAL_ERROR
    "Unable to inspect the pinned Bootlin toolchain for ${PID0_TARGET_ID}:\n${pid0_discover_error}"
  )
endif()

if(NOT pid0_description MATCHES "(^|[\r\n])status=ready([\r\n]|$)")
  message(FATAL_ERROR "Missing pinned Bootlin collection; prepare with: ${PID0_TOOLCHAIN_RESOLVER} ensure ${PID0_TARGET_ID}")
endif()
foreach(pid0_key IN ITEMS root cc cxx ld ar ranlib strip nm objcopy objdump addr2line readelf sysroot)
  string(REGEX MATCH "(^|[\r\n])${pid0_key}=([^\r\n]+)" pid0_match "${pid0_description}")
  if(NOT pid0_match)
    message(FATAL_ERROR
      "Bootlin resolver did not report ${pid0_key} for ${PID0_TARGET_ID}:\n${pid0_description}"
    )
  endif()
  set(pid0_${pid0_key} "${CMAKE_MATCH_2}")
endforeach()

file(GLOB pid0_loaders "${pid0_sysroot}/lib/ld-*.so*")
list(LENGTH pid0_loaders pid0_loader_count)
if(NOT pid0_loader_count EQUAL 1)
  message(FATAL_ERROR "Expected one ELF interpreter in ${pid0_sysroot}/lib: ${pid0_loaders}")
endif()
list(GET pid0_loaders 0 pid0_interpreter)
file(REAL_PATH "${pid0_root}" pid0_root_real)
set(pid0_runtime_dirs "${pid0_sysroot}/lib" "${pid0_sysroot}/usr/lib")
foreach(pid0_runtime IN ITEMS libgcc_s.so.1 libstdc++.so.6 libasan.so libubsan.so)
  execute_process(COMMAND "${pid0_cc}" "-print-file-name=${pid0_runtime}"
    RESULT_VARIABLE pid0_runtime_result OUTPUT_VARIABLE pid0_runtime_file
    OUTPUT_STRIP_TRAILING_WHITESPACE)
  if(pid0_runtime_result EQUAL 0 AND EXISTS "${pid0_runtime_file}")
    file(REAL_PATH "${pid0_runtime_file}" pid0_runtime_real)
    cmake_path(IS_PREFIX pid0_root_real "${pid0_runtime_real}" NORMALIZE pid0_runtime_owned)
    if(NOT pid0_runtime_owned)
      message(FATAL_ERROR "Compiler runtime is outside the pinned collection: ${pid0_runtime_real}")
    endif()
    get_filename_component(pid0_runtime_dir "${pid0_runtime_real}" DIRECTORY)
    list(APPEND pid0_runtime_dirs "${pid0_runtime_dir}")
  endif()
endforeach()
list(REMOVE_DUPLICATES pid0_runtime_dirs)
list(JOIN pid0_runtime_dirs ":" pid0_runtime_rpath)

set(CMAKE_C_COMPILER "${pid0_cc}" CACHE FILEPATH "Pinned Bootlin C compiler" FORCE)
set(CMAKE_CXX_COMPILER "${pid0_cxx}" CACHE FILEPATH "Pinned Bootlin C++ compiler" FORCE)
set(CMAKE_LINKER "${pid0_ld}" CACHE FILEPATH "Pinned Bootlin linker" FORCE)
set(CMAKE_AR "${pid0_ar}" CACHE FILEPATH "Pinned Bootlin archiver" FORCE)
set(CMAKE_RANLIB "${pid0_ranlib}" CACHE FILEPATH "Pinned Bootlin ranlib" FORCE)
set(CMAKE_STRIP "${pid0_strip}" CACHE FILEPATH "Pinned Bootlin strip" FORCE)
set(CMAKE_NM "${pid0_nm}" CACHE FILEPATH "Pinned Bootlin nm" FORCE)
set(CMAKE_OBJCOPY "${pid0_objcopy}" CACHE FILEPATH "Pinned Bootlin objcopy" FORCE)
set(CMAKE_OBJDUMP "${pid0_objdump}" CACHE FILEPATH "Pinned Bootlin objdump" FORCE)
set(CMAKE_ADDR2LINE "${pid0_addr2line}" CACHE FILEPATH "Pinned Bootlin addr2line" FORCE)
set(CMAKE_READELF "${pid0_readelf}" CACHE FILEPATH "Pinned Bootlin readelf" FORCE)
set(CMAKE_SYSROOT "${pid0_sysroot}" CACHE PATH "Pinned Bootlin sysroot" FORCE)
set(PID0_BOOTLIN_ROOT "${pid0_root}" CACHE PATH
  "Pinned Bootlin collection root for local development executable checks" FORCE)
set(PID0_BOOTLIN_ELF_INTERPRETER "${pid0_interpreter}" CACHE FILEPATH
  "Pinned Bootlin ELF interpreter for local development executables" FORCE)
set(PID0_BOOTLIN_RUNTIME_RPATH "${pid0_runtime_rpath}" CACHE STRING
  "Pinned Bootlin runtime search path for local development executables" FORCE)
set(CMAKE_FIND_ROOT_PATH "${pid0_sysroot}" "${pid0_root}" CACHE STRING "Pinned Bootlin roots" FORCE)
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER CACHE STRING "" FORCE)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY CACHE STRING "" FORCE)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY CACHE STRING "" FORCE)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY CACHE STRING "" FORCE)

if(NOT DEFINED CMAKE_SYSTEM_NAME)
  set(CMAKE_SYSTEM_NAME Linux)
endif()
if(NOT DEFINED CMAKE_SYSTEM_PROCESSOR)
  if(PID0_TARGET_ID MATCHES "^x86_64-")
    set(CMAKE_SYSTEM_PROCESSOR x86_64)
  elseif(PID0_TARGET_ID MATCHES "^aarch64-")
    set(CMAKE_SYSTEM_PROCESSOR aarch64)
  elseif(PID0_TARGET_ID MATCHES "^armhf-")
    set(CMAKE_SYSTEM_PROCESSOR armhf)
  endif()
endif()
if(NOT PID0_TARGET_ID MATCHES "^x86_64-")
  set(CMAKE_TRY_COMPILE_TARGET_TYPE STATIC_LIBRARY)
endif()

execute_process(
  COMMAND "${pid0_cc}" -print-prog-name=ld
  OUTPUT_VARIABLE pid0_reported_ld
  OUTPUT_STRIP_TRAILING_WHITESPACE
)
string(FIND "${pid0_reported_ld}" "${pid0_root}/" pid0_ld_inside_root)
if(pid0_ld_inside_root EQUAL -1)
  message(FATAL_ERROR
    "Pinned compiler selected a linker outside its collection: ${pid0_reported_ld}"
  )
endif()

execute_process(
  COMMAND "${pid0_cc}" "--sysroot=${pid0_sysroot}" -print-file-name=libc.so
  OUTPUT_VARIABLE pid0_reported_libc
  OUTPUT_STRIP_TRAILING_WHITESPACE
)
if(NOT EXISTS "${pid0_reported_libc}")
  message(FATAL_ERROR
    "Pinned compiler did not report a usable libc inside its sysroot: ${pid0_reported_libc}"
  )
endif()
file(REAL_PATH "${pid0_sysroot}" pid0_sysroot_real)
file(REAL_PATH "${pid0_reported_libc}" pid0_reported_libc_real)
string(FIND "${pid0_reported_libc_real}" "${pid0_sysroot_real}/" pid0_libc_inside_sysroot)
if(pid0_libc_inside_sysroot EQUAL -1)
  message(FATAL_ERROR
    "Pinned compiler selected a libc outside its sysroot: ${pid0_reported_libc_real}"
  )
endif()
