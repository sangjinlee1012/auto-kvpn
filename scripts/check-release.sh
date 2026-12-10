#!/bin/bash
# Release check: fails unless the checkout is exactly a release, so that a published build's version, tag and
# changelog name one and the same source, and so that the compatibility page tells users what the release was
# tested on. A release is HEAD exactly on a tag vX.Y.Z, the top released heading of CHANGELOG.md being exactly
# "## X.Y.Z — YYYY-MM-DD" for that version, an empty Unreleased section, docs/user/compatibility.md updated for
# that version, and a clean working tree. Each failure is named on its own line.
#
# Usage: ./scripts/check-release.sh on the tagged commit, before building a release. scripts/test.sh does not run
# it, because an ordinary commit is not a release.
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

# The top heading that starts with a version, skipping "## Unreleased". Its whole line is checked apart from its
# version, so a heading in another form is named as such rather than skipped for an older one.
heading=$(awk '/^## [0-9]+\.[0-9]+\.[0-9]+( |$)/ { print; exit }' CHANGELOG.md)
released=$(awk '{ print $2 }' <<<"$heading")
if [[ -n $version && $released != "$version" ]]; then
    fail "the top released heading of CHANGELOG.md is ${released:-missing}, not $version."
fi
form='^## [0-9]+\.[0-9]+\.[0-9]+ — [0-9]{4}-[0-9]{2}-[0-9]{2}$'
if [[ -n $heading && ! $heading =~ $form ]]; then
    fail "the top released heading of CHANGELOG.md is \"$heading\", not of the form \"## X.Y.Z — YYYY-MM-DD\"."
fi

# Any line other than blank ones between "## Unreleased" and the next heading is an unreleased change.
unreleased=$(awk '/^## / { inside = ($0 == "## Unreleased"); next } inside && NF' CHANGELOG.md)
if [[ -n $unreleased ]]; then
    fail 'the Unreleased section of CHANGELOG.md is not empty. Move its lines under the release heading.'
fi

# The compatibility page says what this release was tested on. Its "Last updated for release" line names the
# release, so a release whose page was not reviewed cannot be tagged.
if [[ -n $version ]] && ! grep -qsxF "Last updated for release **$version**." docs/user/compatibility.md; then
    fail "docs/user/compatibility.md is not updated for $version. Review its tables and set \"Last updated for release **$version**.\""
fi

if [[ -n $(git status --porcelain) ]]; then
    fail 'the working tree has uncommitted or untracked changes. Commit or remove them.'
fi

if ((failures > 0)); then exit 1; fi
printf 'Release %s: tag, changelog, compatibility page and working tree agree.\n' "$version"
