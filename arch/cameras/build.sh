#!/bin/sh
# On the tablet: build.sh <pipewire source tree with the patch applied>, then install as root.
# Rebuild when libcamera changes its soname; until then PipeWire falls back to its own plugin.
set -e
here=$(cd "$(dirname "$0")" && pwd)
src=$1/spa/plugins/libcamera
out=${OUT:-/tmp/gts7xl-cameras}
mkdir -p "$out"; touch "$out/config.h"
gcc -O2 -fPIC -c "$src/libcamera.c" -I"$out" $(pkg-config --cflags libspa-0.2 libcamera) -o "$out/a.o"
for f in manager device source; do
	g++ -std=c++20 -O2 -fPIC -c "$src/libcamera-$f.cpp" -I"$out" $(pkg-config --cflags libspa-0.2 libcamera) -o "$out/$f.o" &
done
wait
g++ -shared -o "$out/libspa-libcamera.so" "$out"/a.o "$out"/manager.o "$out"/device.o "$out"/source.o $(pkg-config --libs libcamera) -lpthread
gcc -O2 -Wall -o "$out/gts7xl-screen-rotation" "$here/gts7xl-screen-rotation.c" $(pkg-config --cflags --libs wayland-client)
