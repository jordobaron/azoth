#!/usr/bin/env bash
# Packs a release build of Azoth for macOS as Azoth.app in a disk image, in
# dist/. Build build/azoth first, with `nim c -d:release`. Homebrew must have
# dylibbundler.
#
#   packaging/macos/package.sh VERSION
set -euo pipefail

version="$1"
root="$(cd "$(dirname "$0")/../.." && pwd)"
build="$root/build"
dist="$root/dist"
app="$build/Azoth.app"
mkdir -p "$dist"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" \
  "$app/Contents/Frameworks"
cp "$build/azoth" "$app/Contents/MacOS/azoth"
cp -R "$root/assets" "$app/Contents/Resources/assets"
cp "$root/packaging/icon/Azoth.icns" "$app/Contents/Resources/"
# The versions of a bundle take only numbers, thus 0.2.4-alpha gives 0.2.4.
sed "s/@VERSION@/${version%%-*}/g" "$root/packaging/macos/Info.plist" \
  > "$app/Contents/Info.plist"

# Copy the libraries of Homebrew and wgpu-native into the app, and point
# the program and the libraries at those copies. The build links
# wgpu-native from the cache of nim-webgpu, and keeps that folder as an
# rpath of the program.
wgpu=""
for dir in $(otool -l "$build/azoth" | awk '$1 == "path" { print $2 }'); do
  if [ -e "$dir/libwgpu_native.dylib" ]; then wgpu="$dir"; fi
done
if [ -z "$wgpu" ]; then
  echo "package.sh: no rpath of build/azoth holds libwgpu_native.dylib" >&2
  exit 1
fi
dylibbundler --overwrite-dir --bundle-deps --create-dir \
  --fix-file "$app/Contents/MacOS/azoth" \
  --dest-dir "$app/Contents/Frameworks" \
  --install-path "@executable_path/../Frameworks/" \
  --search-path "$wgpu"

# Apple silicon runs only signed code, and the changes above break the
# signature of the linker. Sign again, without an identity.
codesign --force --deep --sign - "$app"

stage="$build/dmg"
rm -rf "$stage"
mkdir -p "$stage"
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -volname "Azoth" -srcfolder "$stage" -ov -format UDZO \
  "$dist/Azoth-$version-macos-arm64.dmg"
