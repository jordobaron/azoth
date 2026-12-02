#!/usr/bin/env bash
# Prints VERSION=... for the build: the version in Cargo.toml, with "-dev"
# when not building a matching v* tag. A mismatched tag stops the build.
set -euo pipefail

cargo_toml="$(dirname "$0")/../Cargo.toml"
version=$(sed -n 's/^version *= *"\([^"]*\)".*/\1/p' "$cargo_toml" | head -n 1)
if [[ -z "$version" ]]; then
  echo "Could not read package version from $cargo_toml" >&2
  exit 1
fi
if [[ "${GITHUB_REF:-}" != refs/tags/v* ]]; then
  echo "VERSION=$version-dev"
elif [[ "${GITHUB_REF_NAME#v}" == "$version" ]]; then
  echo "VERSION=$version"
else
  echo "The tag $GITHUB_REF_NAME does not match Cargo.toml: $version" >&2
  exit 1
fi
