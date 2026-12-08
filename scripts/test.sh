#!/bin/bash
# Offline tests. This command never connects or changes network settings.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
python3 scripts/check-docs.py
python3 scripts/check-colors.py
python3 scripts/check-controls.py
python3 scripts/check-text.py
python3 scripts/check-scrolling.py
python3 -m unittest discover -s tests -v
frameworks="$(xcode-select -p)/Library/Developer/Frameworks"
swift test --disable-xctest --scratch-path build/swift-tests -Xswiftc -F -Xswiftc "$frameworks"
# The package checks the core. Also type-check the app as the build compiles it, entry point included.
source scripts/build.sh
swift_sources Shared App
parallel_swiftc -typecheck "${sources[@]}"
for script in scripts/*.sh; do bash -n "$script"; done
./scripts/build-help.sh
