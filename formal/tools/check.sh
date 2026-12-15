#!/bin/sh
# Model-check configs and compare each result with the outcome its first line
# documents: "Expected: PASS" or "Expected: FAIL <Property>". A broken liveness
# property is reported as "FAIL liveness", because TLC doesn't name it.
#
# Usage: check.sh [model-directory | config.cfg ...]
#   With no arguments, checks every config of every model in formal/models.
#
# Environment:
#   TLA2TOOLS_JAR   tla2tools.jar to use; by default fetch-tla2tools.sh
#                   downloads the pinned release and verifies its checksum
#   TLC_JAVA_OPTS   JVM options (default: -XX:+UseParallelGC)
#   TLC_WORKERS     TLC worker threads (default: auto)
#   TLC_OUT         if set, TLC's full output for each config is written here
#
# Needs Java 11 or later. Exits non-zero if any outcome differs.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
models="$(cd "$here/../models" && pwd)"
jar="${TLA2TOOLS_JAR:-}"
if [ -z "$jar" ]; then
  jar="$("$here/fetch-tla2tools.sh")" || exit 2
fi
meta="$(mktemp -d)"
trap 'rm -rf "$meta"' EXIT
[ -n "${TLC_OUT:-}" ] && mkdir -p "$TLC_OUT"

[ $# -eq 0 ] && set -- "$models"
configs=""
for arg in "$@"; do
  if [ -d "$arg" ]; then
    configs="$configs $(find "$arg" -name '*.cfg' | sort)"
  else
    configs="$configs $arg"
  fi
done

status=0
for cfg in $configs; do
  dir="$(cd "$(dirname "$cfg")" && pwd)"
  module="$(basename "$dir")"
  name="$module/$(basename "$cfg")"
  expected="$(head -1 "$cfg" | sed -E -n 's/.*Expected: (PASS|FAIL [A-Za-z]+).*/\1/p')"
  if [ -z "$expected" ]; then
    echo "FAIL  $name: the first line documents no expected outcome"
    status=1
    continue
  fi
  # TLC_JAVA_OPTS is split into words on purpose: it may hold several options.
  # shellcheck disable=SC2086
  out="$(cd "$dir" && java ${TLC_JAVA_OPTS:--XX:+UseParallelGC} -cp "$jar" tlc2.TLC \
          -workers "${TLC_WORKERS:-auto}" -deadlock -metadir "$meta/$module/$(basename "$cfg")" \
          -config "$(basename "$cfg")" "$module.tla" 2>&1)"
  [ -n "${TLC_OUT:-}" ] && printf '%s\n' "$out" > "$TLC_OUT/$module-$(basename "$cfg" .cfg).out"
  if printf '%s\n' "$out" | grep -q "No error has been found"; then
    actual="PASS"
  else
    prop="$(printf '%s\n' "$out" | sed -E -n 's/^Error: Invariant ([A-Za-z]+) is violated.*/\1/p' | head -1)"
    [ -z "$prop" ] && printf '%s\n' "$out" | grep -q "Temporal properties were violated" && prop="liveness"
    actual="FAIL ${prop:-error}"
  fi
  states="$(printf '%s\n' "$out" | sed -E -n 's/^[0-9]+ states generated, ([0-9]+) distinct.*/\1 distinct states/p')"
  if [ "$actual" = "$expected" ]; then
    echo "ok    $name: $actual ${states:+($states)}"
  else
    echo "FAIL  $name: expected '$expected', got '$actual'"
    printf '%s\n' "$out" | tail -40
    status=1
  fi
done
exit $status
