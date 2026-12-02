#!/usr/bin/env bash
# Packs a release build of Azoth for Linux into dist/: a tarball, and an
# AppImage when LINUXDEPLOY points to linuxdeploy.
# Build target/release/azoth first with `cargo build --release`.
#
#   LINUXDEPLOY=path/to/linuxdeploy packaging/linux/package.sh VERSION
set -euo pipefail

version="$1"
root="$(cd "$(dirname "$0")/../.." && pwd)"
build="$root/build"
dist="$root/dist"
binary="$root/target/release/azoth"
mkdir -p "$dist"

name="azoth-$version-linux-x86_64"
stage="$build/$name"
rm -rf "$stage"
mkdir -p "$stage"
cp "$binary" "$stage/"
tar -czf "$dist/$name.tar.gz" -C "$build" "$name"

if [ -z "${LINUXDEPLOY:-}" ]; then exit 0; fi

appdir="$build/AppDir"
rm -rf "$appdir"
mkdir -p "$appdir/usr/bin"
cp "$binary" "$appdir/usr/bin/"

icons=()
for icon in "$root"/packaging/icon/hicolor/*/apps/azoth.*; do
  icons+=(--icon-file "$icon")
done

APPIMAGE_EXTRACT_AND_RUN=1 OUTPUT="$dist/Azoth-$version-x86_64.AppImage" \
  "$LINUXDEPLOY" --appdir "$appdir" \
  --executable "$appdir/usr/bin/azoth" \
  --desktop-file "$root/packaging/linux/azoth.desktop" \
  "${icons[@]}" \
  --output appimage
