# Releasing

How a version is numbered and released, how stored formats are versioned, and how dependencies are updated. The [development guide](development.md) covers everyday work.

## Versions and formats

- The git tag `vX.Y.Z` is the product version, and no file in the repository holds it. `product_version` in `scripts/build.sh` derives it with `git describe --tags --match 'v[0-9]*'`. A build exactly on a tag is `X.Y.Z`. Any other build carries semantic-versioning build metadata, `X.Y.Z+N.gHASH`, the `N` commits after the last tag and the abbreviated commit, such as `1.0.0+42.g56852a9`, and `.dirty` when the working tree has uncommitted changes, an untracked file included, since the build compiles whole source folders. A copy without git history, or a clone without tags, fails to build and says to build from a clone or to run `git fetch --tags`.
- The build writes the version into the app's and the helper's `Info.plist` as `CFBundleShortVersionString`, which About, `auto-kvpn --version` and `auto-kvpn status --json` report, and the source commit as `AutoKVPNCommit`. `CFBundleVersion` holds only `X.Y.Z`, because macOS requires it to be period-separated integers. The app and the helper of one build have equal versions, and those of two builds differ, so Setup and the installer notice a helper from another build. Local builds depend on this Mac's compiler, Homebrew libraries and certificate snapshot, so a tag selects source, not a byte-identical binary.
- Every format that outlives one run has its version in one place, `FormatVersions` in `macos/Shared/FormatVersions.swift`: the helper protocol, account preferences, the Activity database and the `status --json` report (`StatusReport`). The helper protocol, account preferences and the report have `major.minor` versions. The minor number grows when optional fields are added, and the major number for any other change. The app, the helper and the test fakes share its types, so a renamed field fails to compile.
- The Activity database has an integer version. Every format change needs migration of supported older data, tests for malformed and future data, and upgrade notes. Damaged preferences are never silently replaced, and an unknown format is never overwritten.
- Patch versions are compatible fixes, minor versions compatible additions, and major versions breaking changes to supported behavior, such as the `auto-kvpn` command, its JSON report and the saved formats.
- Each change adds its line under Unreleased in `CHANGELOG.md` in the same commit.

## Releasing

A release is a commit with an annotated tag `vX.Y.Z`. The tag is the version, so nothing else is edited to set it.

1. Run `./scripts/render-views.sh --docs`, so the user guide's pictures in `docs/user/images/` show this release's views, and commit them with the release.
2. Move the lines under **Unreleased** in `CHANGELOG.md` to a new heading `## X.Y.Z — YYYY-MM-DD` and leave **Unreleased** empty. Update the user guides in the same commit, and review the [compatibility page](../user/compatibility.md): the versions tested, how and when, and its line `Last updated for release **X.Y.Z**.`
3. Run `./scripts/test.sh` and `./scripts/build.sh` on that commit, and inspect changed interface interactions.
4. Tag it: `git tag -a vX.Y.Z -m "Auto KVPN X.Y.Z"`.
5. Run `./scripts/check-release.sh`. It fails unless HEAD is exactly on the tag, the changelog heading names the same version, Unreleased is empty, the compatibility page names the version and the working tree is clean.
6. Build from the tag with `./scripts/build.sh`, so that About and `auto-kvpn --version` show exactly `X.Y.Z`.
7. Push the commit and the tag, and publish a GitHub release for the tag. Its notes give the changelog section, the checks run on the tagged commit, and each [live check](live-checks.md) as passed or still open. Never move a published tag or attach a locally signed binary as a general download.

A stable release is the maintainer's declaration that the version is ready for use. Its notes say honestly which live checks are still open, so a user can tell what was observed on a real network from what was only tested offline.

## Keeping the support statement true

The [compatibility page](../user/compatibility.md) is the one place that says what Auto KVPN is tested on. Between releases it ages visibly rather than claiming more:

- **Each release** updates it, and `scripts/check-release.sh` refuses a release that did not.
- **When sign-in is seen working** during normal use after a KAIST change or a long gap, the KAIST row's date is updated in an ordinary commit.
- **Every week** the [Checks workflow](../../.github/workflows/checks.yml) runs the offline checks on `macos-15` and on `macos-latest`, so a change of GitHub's macOS, Swift or Python shows without a push. GitHub turns scheduled workflows off after 60 days without activity in the repository, and its Actions tab then offers to turn them on again.
- **Dependabot** proposes updates to the pinned GitHub Actions ([`.github/dependabot.yml`](../../.github/dependabot.yml)).
- **When the maintainer moves to a new macOS**, the live checks are repeated on it and the macOS row changes.

## Updating dependencies

To update dependencies, read the OpenConnect release notes and the Homebrew packages being copied, rebuild, run the packaged-runtime tests, then install and repeat the live checks. After a macOS upgrade, recheck `sandbox-exec` and the system roots. Keep the installed Python interpreter, or reinstall to record its new path. Build with every available Swift toolchain when qualifying portability, and report which were used.
