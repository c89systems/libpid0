include(FetchContent)

check_c_source_compiles(
  "
  #include <stdint.h>
  int main(void) {
    uintptr_t value = 0;
    return (int)value;
  }
  "
  PID0_HAS_UINTPTR_T
)
if(NOT PID0_HAS_UINTPTR_T)
  message(FATAL_ERROR "The selected C toolchain must provide uintptr_t for cmocka")
endif()

pid0_acquire_verified_archive(
  cmocka
  "https://cmocka.org/files/2.0/cmocka-2.0.2.tar.xz"
  "39f92f366bdf3f1a02af4da75b4a5c52df6c9f7e736c7d65de13283f9f0ef416"
  PID0_CMOCKA_ARCHIVE
)
pid0_stage_verified_archive(
  cmocka
  "2.0.2"
  "39f92f366bdf3f1a02af4da75b4a5c52df6c9f7e736c7d65de13283f9f0ef416"
  "${PID0_CMOCKA_ARCHIVE}"
  PID0_CMOCKA_SOURCE
)
set(WITH_CMOCKERY_SUPPORT OFF CACHE BOOL "" FORCE)
set(WITH_EXAMPLES OFF CACHE BOOL "" FORCE)
set(WITH_MALLOC_OVERRIDE OFF CACHE BOOL "" FORCE)
set(WITH_STATIC_LIB ON CACHE BOOL "" FORCE)
set(WITH_TESTS OFF CACHE BOOL "" FORCE)
# Cmocka 2.0.2 probes this with CheckTypeSize.  Supply the result from the
# project-owned capability check so a clean configure does not depend on that
# upstream generated-source probe.
set(HAVE_UINTPTR_T TRUE)
set(UINTPTR_T "${CMAKE_SIZEOF_VOID_P}")
FetchContent_Declare(cmocka SOURCE_DIR "${PID0_CMOCKA_SOURCE}")
FetchContent_MakeAvailable(cmocka)
unset(UINTPTR_T)
unset(HAVE_UINTPTR_T)

if(TARGET cmocka::cmocka)
  set(PID0_CMOCKA_TARGET cmocka::cmocka)
elseif(TARGET cmocka)
  set(PID0_CMOCKA_TARGET cmocka)
elseif(TARGET cmocka-static)
  add_library(pid0_cmocka ALIAS cmocka-static)
  set(PID0_CMOCKA_TARGET pid0_cmocka)
else()
  message(FATAL_ERROR "Unable to determine the cmocka target name")
endif()
set(PID0_CMOCKA_SYSTEM_INCLUDE_DIR "${PID0_CMOCKA_SOURCE}/include")

add_executable(pid0-test-helper pid0_test_helper.c)
target_link_libraries(pid0-test-helper PRIVATE pid0::pid0)
target_include_directories(pid0-test-helper PRIVATE ${CMAKE_SOURCE_DIR}/src)
pid0_configure_c_executable(pid0-test-helper)
target_link_libraries(pid0-test-helper PRIVATE util)
set_target_properties(
  pid0-test-helper
  PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/tests
)

add_executable(pid0-unit-tests pid0_unit_test.c)
target_link_libraries(pid0-unit-tests PRIVATE pid0::pid0 ${PID0_CMOCKA_TARGET})
target_include_directories(pid0-unit-tests PRIVATE ${CMAKE_SOURCE_DIR}/src)
if(PID0_CMOCKA_SYSTEM_INCLUDE_DIR)
  target_include_directories(pid0-unit-tests SYSTEM PRIVATE ${PID0_CMOCKA_SYSTEM_INCLUDE_DIR})
endif()
target_compile_definitions(pid0-unit-tests PRIVATE inline=)
pid0_configure_c_executable(pid0-unit-tests)
set_target_properties(
  pid0-unit-tests
  PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/tests
)
add_test(NAME pid0-unit-tests COMMAND $<TARGET_FILE:pid0-unit-tests>)
set_tests_properties(pid0-unit-tests PROPERTIES LABELS "unit;local" TIMEOUT 10)

add_executable(pid0-single-header-unit-tests pid0_single_header_unit_test.c)
target_link_libraries(pid0-single-header-unit-tests PRIVATE ${PID0_CMOCKA_TARGET})
target_include_directories(
  pid0-single-header-unit-tests
  PRIVATE
    ${CMAKE_BINARY_DIR}/generated/include
)
if(PID0_CMOCKA_SYSTEM_INCLUDE_DIR)
  target_include_directories(pid0-single-header-unit-tests SYSTEM PRIVATE ${PID0_CMOCKA_SYSTEM_INCLUDE_DIR})
endif()
target_compile_definitions(pid0-single-header-unit-tests PRIVATE inline=)
pid0_configure_c_executable(pid0-single-header-unit-tests)
add_dependencies(pid0-single-header-unit-tests package-single-header)
set_target_properties(
  pid0-single-header-unit-tests
  PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/tests
)
add_test(
  NAME pid0-single-header-unit-tests
  COMMAND $<TARGET_FILE:pid0-single-header-unit-tests>
)
set_tests_properties(pid0-single-header-unit-tests PROPERTIES LABELS "unit;local" TIMEOUT 10)

add_test(
  NAME pid0-single-header-artifact-test
  COMMAND
    ${CMAKE_COMMAND}
      -DPID0_SINGLE_HEADER_BUILD=${PID0_SINGLE_HEADER_BUILD}
      -DPID0_SINGLE_HEADER_BUILD_ALIAS=${PID0_SINGLE_HEADER_BUILD_ALIAS}
      -DPID0_SINGLE_HEADER_DIST_GZ=${PID0_SINGLE_HEADER_DIST_GZ}
      -DPID0_VERSION=${PROJECT_VERSION}
      -P ${CMAKE_SOURCE_DIR}/tests/pid0_single_header_artifact_test.cmake
)
set_tests_properties(pid0-single-header-artifact-test PROPERTIES LABELS "packaging;local" TIMEOUT 10)

add_executable(pid0-integration-tests pid0_integration_test.c)
target_link_libraries(pid0-integration-tests PRIVATE ${PID0_CMOCKA_TARGET})
if(PID0_CMOCKA_SYSTEM_INCLUDE_DIR)
  target_include_directories(pid0-integration-tests SYSTEM PRIVATE ${PID0_CMOCKA_SYSTEM_INCLUDE_DIR})
endif()
target_compile_definitions(pid0-integration-tests PRIVATE inline=)
pid0_configure_c_executable(pid0-integration-tests)
target_compile_definitions(
  pid0-integration-tests
  PRIVATE
    PID0_TEST_HELPER_PATH="$<TARGET_FILE:pid0-test-helper>"
)
set_target_properties(
  pid0-integration-tests
  PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/tests
)
add_test(NAME pid0-integration-tests COMMAND $<TARGET_FILE:pid0-integration-tests>)
set_tests_properties(pid0-integration-tests PROPERTIES LABELS "integration;offline;local" TIMEOUT 20)
add_test(NAME pid0-pid1-tests COMMAND "${CMAKE_SOURCE_DIR}/scripts/test-pid1-podman.sh"
  $<TARGET_FILE:pid0-test-helper> "${PID0_BOOTLIN_ROOT}")
set_tests_properties(pid0-pid1-tests PROPERTIES LABELS "integration;pid1;local" TIMEOUT 180 RUN_SERIAL TRUE)

find_program(PID0_VALGRIND valgrind)
if(PID0_VALGRIND AND PID0_TARGET_ID STREQUAL "x86_64-linux-gnu" AND NOT PID0_ENABLE_ASAN)
  foreach(test_target IN ITEMS pid0-unit-tests pid0-single-header-unit-tests pid0-integration-tests)
    add_test(NAME ${test_target}-valgrind COMMAND "${PID0_VALGRIND}"
      --leak-check=full --show-leak-kinds=all --track-origins=yes --trace-children=yes
      --errors-for-leak-kinds=definite,indirect,possible --error-exitcode=1
      $<TARGET_FILE:${test_target}>)
    set_tests_properties(${test_target}-valgrind PROPERTIES LABELS memory TIMEOUT 60)
  endforeach()
  add_test(NAME pid0-pid1-tests-valgrind COMMAND "${CMAKE_SOURCE_DIR}/scripts/test-pid1-podman.sh"
    $<TARGET_FILE:pid0-test-helper> "${PID0_BOOTLIN_ROOT}" valgrind)
  set_tests_properties(pid0-pid1-tests-valgrind PROPERTIES LABELS "memory;pid1" TIMEOUT 240 RUN_SERIAL TRUE)
endif()

if(TARGET pid0-single-header-example)
  add_test(
    NAME pid0-single-header-example
    COMMAND $<TARGET_FILE:pid0-single-header-example> Example
  )
  set_tests_properties(pid0-single-header-example PROPERTIES LABELS "example-smoke;local" TIMEOUT 10)
endif()

if(PID0_ENABLE_ASAN)
  add_executable(pid0-sanitizer-probe pid0_sanitizer_probe.c)
  pid0_configure_c_executable(pid0-sanitizer-probe)
  add_test(NAME pid0-sanitizer-failure
    COMMAND "${CMAKE_COMMAND}" "-DPID0_SANITIZER_PROBE=$<TARGET_FILE:pid0-sanitizer-probe>"
      -P "${CMAKE_CURRENT_SOURCE_DIR}/pid0_sanitizer_failure_test.cmake")
  set_tests_properties(pid0-sanitizer-failure PROPERTIES LABELS "local;sanitizer" TIMEOUT 10)
endif()

set(PID0_RUNTIME_TEST_EXECUTABLES
  "$<TARGET_FILE:pid0-test-helper>"
  "$<TARGET_FILE:pid0-unit-tests>"
  "$<TARGET_FILE:pid0-single-header-unit-tests>"
  "$<TARGET_FILE:pid0-integration-tests>"
)
if(TARGET pid0-sanitizer-probe)
  list(APPEND PID0_RUNTIME_TEST_EXECUTABLES "$<TARGET_FILE:pid0-sanitizer-probe>")
endif()
if(TARGET pid0-example)
  list(APPEND PID0_RUNTIME_TEST_EXECUTABLES "$<TARGET_FILE:pid0-example>")
endif()
if(TARGET pid0-single-header-example)
  list(APPEND PID0_RUNTIME_TEST_EXECUTABLES "$<TARGET_FILE:pid0-single-header-example>")
endif()
list(JOIN PID0_RUNTIME_TEST_EXECUTABLES "|" PID0_RUNTIME_TEST_EXECUTABLES_ARG)
set(PID0_RUNTIME_TEST_STATIC OFF)
if(CMAKE_EXE_LINKER_FLAGS MATCHES "(^|[ \t])-static([ \t]|$)")
  set(PID0_RUNTIME_TEST_STATIC ON)
endif()
# Do not run a foreign ELF loader through CTest or QEMU. Cross configurations
# retain metadata-only verification until the project explicitly supports a runner.
set(PID0_RUNTIME_TEST_VERIFY_RESOLUTION OFF)
if(PID0_TARGET_ID MATCHES "^x86_64-linux-")
  set(PID0_RUNTIME_TEST_VERIFY_RESOLUTION ON)
endif()
set(PID0_RUNTIME_TEST_REQUIRED_LIBRARIES "")
if(PID0_ENABLE_ASAN)
  list(APPEND PID0_RUNTIME_TEST_REQUIRED_LIBRARIES libasan.so libubsan.so)
endif()
list(JOIN PID0_RUNTIME_TEST_REQUIRED_LIBRARIES "|" PID0_RUNTIME_TEST_REQUIRED_LIBRARIES_ARG)
add_test(
  NAME pid0-bootlin-runtime
  COMMAND
    ${CMAKE_COMMAND}
      "-DPID0_READELF=${CMAKE_READELF}"
      "-DPID0_EXPECT_STATIC=${PID0_RUNTIME_TEST_STATIC}"
      "-DPID0_EXPECTED_INTERPRETER=${PID0_BOOTLIN_ELF_INTERPRETER}"
      "-DPID0_EXPECTED_RPATH=${PID0_BOOTLIN_RUNTIME_RPATH}"
      "-DPID0_EXPECTED_RUNTIME_ROOT=${PID0_BOOTLIN_ROOT}"
      "-DPID0_VERIFY_RUNTIME_RESOLUTION=${PID0_RUNTIME_TEST_VERIFY_RESOLUTION}"
      "-DPID0_REQUIRED_RUNTIME_LIBRARIES=${PID0_RUNTIME_TEST_REQUIRED_LIBRARIES_ARG}"
      "-DPID0_LOCAL_LIBRARIES=$<TARGET_FILE:${PID0_CMOCKA_TARGET}>"
      "-DPID0_EXECUTABLES=${PID0_RUNTIME_TEST_EXECUTABLES_ARG}"
      -P ${CMAKE_SOURCE_DIR}/tests/pid0_bootlin_runtime_test.cmake
)
set_tests_properties(pid0-bootlin-runtime PROPERTIES LABELS "local;runtime" TIMEOUT 10)

if(PID0_USING_GLIBC AND CMAKE_BUILD_TYPE STREQUAL "Debug")
  add_executable(pid0-stack-test pid0_stack_test.c)
  target_link_libraries(pid0-stack-test PRIVATE pid0::pid0)
  pid0_configure_c_executable(pid0-stack-test)
  add_test(NAME pid0-stack-test COMMAND pid0-stack-test)
  set_tests_properties(pid0-stack-test PROPERTIES LABELS "local;runtime" TIMEOUT 10)
  get_property(pid0_tests DIRECTORY PROPERTY TESTS)
  set_tests_properties(${pid0_tests} PROPERTIES
    ENVIRONMENT "GLIBC_TUNABLES=glibc.pthread.stack_cache_size=0")
endif()
