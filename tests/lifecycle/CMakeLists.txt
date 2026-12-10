cmake_minimum_required(VERSION 3.28)
project(pid0_lifecycle NONE)
enable_testing()
get_filename_component(PID0_ROOT "${CMAKE_CURRENT_LIST_DIR}/../.." ABSOLUTE)
add_test(NAME source-archive COMMAND "${PID0_ROOT}/scripts/package.sh" source --source-smoke)
set_tests_properties(source-archive PROPERTIES LABELS source TIMEOUT 300 RUN_SERIAL TRUE)
add_test(NAME container-smoke COMMAND "${PID0_ROOT}/scripts/container-smoke-test.sh")
set_tests_properties(container-smoke PROPERTIES LABELS "container;optional" TIMEOUT 120
  RUN_SERIAL TRUE)
