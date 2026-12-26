#!/bin/bash
# Makes the stand-ins, in the image: for ARM what the app loads, and for this PC the module for Weston. They land in /tv.
set -euo pipefail
arm=arm-linux-gnueabi
bus=/open/luna-service2
mkdir -p /tv /made/pbnjson/c && cd /made

names=()
for file in /open/webos-wayland-extensions/protocol/*.xml; do
  name=$(basename "$file" .xml)
  python3 /code/protocol.py "$file" "$name.xml"
  wayland-scanner server-header "$name.xml" "$name-server.h"
  wayland-scanner public-code "$name.xml" "$name.c"
  names+=("$name.c")
done
echo 'typedef struct jvalue* jvalue_ref;' >pbnjson/c/jtypes.h
echo '#pragma once
#include <pbnjson/c/jtypes.h>
namespace pbnjson { struct JValue { static JValue adopt(jvalue_ref) { return {}; } jvalue_ref peekRaw() const { return nullptr; } }; }' >pbnjson.hpp
cp /open/pmloglib/include/public/PmLogLib.h.in PmLogLib.h
cp /open/pmloglib/include/public/PmLogMsg.h .

library() { local name=$1; shift; "$arm-$compiler" -shared -fPIC -O1 -w "-Wl,-soname,$name" -o "/tv/$name" "$@"; }
compiler=gcc
library libwayland-webos-client.so.1 "${names[@]}" "/usr/lib/$arm/libwayland-client.so.0"
library libPmLogLib.so.3 /code/pmlog.c
library libluna-service2.so.3 /code/luna-service2.c "/usr/lib/$arm/libglib-2.0.so.0"
# What NDK 12 makes asks for the TV's graphics by the name of its chip.
library libmali.so.0 -x c /dev/null -x none -Wl,--no-as-needed "/usr/lib/$arm/libEGL.so.1" "/usr/lib/$arm/libGLESv2.so.2"
compiler=g++
# The TV's own library has as functions what is only in the headers of the open one.
library libluna-service2++.so.3 -fkeep-inline-functions /code/luna-service2++.cc "$bus/src/libluna-service2++/condition_variable.cpp" \
  -I. -I"$bus/include/public" -I"$bus/include/public/luna-service2++" -I"$bus/src/libluna-service2++" \
  -I/glib/usr/include/glib-2.0 -I"/glib/usr/lib/$arm/glib-2.0/include"
library libwebosi18n.so.1 /code/webosi18n.cc
gcc -shared -fPIC -O1 -Wall -Wno-incompatible-pointer-types -o /tv/tv.so /code/tv.c webos-shell.c webos-foreign.c webos-input-manager.c text.c -I. \
  $(pkg-config --cflags --libs weston libweston-14 wayland-server xkbcommon)
# Where the TV has it, and the program looks for it.
ln -sf "/usr/lib/$arm/ld-linux.so.3" /usr/lib/ld-linux.so.3
