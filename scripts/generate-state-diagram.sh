#!/bin/bash
# Write the connection's state diagram into docs/architecture/06-runtime-view.md, generated from the states the connection machine
# reaches (tests/StateDiagram.swift). ./scripts/test.sh fails while the committed diagram differs from this one.
#
# Usage: ./scripts/generate-state-diagram.sh
set -euo pipefail
cd "$(dirname "$0")/.."
frameworks="$(xcode-select -p)/Library/Developer/Frameworks"
AUTO_KVPN_WRITE_DIAGRAM=1 swift test --disable-xctest --scratch-path build/swift-tests -Xswiftc -F -Xswiftc "$frameworks" \
    --filter theCommittedStateDiagramIsTheGeneratedOne
