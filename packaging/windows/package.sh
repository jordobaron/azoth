#!/usr/bin/env bash
# Puts a release build of Azoth for Windows and the DLLs it needs in
# build/windows, for the installer. Run it in the UCRT64 shell of MSYS2 after
# the build of build/azoth.exe, which copies wgpu_native.dll beside it.
#
#   packaging/windows/package.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
build="$root/build"
# Not build/Azoth: MSYS2 reads a missing "Azoth" as "azoth.exe", thus rm -rf
# deletes the program.
stage="$build/windows"

rm -rf "$stage"
mkdir -p "$stage"
cp "$build/azoth.exe" "$build/wgpu_native.dll" "$stage/"
cp -r "$root/assets" "$stage/assets"
# The DLLs of MSYS2 that the program loads: GLFW, FreeType, HarfBuzz, the
# libraries that they use and the runtime of GCC.
for dll in $(ldd "$build/azoth.exe" | awk '$3 ~ /^\/ucrt64\// { print $3 }')
do
  cp "$dll" "$stage/"
done
# Debby opens SQLite by this name.
cp /ucrt64/bin/libsqlite3-0.dll "$stage/sqlite3_64.dll"
