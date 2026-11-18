#!/usr/bin/env bash
# Puts a release build of Wyrd for Windows and the DLLs it needs in
# build/windows, for the installer. Run it in the MINGW64 shell of MSYS2 after
# the build of build/wyrd.exe, which copies wgpu_native.dll beside it.
#
#   packaging/windows/package.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
build="$root/build"
# Not build/Wyrd: MSYS2 reads a missing "Wyrd" as "wyrd.exe", thus rm -rf
# deletes the program.
stage="$build/windows"

rm -rf "$stage"
mkdir -p "$stage"
cp "$build/wyrd.exe" "$build/wgpu_native.dll" "$stage/"
cp -r "$root/assets" "$stage/assets"
# The DLLs of MSYS2 that the program loads: GLFW, FreeType, HarfBuzz, the
# libraries that they use and the runtime of GCC.
for dll in $(ldd "$build/wyrd.exe" | awk '$3 ~ /^\/mingw64\// { print $3 }')
do
  cp "$dll" "$stage/"
done
# Debby opens SQLite by this name.
cp /mingw64/bin/libsqlite3-0.dll "$stage/sqlite3_64.dll"
