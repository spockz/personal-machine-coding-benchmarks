#!/usr/bin/env bash
set -euo pipefail

SUITE_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
ENVOY_VERSION=1.39.0
ENVOY_TAG="v$ENVOY_VERSION"
ENVOY_COMMIT=8eea3285d6bdb89f8ea34632cfe7ce1608a8f374
ENVOY_DIRECTORY="$SUITE_ROOT/projects/envoy"
SOURCE_MARKER="$ENVOY_DIRECTORY/.benchmark-source-tag"
ARCHIVE_URL="https://github.com/envoyproxy/envoy/archive/refs/tags/$ENVOY_TAG.tar.gz"

if [[ -f $SOURCE_MARKER ]] && [[ $(<"$SOURCE_MARKER") == "$ENVOY_TAG" ]]; then
  exit 0
fi

if [[ -e $ENVOY_DIRECTORY ]]; then
  echo "error: $ENVOY_DIRECTORY exists but is not the managed $ENVOY_TAG source tree" >&2
  echo "Remove or move it, then rerun setup." >&2
  exit 1
fi

command -v curl >/dev/null 2>&1 || { echo "error: curl is required to download Envoy" >&2; exit 1; }
command -v tar >/dev/null 2>&1 || { echo "error: tar is required to extract Envoy" >&2; exit 1; }

work_dir=$(mktemp -d "${TMPDIR:-/tmp}/envoy-source.XXXXXX")
trap 'rm -rf "$work_dir"' EXIT
archive="$work_dir/$ENVOY_TAG.tar.gz"
extracted="$work_dir/source"
mkdir "$extracted"

echo "Downloading Envoy $ENVOY_TAG..."
curl -fL --retry 3 --output "$archive" "$ARCHIVE_URL"
tar -xzf "$archive" -C "$extracted" --strip-components=1

actual_version=$(<"$extracted/VERSION.txt")
if [[ $actual_version != "$ENVOY_VERSION" ]]; then
  echo "error: expected Envoy $ENVOY_VERSION, archive contains $actual_version" >&2
  exit 1
fi

printf '%s' "$ENVOY_COMMIT" > "$extracted/SOURCE_VERSION"
printf '%s\n' "$ENVOY_TAG" > "$extracted/.benchmark-source-tag"
mv "$extracted" "$ENVOY_DIRECTORY"
echo "Installed Envoy $ENVOY_TAG in $ENVOY_DIRECTORY"
