execute_process(
  COMMAND "${CMAKE_COMMAND}" -E env --unset=UBSAN_OPTIONS "${PID0_SANITIZER_PROBE}"
  RESULT_VARIABLE result
  ERROR_VARIABLE diagnostic
)
if(result STREQUAL "0" OR NOT diagnostic MATCHES "runtime error: signed integer overflow")
  message(FATAL_ERROR "UBSan must diagnose overflow and fail the process: ${result}\n${diagnostic}")
endif()
