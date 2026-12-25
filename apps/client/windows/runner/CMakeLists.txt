cmake_minimum_required(VERSION 3.20)
project(runner LANGUAGES CXX)

add_executable(${BINARY_NAME} WIN32
  "main.cc"
  "device.cc"
  "full_screen.cc"
  "graphics_watch.cc"
  "icon.cc"
  "media_controls.cc"
  "message_loop.cc"
  "next_copy.cc"
  "screen_keeper.cc"
  "see_through.cc"
  "sleep_watch.cc"
  "video_layer.cc"
  "window.cc"
  "window_place.cc"
  "everyfin.rc"
  "everyfin.manifest"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)
apply_standard_settings(${BINARY_NAME})
# The version comes from pubspec.yaml, by way of Flutter.
target_compile_definitions(${BINARY_NAME} PRIVATE
  "APPLICATION_ID=L\"${APPLICATION_ID}\"" "APPLICATION_NAME=L\"${APPLICATION_NAME}\""
  "APPLICATION_VERSION=\"${FLUTTER_VERSION}\""
  "APPLICATION_VERSION_NUMBERS=${FLUTTER_VERSION_MAJOR},${FLUTTER_VERSION_MINOR},${FLUTTER_VERSION_PATCH},${FLUTTER_VERSION_BUILD}")
target_link_libraries(${BINARY_NAME} PRIVATE flutter flutter_wrapper_app comctl32.lib CoreMessaging.lib
  delayimp.lib dwmapi.lib dxgi.lib imm32.lib runtimeobject.lib shcore.lib shlwapi.lib)
# Only for videos, so that nothing waits for it when the app starts.
target_link_options(${BINARY_NAME} PRIVATE "/DELAYLOAD:CoreMessaging.dll")
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}")
add_dependencies(${BINARY_NAME} flutter_assemble)
