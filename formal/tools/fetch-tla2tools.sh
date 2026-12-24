#!/bin/sh
# Download the pinned tla2tools.jar, verify its SHA-256, and print its path.
# A jar already in the directory is reused once its checksum matches.
#
# Usage: fetch-tla2tools.sh [directory]   (default: formal/tools/.cache)
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=tla2tools.version
. "$here/tla2tools.version"
dir="${1:-$here/.cache}"
jar="$dir/tla2tools-$TLA2TOOLS_VERSION.jar"
url="https://github.com/tlaplus/tlaplus/releases/download/v$TLA2TOOLS_VERSION/tla2tools.jar"

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

mkdir -p "$dir"
if [ ! -f "$jar" ] || [ "$(sha256 "$jar")" != "$TLA2TOOLS_SHA256" ]; then
  curl -sSfL -o "$jar.part" "$url"
  actual="$(sha256 "$jar.part")"
  if [ "$actual" != "$TLA2TOOLS_SHA256" ]; then
    rm -f "$jar.part"
    echo "tla2tools.jar from $url has SHA-256 $actual, expected $TLA2TOOLS_SHA256" >&2
    exit 1
  fi
  mv "$jar.part" "$jar"
fi
echo "$jar"
