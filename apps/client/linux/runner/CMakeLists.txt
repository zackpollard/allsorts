cmake_minimum_required(VERSION 3.18)
project(runner LANGUAGES C CXX)

# GTK brings this one too. It finds the functions of the graphics driver.
pkg_check_modules(EPOXY REQUIRED IMPORTED_TARGET epoxy)

# How Wayland is asked to leave the screen on. GTK links the library already, and this makes the few lines that go with it.
pkg_check_modules(WAYLAND REQUIRED IMPORTED_TARGET wayland-client)
pkg_get_variable(WAYLAND_PROTOCOLS wayland-protocols pkgdatadir)
find_program(WAYLAND_SCANNER wayland-scanner REQUIRED)
set(IDLE_INHIBIT "${WAYLAND_PROTOCOLS}/unstable/idle-inhibit/idle-inhibit-unstable-v1.xml")
foreach(output "client-header;idle-inhibit.h" "private-code;idle-inhibit.c")
  list(GET output 0 kind)
  list(GET output 1 file)
  add_custom_command(OUTPUT "${file}" DEPENDS "${IDLE_INHIBIT}"
    COMMAND "${WAYLAND_SCANNER}" ${kind} "${IDLE_INHIBIT}" "${CMAKE_CURRENT_BINARY_DIR}/${file}")
endforeach()

add_executable(${BINARY_NAME}
  "main.cc"
  "device.cc"
  "full_screen.cc"
  "graphics.cc"
  "media_controls.cc"
  "screen_keeper.cc"
  "video_texture.cc"
  "window_place.cc"
  "${CMAKE_CURRENT_BINARY_DIR}/idle-inhibit.c"
  "${CMAKE_CURRENT_BINARY_DIR}/idle-inhibit.h"
  "${FLUTTER_MANAGED_DIR}/generated_plugin_registrant.cc"
)
apply_standard_settings(${BINARY_NAME})
target_compile_definitions(${BINARY_NAME} PRIVATE
  APPLICATION_ID="${APPLICATION_ID}" APPLICATION_NAME="${APPLICATION_NAME}")
target_link_libraries(${BINARY_NAME} PRIVATE flutter PkgConfig::GTK PkgConfig::EPOXY PkgConfig::WAYLAND
  ${CMAKE_DL_LIBS})
target_include_directories(${BINARY_NAME} PRIVATE "${CMAKE_SOURCE_DIR}" "${CMAKE_CURRENT_BINARY_DIR}"
  "${CMAKE_SOURCE_DIR}/../../../third_party/mpv")
