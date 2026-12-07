#!/bin/bash
# Release check: fails unless the checkout is exactly a release, so that a published build's version, tag and
# changelog name one and the same source. A release is HEAD exactly on a tag vX.Y.Z, the top released heading of
# CHANGELOG.md naming X.Y.Z, an empty Unreleased section, and a clean working tree. Run it before building a
# release. scripts/test.sh does not run it, because an ordinary commit is not a release.
set -euo pipefail
cd "$(dirname "$0")/.."

failures=0
fail() {
    printf 'Not a release: %s\n' "$1" >&2
    failures=$((failures + 1))
}

tag=$(git describe --tags --exact-match --match 'v[0-9]*' HEAD 2>/dev/null || true)
if [[ ! $tag =~ ^v([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
    fail "HEAD $(git rev-parse --short HEAD) carries no tag vX.Y.Z. Tag the release commit with git tag -a vX.Y.Z."
    version=''
else
    version=${BASH_REMATCH[1]}
fi

# The top "## X.Y.Z — date" heading, skipping "## Unreleased".
released=$(awk '/^## [0-9]+\.[0-9]+\.[0-9]+( |$)/ { print $2; exit }' CHANGELOG.md)
if [[ -n $version && $released != "$version" ]]; then
    fail "the top released heading of CHANGELOG.md is ${released:-missing}, not $version."
fi

# Any line other than blank ones between "## Unreleased" and the next heading is an unreleased change.
unreleased=$(awk '/^## / { inside = ($0 == "## Unreleased"); next } inside && NF' CHANGELOG.md)
if [[ -n $unreleased ]]; then
    fail 'the Unreleased section of CHANGELOG.md is not empty. Move its lines under the release heading.'
fi

if [[ -n $(git status --porcelain) ]]; then
    fail 'the working tree has uncommitted or untracked changes. Commit or remove them.'
fi

if ((failures > 0)); then exit 1; fi
printf 'Release %s: tag, changelog and working tree agree.\n' "$version"
