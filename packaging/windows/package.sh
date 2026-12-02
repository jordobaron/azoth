#!/usr/bin/env bash
# Stages the Windows release binary in build/windows for Inno Setup.
# Build target/release/azoth.exe first with `cargo build --release`.
#
#   packaging/windows/package.sh
set -euo pipefail

root="$(cd "$(dirname "$0")/../.." && pwd)"
stage="$root/build/windows"

rm -rf "$stage"
mkdir -p "$stage"
cp "$root/target/release/azoth.exe" "$stage/"
