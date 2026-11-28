#!/usr/bin/env bash
# Packs a release build of Azoth for Linux in dist/: a tarball, and an
# AppImage when LINUXDEPLOY names the linuxdeploy tool. Build build/azoth
# first, with `nim c -d:release`.
#
#   LINUXDEPLOY=path/to/linuxdeploy packaging/linux/package.sh VERSION
set -euo pipefail

version="$1"
root="$(cd "$(dirname "$0")/../.." && pwd)"
build="$root/build"
dist="$root/dist"
binary="$build/azoth"
mkdir -p "$dist"

# Most systems do not have wgpu-native or GLFW 3.4. The program finds them
# beside it, through its $ORIGIN search path.
libs=$(ldd "$binary" | awk '/libwgpu_native|libglfw/ { print $3 }')

name="azoth-$version-linux-x86_64"
stage="$build/$name"
rm -rf "$stage"
mkdir -p "$stage"
cp "$binary" "$stage/"
for lib in $libs; do cp -L "$lib" "$stage/"; done
cp -r "$root/assets" "$stage/assets"
tar -czf "$dist/$name.tar.gz" -C "$build" "$name"

if [ -z "${LINUXDEPLOY:-}" ]; then exit 0; fi

appdir="$build/AppDir"
rm -rf "$appdir"
mkdir -p "$appdir/usr/bin" "$appdir/usr/share/azoth"
cp "$binary" "$appdir/usr/bin/"
cp -r "$root/assets" "$appdir/usr/share/azoth/assets"
# Debby opens SQLite by its name when the program runs, thus linuxdeploy
# does not see it. Give it the library.
sqlite=$(ldconfig -p |
  awk '/libsqlite3\.so\.0 / && /x86-64/ { print $NF; exit }')
# Each size of the icon, and the SVG for the others, thus no desktop shrinks
# a large picture to a small one.
icons=()
for icon in "$root"/packaging/icon/hicolor/*/apps/azoth.*; do
  icons+=(--icon-file "$icon")
done
# The extraction lets the tool run without FUSE, as on a CI runner.
APPIMAGE_EXTRACT_AND_RUN=1 OUTPUT="$dist/Azoth-$version-x86_64.AppImage" \
  "$LINUXDEPLOY" --appdir "$appdir" \
  --executable "$appdir/usr/bin/azoth" \
  --desktop-file "$root/packaging/linux/azoth.desktop" \
  "${icons[@]}" \
  --library "$sqlite" \
  --output appimage
