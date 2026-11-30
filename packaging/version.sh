#!/usr/bin/env bash
# Prints VERSION=... for the build: the version of azoth.nimble, with "-dev"
# without a tag such as v0.2.4-alpha. A tag of another version stops the
# build.
set -euo pipefail

nimble="$(dirname "$0")/../azoth.nimble"
version=$(sed -n 's/^version *= *"\(.*\)"/\1/p' "$nimble")
if [[ "${GITHUB_REF:-}" != refs/tags/v* ]]; then
  echo "VERSION=$version-dev"
elif [[ "${GITHUB_REF_NAME#v}" == "$version" ]]; then
  echo "VERSION=$version"
else
  echo "The tag $GITHUB_REF_NAME does not match azoth.nimble: $version" >&2
  exit 1
fi
