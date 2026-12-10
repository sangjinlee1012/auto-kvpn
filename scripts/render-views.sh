#!/bin/bash
# Draw the app's real views offscreen to PNG files in build/views/, from fixed example values, for review. It
# starts no app, helper, network request or timer. A tool for review, not a check: test.sh does not run it.
#
# Usage: ./scripts/render-views.sh, then open build/views/.
#        ./scripts/render-views.sh --docs also copies the user guide's pictures, in the light appearance, into
#        docs/user/images/. Releasing runs it, so the guide shows the release's own views.
set -euo pipefail
cd "$(dirname "$0")/.."
destination=build/views
rm -rf "$destination"
mkdir -p "$destination"
swift run --scratch-path build/swift-tests RenderViews "$destination"

# The pictures the user guide shows: the one owner of the list. Each is the light rendering of a view above.
guide_pictures=(status-connected-history status-connected-readiness-problem status-waiting-for-sms-code settings-setup)
if [[ ${1:-} == --docs ]]; then
    mkdir -p docs/user/images
    for name in "${guide_pictures[@]}"; do
        cp "$destination/$name-light.png" "docs/user/images/$name.png"
    done
    echo "Copied ${#guide_pictures[@]} pictures into docs/user/images/."
fi
