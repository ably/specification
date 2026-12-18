#!/bin/sh
# Parse every model with SANY, the TLA+ parser, without model-checking it.
# SANY exits 0 on some semantic errors, so its output is checked too.
#
# Usage: parse.sh [model-directory ...]   (default: every model)
set -u
here="$(cd "$(dirname "$0")" && pwd)"
jar="${TLA2TOOLS_JAR:-}"
if [ -z "$jar" ]; then
  jar="$("$here/fetch-tla2tools.sh")" || exit 2
fi
[ $# -eq 0 ] && set -- "$here"/../models/*/

status=0
for arg in "$@"; do
  dir="$(cd "$arg" && pwd)"
  module="$(basename "$dir")"
  if out="$(cd "$dir" && java -cp "$jar" tla2sany.SANY "$module.tla" 2>&1)" \
      && ! printf '%s\n' "$out" | grep -q '\*\*\* Errors'; then
    echo "ok    $module"
  else
    echo "FAIL  $module"
    printf '%s\n' "$out"
    status=1
  fi
done
exit $status
