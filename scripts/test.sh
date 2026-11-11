#!/bin/zsh
# Compiles Sources/Core with tests/ into build/run-tests and runs it. Prints one PASS line or the failures.
set -euo pipefail
root=${0:A:h:h}
mkdir -p $root/build
swiftc -swift-version 6 -warnings-as-errors -target arm64-apple-macos14.0 \
  $root/Sources/Core/*.swift $root/Sources/MIDI/*.swift $root/tests/*.swift -o $root/build/run-tests
$root/build/run-tests
