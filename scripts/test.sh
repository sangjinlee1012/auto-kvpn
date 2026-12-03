#!/bin/bash
# Offline tests. This command never connects or changes network settings.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
python3 -m unittest discover -s tests -v
frameworks="$(xcode-select -p)/Library/Developer/Frameworks"
swift test --disable-xctest --scratch-path build/swift-tests -Xswiftc -F -Xswiftc "$frameworks"
# The package checks the core. Also type-check the app's actual presentation and entry point.
app_sources=()
for source in macos/*.swift; do
    case "$source" in macos/Client.swift|macos/HelperMain.swift) ;; *) app_sources+=("$source") ;; esac
done
xcrun swiftc -typecheck "${app_sources[@]}"
for script in scripts/*.sh; do bash -n "$script"; done
./scripts/build-help.sh
