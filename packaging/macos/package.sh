#!/usr/bin/env bash
# Packs a release build of Wyrd for macOS as Wyrd.app in a disk image, in
# dist/. Build build/wyrd first, with `nim c -d:release`. Homebrew must have
# dylibbundler.
#
#   packaging/macos/package.sh VERSION
set -euo pipefail

version="$1"
root="$(cd "$(dirname "$0")/../.." && pwd)"
build="$root/build"
dist="$root/dist"
app="$build/Wyrd.app"
mkdir -p "$dist"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" \
  "$app/Contents/Frameworks"
cp "$build/wyrd" "$app/Contents/MacOS/wyrd"
cp -R "$root/assets" "$app/Contents/Resources/assets"
cp "$root/packaging/icon/Wyrd.icns" "$app/Contents/Resources/"
sed "s/@VERSION@/$version/g" "$root/packaging/macos/Info.plist" \
  > "$app/Contents/Info.plist"

# Copy the libraries of Homebrew and wgpu-native into the app, and point
# the program and the libraries at those copies.
wgpu="$root/../nim-webgpu/vendor/wgpu-native/lib"
dylibbundler --overwrite-dir --bundle-deps --create-dir \
  --fix-file "$app/Contents/MacOS/wyrd" \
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
hdiutil create -volname "Wyrd" -srcfolder "$stage" -ov -format UDZO \
  "$dist/Wyrd-$version-macos-arm64.dmg"
