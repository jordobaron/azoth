#!/usr/bin/env bash
# Prints VERSION=... for the build: the version of a tag such as v0.1.0, or
# else the version of azoth.nimble with "-dev".
set -euo pipefail

if [[ "${GITHUB_REF:-}" == refs/tags/v* ]]; then
  echo "VERSION=${GITHUB_REF_NAME#v}"
else
  nimble="$(dirname "$0")/../azoth.nimble"
  version=$(sed -n 's/^version *= *"\(.*\)"/\1/p' "$nimble")
  echo "VERSION=$version-dev"
fi
