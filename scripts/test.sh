#!/bin/bash
# Offline tests. This command never connects or changes network settings.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
python3 -m unittest discover -s tests -v
frameworks="$(xcode-select -p)/Library/Developer/Frameworks"
swift test --disable-xctest --scratch-path build/swift-tests -Xswiftc -F -Xswiftc "$frameworks" -Xlinker -rpath -Xlinker "$frameworks"
for script in scripts/*.sh; do bash -n "$script"; done
