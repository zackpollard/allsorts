cmake_minimum_required(VERSION 3.20)
project(runner LANGUAGES CXX)

add_executable(${BINARY_NAME} WIN32
  "main.cc"
  "device.cc"
  "full_screen.cc"
  "message_loop.cc"
  "screen_keeper.cc"
  "sleep_watch.cc"
  "window.cc"
  "window_place.cc"
  "allsorts.rc"
  "allsorts.manifest"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)
apply_standard_settings(${BINARY_NAME})
# The version comes from pubspec.yaml, by way of Flutter.
target_compile_definitions(${BINARY_NAME} PRIVATE
  "APPLICATION_ID=L\"${APPLICATION_ID}\"" "APPLICATION_NAME=L\"${APPLICATION_NAME}\""
  "APPLICATION_VERSION=\"${FLUTTER_VERSION}\""
  "APPLICATION_VERSION_NUMBERS=${FLUTTER_VERSION_MAJOR},${FLUTTER_VERSION_MINOR},${FLUTTER_VERSION_PATCH},${FLUTTER_VERSION_BUILD}")
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app comctl32.lib dwmapi.lib imm32.lib shcore.lib)
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
add_dependencies(${BINARY_NAME} flutter_assemble)
