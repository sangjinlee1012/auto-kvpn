#!/bin/bash
# Render the same Markdown guides GitHub displays into self-contained offline HTML.
set -euo pipefail
cd "$(dirname "$0")/.."
destination=${1:-build/help}
command -v pandoc >/dev/null || { echo 'Install Pandoc to build the offline help: brew install pandoc' >&2; exit 1; }
mkdir -p "$destination"
for guide in usage status-details installation; do
    pandoc "docs/$guide.md" --from=gfm --to=html5 --standalone --embed-resources \
        --metadata pagetitle="Auto KVPN Help" --metadata lang=en --css=docs/help.css \
        --lua-filter=scripts/help-links.lua --output="$destination/$guide.html"
done
