# What of the program is ours. The rest comes from LG's kit.
set(USER_APP_EXTRA_SRCS
  runner/development_log.cc
  runner/films.cc
  runner/main.cc
)

set(USER_APP_EXTRA_INCLUDE_DIRS
  ${CMAKE_CURRENT_SOURCE_DIR}
)

# Dart finds the functions of films.cc by their names.
set(CMAKE_ENABLE_EXPORTS ON)
