#!/bin/bash
# Render the user guides GitHub displays, usage, status-details and installation, into self-contained offline
# HTML, with links between them kept working offline (help-links.lua).
#
# Usage: ./scripts/build-help.sh [destination], by default build/help. build.sh writes them into the app.
set -euo pipefail
cd "$(dirname "$0")/.."
destination=${1:-build/help}
command -v pandoc >/dev/null || { echo 'Install Pandoc to build the offline help: brew install pandoc' >&2; exit 1; }
mkdir -p "$destination"
for guide in usage status-details installation; do
    pandoc "docs/user/$guide.md" --from=gfm --to=html5 --standalone --embed-resources \
        --metadata pagetitle="Auto KVPN Help" --metadata lang=en --css=docs/user/help.css \
        --resource-path=docs/user --lua-filter=scripts/help-links.lua --output="$destination/$guide.html"
done
