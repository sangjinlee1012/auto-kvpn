#!/bin/bash
# Draw the app's real views offscreen to PNG files in build/views/, from fixed example values, for review. It
# starts no app, helper, network request or timer. A tool for review, not a check: test.sh does not run it.
#
# Usage: ./scripts/render-views.sh, then open build/views/.
set -euo pipefail
cd "$(dirname "$0")/.."
destination=build/views
rm -rf "$destination"
mkdir -p "$destination"
swift run --scratch-path build/swift-tests RenderViews "$destination"
