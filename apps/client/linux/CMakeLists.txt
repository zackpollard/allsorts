# From Flutter's template. The parts about the bundle at the end have to stay as they are, or `flutter build` fails.
cmake_minimum_required(VERSION 3.18)
project(runner LANGUAGES C CXX)

set(BINARY_NAME "everyfin")
set(APPLICATION_ID "org.everyfin")
set(APPLICATION_NAME "Everyfin")
# Another copy beside the real one, with settings of its own, as tool/build_linux.sh makes for development.
if(NOT "$ENV{APP_SUFFIX}" STREQUAL "")
  string(APPEND APPLICATION_ID ".$ENV{APP_SUFFIX}")
  string(APPEND APPLICATION_NAME " ($ENV{APP_SUFFIX})")
endif()

cmake_policy(SET CMP0063 NEW)

# The libraries lie in lib/ beside the program.
set(CMAKE_INSTALL_RPATH "$ORIGIN/lib")

if(NOT CMAKE_BUILD_TYPE)
  set(CMAKE_BUILD_TYPE "Debug" CACHE STRING "Flutter build mode" FORCE)
endif()

# Plugins use this one too.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_14)
  target_compile_options(${TARGET} PRIVATE -Wall -Werror)
  target_compile_options(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:-O3>")
  target_compile_definitions(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:NDEBUG>")
endfunction()

set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK REQUIRED IMPORTED_TARGET gtk+-3.0)

add_subdirectory("runner")
add_dependencies(${BINARY_NAME} flutter_assemble)

# Only the copy in the bundle finds its files.
set_target_properties(${BINARY_NAME} PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/intermediates_do_not_run")

include(flutter/generated_plugins.cmake)

# === The bundle: a folder that runs wherever it is put ===
set(BUILD_BUNDLE_DIR "${PROJECT_BINARY_DIR}/bundle")
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

# Nothing of an earlier build stays in there.
install(CODE "file(REMOVE_RECURSE \"${BUILD_BUNDLE_DIR}/\")" COMPONENT Runtime)

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}/lib")
set(INSTALL_BUNDLE_SHARE_DIR "${CMAKE_INSTALL_PREFIX}/share")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}" COMPONENT Runtime)
install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)
install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" COMPONENT Runtime)

# How desktops find the app and its icon, for packages of it.
configure_file("everyfin.desktop.in" "${APPLICATION_ID}.desktop" @ONLY)
install(FILES "${CMAKE_CURRENT_BINARY_DIR}/${APPLICATION_ID}.desktop"
  DESTINATION "${INSTALL_BUNDLE_SHARE_DIR}/applications" COMPONENT Runtime)
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/../../../docs/icon.svg"
  DESTINATION "${INSTALL_BUNDLE_SHARE_DIR}/icons/hicolor/scalable/apps" RENAME "${APPLICATION_ID}.svg" COMPONENT Runtime)
# The others that someone can choose for the window.
foreach(colour seaGreen moonlight coralReef jellyfinBlue bright)
  install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/icons/${colour}.svg"
    DESTINATION "${INSTALL_BUNDLE_SHARE_DIR}/icons/hicolor/scalable/apps" RENAME "${APPLICATION_ID}-${colour}.svg" COMPONENT Runtime)
endforeach()

foreach(bundled_library ${PLUGIN_BUNDLED_LIBRARIES})
  install(FILES "${bundled_library}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" COMPONENT Runtime)
endforeach(bundled_library)

# What the build hooks of packages make.
install(DIRECTORY "${PROJECT_BUILD_DIR}native_assets/linux/" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" COMPONENT Runtime)

install(DIRECTORY "${PROJECT_BUILD_DIR}/flutter_assets" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

if(NOT CMAKE_BUILD_TYPE MATCHES "Debug")
  install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}" COMPONENT Runtime)
endif()
