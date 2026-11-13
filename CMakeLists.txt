cmake_minimum_required(VERSION 3.28)

if(NOT CMAKE_TOOLCHAIN_FILE)
  set(CMAKE_TOOLCHAIN_FILE "${CMAKE_CURRENT_SOURCE_DIR}/cmake/toolchains/cpkt-linux.cmake")
  set(PID0_TARGET_ID x86_64-linux-gnu CACHE STRING "Release target identifier")
endif()

foreach(pid0_output IN ITEMS build dist .cache)
  if(IS_SYMLINK "${CMAKE_CURRENT_SOURCE_DIR}/${pid0_output}")
    message(FATAL_ERROR "Generated ${pid0_output}/ must belong to this checkout, not a symlink")
  endif()
endforeach()

set(PID0_DEFAULT_VERSION "0.0.0")
set(PID0_PACKAGE_VERSION "${PID0_DEFAULT_VERSION}")
set(PID0_VERSION_OVERRIDE "" CACHE STRING "Explicit release-candidate version override")
if(PID0_VERSION_OVERRIDE STREQUAL "" AND DEFINED ENV{PID0_VERSION_OVERRIDE})
  set(PID0_VERSION_OVERRIDE "$ENV{PID0_VERSION_OVERRIDE}")
endif()

if(NOT PID0_VERSION_OVERRIDE STREQUAL "")
  if(NOT PID0_VERSION_OVERRIDE MATCHES "^[0-9]+\\.[0-9]+\\.[0-9]+$")
    message(FATAL_ERROR "PID0_VERSION_OVERRIDE must match X.Y.Z")
  endif()
  set(PID0_PACKAGE_VERSION "${PID0_VERSION_OVERRIDE}")
endif()

if(PID0_VERSION_OVERRIDE STREQUAL "")
  execute_process(
    COMMAND "${CMAKE_CURRENT_LIST_DIR}/scripts/release_version.sh"
    WORKING_DIRECTORY "${CMAKE_CURRENT_LIST_DIR}"
    RESULT_VARIABLE PID0_VERSION_RESULT
    OUTPUT_VARIABLE PID0_RESOLVED_VERSION
    ERROR_VARIABLE PID0_VERSION_ERROR
    OUTPUT_STRIP_TRAILING_WHITESPACE
  )
  if(NOT PID0_VERSION_RESULT EQUAL 0)
    message(FATAL_ERROR "Unable to resolve release version: ${PID0_VERSION_ERROR}")
  endif()
  if(NOT PID0_RESOLVED_VERSION MATCHES "^[0-9]+\\.[0-9]+\\.[0-9]+$")
    message(FATAL_ERROR "Resolved release version must match X.Y.Z: ${PID0_RESOLVED_VERSION}")
  endif()
  set(PID0_PACKAGE_VERSION "${PID0_RESOLVED_VERSION}")
endif()

project(
  libpid0
  VERSION ${PID0_PACKAGE_VERSION}
  DESCRIPTION "Tiny PID1 helper for Linux containers and VMs"
  LANGUAGES C
)

include(GNUInstallDirs)
include(CheckCSourceCompiles)
include(CMakePackageConfigHelpers)

option(PID0_BUILD_EXAMPLES "Build the example applications" ON)
option(PID0_BUILD_TESTS "Build the test suite" ON)
option(PID0_ENABLE_ASAN "Build with AddressSanitizer and UndefinedBehaviorSanitizer" OFF)
option(PID0_BUILD_FUZZERS "Build native AFL++ fuzzers" OFF)
set(PID0_DEPENDENCY_BUILD_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/.cache/deps/${PID0_TARGET_ID}"
  CACHE PATH "Disposable target-specific dependency build roots")

set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

set(PID0_SOURCES src/pid0.c)
set(PID0_SINGLE_HEADER_BUILD "${CMAKE_CURRENT_BINARY_DIR}/generated/include/libpid0_single_header.h")
set(PID0_SINGLE_HEADER_ALIAS_INCLUDE_DIR "${CMAKE_CURRENT_BINARY_DIR}/generated/single-header/include")
set(PID0_SINGLE_HEADER_BUILD_ALIAS "${PID0_SINGLE_HEADER_ALIAS_INCLUDE_DIR}/pid0/pid0.h")
set(PID0_DIST_DIR "${CMAKE_CURRENT_BINARY_DIR}/generated/dist")
set(PID0_SINGLE_HEADER_DIST_GZ "${PID0_DIST_DIR}/libpid0-${PROJECT_VERSION}.h.gz")
set(PID0_CONFIG_BUILD_DIR "${CMAKE_CURRENT_BINARY_DIR}/generated/cmake")
set(PID0_PKGCONFIG_BUILD_DIR "${CMAKE_CURRENT_BINARY_DIR}/generated/pkgconfig")
check_c_source_compiles(
  "
  #include <features.h>
  #ifdef __GLIBC__
  int main(void) { return 0; }
  #else
  #error not glibc
  #endif
  "
  PID0_USING_GLIBC
)

set(PID0_TARGET_ID "" CACHE STRING "Release target identifier")

set(PID0_SINGLE_HEADER_SOURCE_PATHS "")
foreach(pid0_source IN LISTS PID0_SOURCES)
  list(APPEND PID0_SINGLE_HEADER_SOURCE_PATHS "${CMAKE_CURRENT_SOURCE_DIR}/${pid0_source}")
endforeach()
list(JOIN PID0_SINGLE_HEADER_SOURCE_PATHS "|" PID0_SINGLE_HEADER_SOURCE_PATHS_ARG)

function(pid0_configure_library target_name)
  target_include_directories(
    ${target_name}
    PUBLIC
      $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
      $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>
    PRIVATE
      ${CMAKE_CURRENT_SOURCE_DIR}/src
  )
  if(CMAKE_C_COMPILER_ID MATCHES "Clang|GNU")
    target_compile_options(
      ${target_name}
      PRIVATE
        -std=c89
        -Wall
        -Wextra
        -Wpedantic
        -pedantic-errors
        -Werror
        -Wvla
        -Wframe-larger-than=4096
    )
    target_link_options(${target_name} PRIVATE -Wl,--fatal-warnings)
  endif()
  target_compile_definitions(${target_name} PUBLIC _POSIX_C_SOURCE=200809L)
  if(PID0_ENABLE_ASAN AND CMAKE_C_COMPILER_ID MATCHES "Clang|GNU")
    target_compile_options(${target_name} PRIVATE -fsanitize=address,undefined -fno-sanitize-recover=undefined -fno-omit-frame-pointer)
    target_link_options(${target_name} PRIVATE -fsanitize=address,undefined)
  endif()
endfunction()

function(pid0_configure_bootlin_runtime target_name)
  if(NOT PID0_TARGET_ID MATCHES "^(x86_64|aarch64|armhf)-linux-(gnu|musl)$")
    return()
  endif()
  if(CMAKE_EXE_LINKER_FLAGS MATCHES "(^|[ \t])-static([ \t]|$)")
    return()
  endif()
  if(NOT EXISTS "${PID0_BOOTLIN_ELF_INTERPRETER}")
    message(FATAL_ERROR
      "Pinned Bootlin ELF interpreter is unavailable: ${PID0_BOOTLIN_ELF_INTERPRETER}")
  endif()
  if(PID0_BOOTLIN_RUNTIME_RPATH STREQUAL "")
    message(FATAL_ERROR "Pinned Bootlin runtime search path is unavailable")
  endif()

  target_link_options(
    ${target_name}
    PRIVATE
      "-Wl,--dynamic-linker,${PID0_BOOTLIN_ELF_INTERPRETER}"
      "-Wl,--disable-new-dtags"
      "-Wl,-rpath,${PID0_BOOTLIN_RUNTIME_RPATH}"
  )
  if(PID0_ENABLE_ASAN AND PID0_TARGET_ID MATCHES "-linux-gnu$")
    # Bootlin's libasan has its own $ORIGIN RUNPATH, which prevents inheriting
    # our RPATH for its libm dependency. Resolve libm directly in this executable.
    target_link_libraries(${target_name} PRIVATE "-Wl,--push-state,--no-as-needed" m "-Wl,--pop-state")
  endif()
endfunction()

function(pid0_configure_c_executable target_name)
  if(PID0_USING_GLIBC AND CMAKE_BUILD_TYPE STREQUAL "Debug" AND PID0_BUILD_TESTS)
    target_sources(${target_name} PRIVATE "${CMAKE_SOURCE_DIR}/tests/pid0_test_stack.c")
    target_link_libraries(${target_name} PRIVATE pthread)
  endif()
  if(CMAKE_C_COMPILER_ID MATCHES "Clang|GNU")
    target_compile_options(
      ${target_name}
      PRIVATE
        -std=c89
        -Wall
        -Wextra
        -Wpedantic
        -pedantic-errors
        -Werror
        -Wvla
        -Wframe-larger-than=4096
    )
    target_link_options(${target_name} PRIVATE -Wl,--fatal-warnings)
  endif()
  target_compile_definitions(${target_name} PRIVATE _POSIX_C_SOURCE=200809L)
  if(PID0_ENABLE_ASAN AND CMAKE_C_COMPILER_ID MATCHES "Clang|GNU")
    target_compile_options(${target_name} PRIVATE -fsanitize=address,undefined -fno-sanitize-recover=undefined -fno-omit-frame-pointer)
    target_link_options(${target_name} PRIVATE -fsanitize=address,undefined)
  endif()
  pid0_configure_bootlin_runtime(${target_name})
endfunction()

add_library(pid0_static STATIC ${PID0_SOURCES})
add_library(pid0_shared SHARED ${PID0_SOURCES})
add_library(pid0 INTERFACE)

add_library(pid0::pid0 ALIAS pid0)
add_library(pid0::pid0_static ALIAS pid0_static)
add_library(pid0::pid0_shared ALIAS pid0_shared)

pid0_configure_library(pid0_static)
pid0_configure_library(pid0_shared)
target_link_options(pid0_shared PRIVATE "LINKER:--version-script=${CMAKE_CURRENT_SOURCE_DIR}/cmake/pid0.exports")
set_property(TARGET pid0_shared APPEND PROPERTY LINK_DEPENDS "${CMAKE_CURRENT_SOURCE_DIR}/cmake/pid0.exports")

target_include_directories(
  pid0
  INTERFACE
    $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>
    $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>
)
target_link_libraries(pid0 INTERFACE pid0_static)

set_target_properties(
  pid0_static
  PROPERTIES
    OUTPUT_NAME pid0
    POSITION_INDEPENDENT_CODE ON
)
set_target_properties(
  pid0_shared
  PROPERTIES
    OUTPUT_NAME pid0
    VERSION ${PROJECT_VERSION}
    SOVERSION 0
)

install(
  TARGETS pid0_static
  EXPORT pid0Targets
  ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR}
)
install(
  TARGETS pid0_shared
  EXPORT pid0Targets
  LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
)
install(
  TARGETS pid0
  EXPORT pid0Targets
  ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR}
  LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
  RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR}
)
install(
  DIRECTORY ${CMAKE_CURRENT_SOURCE_DIR}/include/
  DESTINATION ${CMAKE_INSTALL_INCLUDEDIR}
)
install(
  EXPORT pid0Targets
  FILE pid0Targets.cmake
  NAMESPACE pid0::
  DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/pid0
)
configure_package_config_file(
  "${CMAKE_CURRENT_SOURCE_DIR}/cmake/pid0Config.cmake.in"
  "${PID0_CONFIG_BUILD_DIR}/pid0Config.cmake"
  INSTALL_DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/pid0
  NO_CHECK_REQUIRED_COMPONENTS_MACRO
)
write_basic_package_version_file(
  "${PID0_CONFIG_BUILD_DIR}/pid0ConfigVersion.cmake"
  VERSION ${PROJECT_VERSION}
  COMPATIBILITY SameMajorVersion
)
install(
  FILES
    "${PID0_CONFIG_BUILD_DIR}/pid0Config.cmake"
    "${PID0_CONFIG_BUILD_DIR}/pid0ConfigVersion.cmake"
  DESTINATION ${CMAKE_INSTALL_LIBDIR}/cmake/pid0
)
configure_file(
  "${CMAKE_CURRENT_SOURCE_DIR}/cmake/pid0.pc.in"
  "${PID0_PKGCONFIG_BUILD_DIR}/pid0.pc"
  @ONLY
)
install(
  FILES "${PID0_PKGCONFIG_BUILD_DIR}/pid0.pc"
  DESTINATION ${CMAKE_INSTALL_LIBDIR}/pkgconfig
)
install(
  FILES
    ${CMAKE_CURRENT_SOURCE_DIR}/LICENSE
    ${CMAKE_CURRENT_SOURCE_DIR}/README.md
  DESTINATION ${CMAKE_INSTALL_DATADIR}/doc/libpid0
)

if(PID0_BUILD_EXAMPLES)
  add_subdirectory(example)
endif()

if(PID0_BUILD_TESTS)
  include("${CMAKE_CURRENT_SOURCE_DIR}/cmake/CPKTDependencies.cmake")
  enable_testing()
  add_subdirectory(tests)
endif()

if(PID0_BUILD_FUZZERS)
  enable_testing()
  add_executable(pid0-stop-timeout-fuzz fuzz/pid0_stop_timeout_fuzz.c src/pid0.c)
  target_include_directories(pid0-stop-timeout-fuzz PRIVATE
    ${CMAKE_CURRENT_SOURCE_DIR}/include
    ${CMAKE_CURRENT_SOURCE_DIR}/src
  )
  pid0_configure_c_executable(pid0-stop-timeout-fuzz)
  set_target_properties(pid0-stop-timeout-fuzz PROPERTIES RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/fuzz)
  add_executable(pid0-afl-crash-probe fuzz/pid0_afl_crash_probe.c)
  pid0_configure_c_executable(pid0-afl-crash-probe)
  set_target_properties(pid0-afl-crash-probe PROPERTIES RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/fuzz)
  add_test(NAME pid0-afl-crash-detection COMMAND "${CMAKE_SOURCE_DIR}/scripts/fuzz-smoke.sh" crash-check)
  set_tests_properties(pid0-afl-crash-detection PROPERTIES LABELS fuzz TIMEOUT 20
    FIXTURES_SETUP afl-crash-detection)
  add_test(NAME pid0-fuzz-smoke COMMAND "${CMAKE_SOURCE_DIR}/scripts/fuzz-smoke.sh")
  set_tests_properties(pid0-fuzz-smoke PROPERTIES LABELS fuzz TIMEOUT 30
    FIXTURES_REQUIRED afl-crash-detection)
endif()

find_program(CLANG_FORMAT_BIN NAMES clang-format)

add_custom_command(
  OUTPUT "${PID0_SINGLE_HEADER_BUILD}" "${PID0_SINGLE_HEADER_BUILD_ALIAS}" "${PID0_SINGLE_HEADER_DIST_GZ}"
  COMMAND
    ${CMAKE_COMMAND}
      -DPID0_ROOT=${CMAKE_CURRENT_SOURCE_DIR}
      -DPID0_VERSION=${PROJECT_VERSION}
      -DPID0_PUBLIC_HEADER=${CMAKE_CURRENT_SOURCE_DIR}/include/pid0/pid0.h
      -DPID0_INTERNAL_HEADER=${CMAKE_CURRENT_SOURCE_DIR}/src/pid0_internal.h
      -DPID0_SINGLE_HEADER_BUILD=${PID0_SINGLE_HEADER_BUILD}
      -DPID0_SINGLE_HEADER_BUILD_ALIAS=${PID0_SINGLE_HEADER_BUILD_ALIAS}
      -DPID0_SINGLE_HEADER_DIST_GZ=${PID0_SINGLE_HEADER_DIST_GZ}
      -DPID0_SINGLE_HEADER_SOURCES=${PID0_SINGLE_HEADER_SOURCE_PATHS_ARG}
      -DPID0_CLANG_FORMAT_BIN=${CLANG_FORMAT_BIN}
      -P ${CMAKE_CURRENT_SOURCE_DIR}/cmake/package_single_header.cmake
  DEPENDS ${PID0_SOURCES} include/pid0/pid0.h src/pid0_internal.h LICENSE
    cmake/pid0_single_header_preamble.in cmake/package_single_header.cmake .clang-format
  VERBATIM
)
add_custom_target(package-single-header
  DEPENDS "${PID0_SINGLE_HEADER_BUILD}" "${PID0_SINGLE_HEADER_BUILD_ALIAS}" "${PID0_SINGLE_HEADER_DIST_GZ}")

add_custom_target(
  package-checksums
  COMMAND
    ${CMAKE_COMMAND}
      -DPID0_ROOT=${CMAKE_CURRENT_SOURCE_DIR}
      -DPID0_VERSION=${PROJECT_VERSION}
      -P ${CMAKE_CURRENT_SOURCE_DIR}/cmake/package_checksums.cmake
  VERBATIM
)
