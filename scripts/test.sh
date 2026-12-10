#!/bin/bash
# The offline check of a change: the docs and Swift source checks, the Python and Swift tests, a type check of the
# app with its entry point, a syntax check of every script, and the help build. It never connects, reads real
# credentials or changes network settings, and it stops at the first failure.
#
# Usage: ./scripts/test.sh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
python3 scripts/check-docs.py
python3 scripts/check-colors.py
python3 scripts/check-controls.py
python3 scripts/check-text.py
python3 scripts/check-scrolling.py
python3 scripts/check-clock.py
python3 -m unittest discover -s tests -v
frameworks="$(xcode-select -p)/Library/Developer/Frameworks"
swift test --disable-xctest --scratch-path build/swift-tests -Xswiftc -F -Xswiftc "$frameworks"
# The package checks the core. Also type-check the app as the build compiles it, entry point included.
source scripts/build.sh
swift_sources Shared App
parallel_swiftc -typecheck "${sources[@]}"
for script in scripts/*.sh; do bash -n "$script"; done
./scripts/build-help.sh
