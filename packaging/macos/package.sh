#!/usr/bin/env bash
# Packs a release build of Azoth for macOS as Azoth.app in a disk image in
# dist/. Build target/release/azoth first with `cargo build --release`.
#
#   packaging/macos/package.sh VERSION
set -euo pipefail

version="$1"
root="$(cd "$(dirname "$0")/../.." && pwd)"
build="$root/build"
dist="$root/dist"
binary="$root/target/release/azoth"
app="$build/Azoth.app"
mkdir -p "$dist"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/azoth"
cp "$root/packaging/icon/Azoth.icns" "$app/Contents/Resources/"
# macOS bundle versions require numeric dot-separated components (0.1.0-beta -> 0.1.0).
sed "s/@VERSION@/${version%%-*}/g" "$root/packaging/macos/Info.plist" \
  > "$app/Contents/Info.plist"

# Ad-hoc sign so Apple silicon executes the bundle cleanly.
codesign --force --deep --sign - "$app"

tar -czf "$dist/Azoth-$version-macos-arm64.tar.gz" -C "$build" Azoth.app

stage="$build/dmg"
rm -rf "$stage"
mkdir -p "$stage"
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -volname "Azoth" -srcfolder "$stage" -ov -format UDZO \
  "$dist/Azoth-$version-macos-arm64.dmg"
