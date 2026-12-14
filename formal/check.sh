#!/bin/sh
# Model-check every <Module>_*.cfg and assert its documented outcome.
# Each config's first line reads "Expected: PASS" or "Expected: FAIL <Property>".
#
# Needs Java 11+ and tla2tools.jar (a stable release, checksum-verified), e.g.:
#   curl -sSfLO https://github.com/tlaplus/tlaplus/releases/download/v1.7.4/tla2tools.jar
#   echo "bee4a54f3ee3d4afc347c3240ec2d9e93b075104  tla2tools.jar" | shasum -a 1 -c
# (SHA-1 from the v1.7.4 release notes; SHA-256 is
#  936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88.)
#
# Usage: TLA2TOOLS_JAR=/path/to/tla2tools.jar ./check.sh [config ...]
set -u
cd "$(dirname "$0")"
JAR="${TLA2TOOLS_JAR:?set TLA2TOOLS_JAR to the path of tla2tools.jar}"
META="$(mktemp -d)"
trap 'rm -rf "$META"' EXIT

status=0
configs="${*:-$(ls *_*.cfg)}"
for cfg in $configs; do
  module="${cfg%%_*}"
  expected="$(head -1 "$cfg" | sed -E -n 's/.*Expected: (PASS|FAIL [A-Za-z]+).*/\1/p')"
  out="$(java -XX:+UseParallelGC -cp "$JAR" tlc2.TLC -workers auto -deadlock \
          -metadir "$META/$cfg" -config "$cfg" "$module.tla" 2>&1)"
  if echo "$out" | grep -q "No error has been found"; then
    actual="PASS"
  else
    prop="$(echo "$out" | sed -E -n 's/^Error: Invariant ([A-Za-z]+) is violated.*/\1/p' | head -1)"
    [ -z "$prop" ] && echo "$out" | grep -q "Temporal properties were violated" && prop="liveness"
    actual="FAIL ${prop:-error}"
  fi
  states="$(echo "$out" | sed -E -n 's/^[0-9]+ states generated, ([0-9]+) distinct.*/\1 distinct states/p')"
  if [ "$actual" = "$expected" ]; then
    echo "ok    $cfg: $actual ${states:+($states)}"
  else
    echo "FAIL  $cfg: expected '$expected', got '$actual'"
    echo "$out" | tail -40
    status=1
  fi
done
exit $status
