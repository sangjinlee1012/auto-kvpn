# Development and verification

This guide is for working on Auto KVPN: the tools of the project, how the tests are built and how a version is released. [Live checks](live-checks.md) lists what only the installed app on a real network can show. [Architecture](architecture.md) explains how the program is built, and the [requirements](requirements/index.md) say what it must do.

A development Mac needs the [installation requirements](installation.md#requirements). Everyday work uses three commands:

```sh
./scripts/test.sh                        # offline checks, about 10 s plus the help build
./scripts/create-signing-certificate.sh  # once per Mac
./scripts/build.sh                       # signed app and helper payload in build/
```

## Project tools

| Tool | Purpose | How to run | What it enforces |
| --- | --- | --- | --- |
| `scripts/test.sh` | The one offline check of a change. It never connects, reads real credentials or changes network settings. | `./scripts/test.sh` | Runs, in order: the docs check, the color check, the control check, the text check, the scrolling check, the Python tests, the Swift tests, a type check of the app with its entry point, `bash -n` on every script, and the help build. Exits non-zero at the first failure. |
| `scripts/check-docs.py` | Checks the documentation rules a program can judge. | `python3 scripts/check-docs.py` | The rules listed under [Documentation check](#documentation-check). |
| `scripts/check-colors.py` | Checks that every color of the app comes from its palette, `macos/App/Palette.swift`, whose roles the contrast test reads. | `python3 scripts/check-colors.py` | Fails on a fixed color in any Swift file under `macos/` outside the palette: a named hue such as `Color.green` or `.orange`, a color built from components, any `NSColor` value or `Color(nsColor:)`, and an opacity set by hand on `.primary` or `.secondary` ([STA-14](requirements/status.md)). The styles `.primary`, `.secondary` and `.tertiary` themselves are allowed, because they adapt. |
| `scripts/check-controls.py` | Checks that every button's size and style come from their one owner, `macos/App/Controls.swift`, whose two roles are the action (regular) and the inline action (small). | `python3 scripts/check-controls.py` | Fails, in any Swift file under `macos/` outside the owner, on `.controlSize(`, `.buttonStyle(` and `.menuStyle(`, and on a `.font(` in the modifier chain of a `Button` or `Menu` ([STA-15](requirements/status.md)). A font on a container is allowed, because the roles reset the font of the buttons inside. Strings and comments are skipped. |
| `scripts/check-text.py` | Checks that every text takes its font from its one owner, `macos/App/Typography.swift`, whose roles, such as `sentence` or `note`, are each built on a system text style with a fixed weight and digit style. | `python3 scripts/check-text.py` | Fails, in any Swift file under `macos/` outside the owner and `Controls.swift`, on `.font(` and `\.font`, `.fontWeight(`, `.bold(`, `.italic(`, `.fontDesign(`, `.fontWidth(`, `.monospacedDigit(`, `.monospaced(`, `Font.`, `.system(size:`, `.custom(` and `NSFont` ([STA-16](requirements/status.md)). `Controls.swift` is exempt, because its roles reset a button's font to its control size's. Strings and comments are skipped. |
| `scripts/check-scrolling.py` | Checks that every scrolling area comes from its one owner, `macos/App/Scrolling.swift`, whose `ScrollArea` keeps the content's trailing edge clear of the scroller. | `python3 scripts/check-scrolling.py` | Fails, in any Swift file under `macos/` outside the owner, on `ScrollView`, `List` and `Table` where a view is built, `ScrollViewReader` and `NSScrollView` ([STA-17](requirements/status.md)). Strings and comments are skipped. |
| `scripts/build.sh` | Builds the app, the command and the root helper from whole source folders, bundles the runtime, signs, and runs the packaged-runtime tests. It passes `-j` with the active core count, because `swiftc` otherwise runs its per-file jobs one at a time. | `./scripts/build.sh` | Before compiling, the first `python3` on `PATH`, which the app records to run the sign-in worker, is at least `minimum_python` (`tests/test_install.py`). The runtime starts under its sandbox profile, runs its network hook, and cannot read user configuration or start other programs (`tests/test_runtime.py`). |
| `scripts/check-release.sh` | Confirms that the checkout is exactly a release before a release build. Not run by `test.sh`, because an ordinary commit is not a release. | `./scripts/check-release.sh` on the tagged commit | HEAD is exactly on a tag `vX.Y.Z`, the top released heading of `CHANGELOG.md` names `X.Y.Z`, the Unreleased section is empty, and the working tree is clean. Each failure is named on its own line. |
| `scripts/bundle-runtime.py` | Copies OpenConnect and its whole chain of dynamic libraries into the helper payload and points their load paths at the private directory. Called by `build.sh`. | Through `build.sh` | Fails the build on an unknown relative dependency or two libraries with one name. |
| `scripts/build-help.sh` | Renders the user guides `docs/usage.md`, `docs/status-details.md` and `docs/installation.md` into offline HTML with Pandoc, using `docs/help.css` and `scripts/help-links.lua`, which keeps links between the guides working offline. | `./scripts/build-help.sh`, then `open build/help/usage.html` | The three guides render. |
| `scripts/generate-state-diagram.sh` | Writes the connection's state diagram into [the connection's states and controls](connection.md#state-diagram), generated from every state the machine reaches (`tests/StateDiagram.swift`). | `./scripts/generate-state-diagram.sh` after a change to the machine or what it shows | Nothing by itself. The reachable-states test, which `test.sh` runs, fails while the committed diagram differs from the generated one. |
| `scripts/render-views.sh` | Draws the app's real views to PNG files from fixed example values, for review of a visible change without running the app. A review tool, not a check: `test.sh` does not run it. | `./scripts/render-views.sh`, then open `build/views/` | Nothing. `swift test` builds its Swift part, `macos/RenderViews/`, so it keeps compiling as the views change. See [View pictures](#view-pictures). |
| `scripts/create-signing-certificate.sh` | Creates the **Auto KVPN Local Signing** identity in the login Keychain, so every build keeps one signature. | Once per Mac | None. |
| `scripts/install.sh` | Builds and installs as the normal user, with one administrator step that runs `install-system.sh`. Each of its four stages shows the percentage of operations done, each operation counting once, and a terminal also shows elapsed time. Redirected output and dumb terminals get plain milestone lines, and `NO_COLOR` turns color off. Each run replaces `build/install.log`. | `./scripts/install.sh` | An upgrade completes or restores the earlier installation ([INS-2](requirements/installation.md)). Its stages and failures are tested by `tests/test_install.py` with launchd substituted. |
| `scripts/install-system.sh` | The privileged part of installation: payload, launchd jobs, session hand-over, rollback. | Only through `install.sh` | As `install.sh`. |
| `scripts/uninstall.sh`, `scripts/uninstall-system.sh` | Disconnect and remove the app, the helper and their launchd jobs. The app runs the copy installed in the helper directory. | `./scripts/uninstall.sh` | Removal refuses to erase files while route cleanup is incomplete ([INS-5](requirements/installation.md)). |
| `.github/workflows/checks.yml` | Runs `scripts/test.sh` on a macOS runner without an account, a password or a signing key. | On GitHub, for every push to `main` and every pull request, or by hand from the Actions tab | As `scripts/test.sh`, except the packaged-runtime tests, which need a local build. |

Generated files and local evidence go under the ignored `build/`, and experiments under the ignored `_scratch/`, never in a commit. Never upload a personal signing identity to CI.

## Tests

Tests check behavior at its owner with stand-ins for everything outside the Mac's user session. None signs in to KAIST, reads Messages or the login Keychain, or changes routes.

- **Python** (`tests/test_*.py`, standard `unittest`) checks the sign-in worker, the gateway client and the Messages reader against synthetic gateway pages and Messages databases, and the installer with real temporary files and launchd substituted.
- **Swift** (`tests/*.swift`, Swift Testing) checks the app and the helper with the helper, the clock and network operations substituted. `tests/SimulatedKernel.swift` stands in for the kernel routing table, including an IPv6-only network with 464XLAT as a phone hotspot was observed, whose IPv6 table it models only by its default route, because the helper never changes it.
- **The connection machine** is checked twice. `tests/ConnectionMachineTests.swift` sends events to a machine and checks its next state and effects alone. `tests/ControllerTests.swift` runs the same machine through the controller against a fake helper and worker, for what also involves statistics and Activity. It checks the typed requests the fake helper received and the `Problem` shown, not sentences. `tests/DisplayTests.swift` builds the machine in each phase and checks what it shows: the state, the sentence, the fix, the deadline and exactly the enabled controls.
- **Reachable states.** `tests/StateExplorer.swift` explores every state the connection machine reaches from launch, and `tests/ReachableStatesTests.swift` checks each one: a way forward, one name per event, the end control by what is held and outstanding, sentences that name only offered controls, controls that act, and the Dock menu and Setup's footer agreeing with the panel ([STA-3](requirements/status.md)). It applies a declared, finite set of events: the person's controls as the runner lets them through, a reply to each request the machine waits for, the sign-in worker's messages, path checks, KAIST checks, the Keychain read that follows a read request, network changes, sleep and wake, and the timer at the machine's next deadline. Helper replies follow a small model of what the helper holds: a session after a start, at launch from an earlier run, and until a stop or KAIST's end of the session. States are told apart by an abstraction that keeps the phase with its step, the credential, the renewal, the helper's last status by kind, what the helper holds, whether the Mac is awake, and what the display shows, and ignores times, identifiers, the backoff count and the poll schedule. One machine stands for each abstract state, so a state reachable only through a hidden difference, such as the fifth retry's delay, is not seen, and nor is a helper that behaves outside the model. It finds about 15,000 states and 290,000 transitions in about 5 s on a 14-core Mac, exploring each level of states in parallel, so it takes longer on fewer cores.
- **Shared codes.** `tests/WorkerCodeTests.swift` runs Python to compare the worker's code sets (`GATEWAY_STEPS`, `REASONS`, `ERROR_KINDS`) with the app's types in both directions. The Python tests check that each module raises only codes from its set.
- **Keychain** tests substitute Security results, and create and delete one isolated keychain with synthetic credentials.
- **Real children, sockets and timers.** Some helper, sign-in and probe tests run real child processes, local sockets and the code's own timers, so their result must not depend on how fast or how loaded the machine is. The CI runner has three CPUs and runs every Swift test at once. Such a test waits for the event with `eventually` from `tests/Waiting.swift`, which suspends instead of holding one of the test runner's threads, and checks what happened afterwards. Its 30-second deadline only ends a hung test. A time bound is asserted only where the bound is the behavior, such as a command cut off at its timeout. The code's own deadlines and request handling run on a serial queue or a thread of their own, never on the shared global queues, because those wait while other busy threads fill every CPU. To run the Swift tests as on three CPUs, add a test that holds all but three of the runner's threads, such as `@Test(arguments: 0..<(ProcessInfo.processInfo.activeProcessorCount - 3)) func occupy(slot: Int) { Thread.sleep(forTimeInterval: 25) }`, and remove it afterwards.

A test that checks a requirement names it, so that the requirement page can link the test file and the docs check can confirm the link:

```swift
/// Checks SGN-3.
@Test func ...
```

```python
def test_...(self):
    """Checks SGN-3. ..."""
```

The tests cover each category of the [failure and recovery model](recovery.md) at its owning boundary: synthetic HTTPS pages and Messages databases, isolated Keychain storage, controller state transitions, real private child processes, substituted routing and DNS effects, SQLite persistence, installer file transactions and native view interactions. Failure tests assert the preserved state and the next operation, not merely the displayed message. The packaged-runtime tests, run by `build.sh`, also start the copied OpenConnect under the real sandbox and check its fixed network-hook launch path, but they do not show privileged routing on a live VPN.

Offline tests show that the transitions and invariants hold against stand-ins. They do not show that the installed gateway, root service or macOS permissions behave the same. The [live checks](#live-checks) cover that: requested renewals and renewals at expiry, sleep and network moves, upgrades and removal.

## View pictures

`./scripts/render-views.sh` builds `macos/RenderViews/RenderViews.swift` with the tests' build folder and writes two PNGs per view to `build/views/`, one in the light appearance ending in `-light.png` and one in the dark ending in `-dark.png`, each on the window's background. Each view is the app's own SwiftUI view, fed with fixed values built in that file, such as a machine in one phase or an Activity record in a temporary database. Nothing starts the helper, a sign-in, a network request or a timer, and the preferences are a private suite, so the developer's own settings are neither read nor written.

Each picture has the size the app gives the view: its content's own size, within the smallest display the windows are laid out for, 800 points of visible height (`ScreenRoom.smallestVisibleHeight`). Scroll bars are drawn as with **Show scroll bars: Always**, set for the render process alone, because an overlay scroller is never drawn offscreen. So a picture of a scrolling view shows where its scroller sits beside the content.

| Picture | Shows |
| --- | --- |
| `status-off-*.png` | The panel when no connection is requested, with **Connect** |
| `status-setup-required-*.png` | Setup required for a missing account: no action row, and the fix in the readiness line |
| `status-disconnecting-*.png` | A stop the helper has not confirmed, headed **Disconnecting…**, with **Connect** |
| `status-connecting-*.png` | Connecting during a sign-in before its SMS request, with **Stop Trying** alone at the right of the action row |
| `status-waiting-*.png` | Waiting while the internet does not answer, with **Open Network Settings…**, **Retry Now** and **Stop Trying** |
| `status-code-wait-*.png` | Connecting in the first 20 s of the SMS code wait, with **Enter Verification Code…**, the deadline and **Cancel Sign-in** |
| `status-waiting-for-sms-code-*.png` | **Waiting for the SMS code** in amber when the KVPN text is late, with **Enter Verification Code…**, the deadline and **Cancel Sign-in** |
| `status-helper-stopped-*.png` | **Helper stopped** in amber, with **Restart Helper…** and **Retry Now** and no end control |
| `status-reinstall-needed-*.png` | **Reinstall needed** in red, with the install command, **Open Installation Help** and **Retry Now** |
| `status-connected-full-routes-*.png` | Connected with full routing: the traffic line for all internet traffic |
| `status-action-required-widest-row-*.png` | The widest action row, **Open Full Disk Access Settings…** and **Enter Verification Code…** beside **Cancel Sign-in**, continued on a second line |
| `status-replace-session-*.png` | A session confirmation, with **Replace Other Session** and **Keep Other Session** |
| `status-renewing-*.png` | Renewing during a renewal's sign-in |
| `status-connected-readiness-problem-*.png` | Connected with one readiness problem and its fix in the readiness line |
| `status-connected-history-*.png` | Connected and ready, with **Renew Session…** and **Disconnect**, an hour of history, a recovery and event ticks |
| `status-connected-keychain-*.png` | Connected after a reinstall lost Keychain access: the amber line that names the renewal it stops, **Allow Keychain Access…** in the action row, and the readiness line without a second button |
| `status-paused-*.png` | A sign-in paused after its SMS request, with **Request New Code** and **Stop Trying** |
| `status-needs-keychain-*.png` | Waiting for Keychain permission, with **Allow Keychain Access…** and no **Retry Now** |
| `status-connected-history-selected-*.png` | The same panel, same size, with a merged mark selected |
| `status-performance-scrolling-*.png` | The same status with **Performance** open, taller than the smallest display leaves, so the panel scrolls with its scroller in the panel's margin beside the readings |
| `window-connected-history-720-*.png` | The same status in the window at 720 points and its content's height, with the wider history bar |
| `performance-comparison-failed-*.png` | **Performance** after a comparison whose tunnel side gave no answer, with the reason named |
| `history-selection-*.png` | The history bar with a selected time on a recovery, its events, and **Clear Selection** |
| `history-hover-*.png` | The history bar with the pointer on the renewal's tick: the tick highlighted, the state there and its events under the bar |
| `history-events-folded-*.png`, `history-events-all-*.png` | A selected mark of six events: two listed with **Show all 6 events**, and all six with **Show fewer** |
| `history-hover-merged-*.png` | The pointer on a merged mark while the recovery is selected: the lines preview the mark, not the selection |
| `settings-setup-*.png`, `settings-general-*.png`, `settings-account-*.png`, `settings-activity-*.png` | Each tab at the height the window takes for it: Setup with mixed readiness states and its inline item actions, General with **Show Auto KVPN in** and **Appearance**, Account with a saved account, and Activity at its stated height with twenty saved entries, whose list scrolls with its scroller beside the entries |
| `settings-setup-typed-*.png` | Setup with **Automatic SMS** off: its two checks, **Messages access** and **SMS code delivery**, are not shown |
| `settings-account-change-*.png` | Account after **Change Account or Password…**: the form under **Change the account or password**, with **Cancel** and **Save** |
| `settings-account-keychain-*.png` | Account when the saved password needs permission: **Allow Keychain Access…** leads, and **Change Account or Password…** follows |
| `settings-account-allowed-*.png` | Account after **Allow Keychain Access…**, one picture per outcome (`lasting`, `this-run-only`, `not-saved`, `denied`, `cancelled`, `missing`, `failed`), with its one sentence |
| `menu-bar-shields-*.png` | The menu bar shield of every state, in color and monochrome, as a light or a dark menu bar draws it |
| `dock-*.png` | The Dock icon's state badge in color and monochrome, which looks the same in both appearances |

The views are drawn in an offscreen `NSHostingView` with `cacheDisplay`, because SwiftUI's `ImageRenderer` draws no AppKit-backed controls, such as buttons and tab views. An offscreen window is never key, so prominent buttons draw gray, and the dark pictures' Settings tab bar draws blank. The pictures are evidence for review. They do not show that the installed app runs.

## Documentation check

`scripts/check-docs.py` fails on each of these, with the reason it exists:

- **A requirement page without the table `| Number | Requirement | Checked by |`**, so that every page reads the same and the check can read its rows.
- **A malformed, duplicated or wrongly coded requirement number**, because a number names one requirement forever.
- **A requirement with an empty Checked by**, because every requirement says what shows it holds, or that nothing does yet.
- **A Checked-by link to a test file in which no test names the requirement, or a test that names a requirement whose row does not link its file**, so that the page and the tests agree in both directions.
- **A `/// Checks` line not directly above its `@Test`**, so that the tag belongs to one test.
- **A date or history word in a requirement page** (`today`, `earlier version`, `used to`, `no longer`, `the owner said`, `this replaced`), because requirement pages state the current set. Code spans are skipped, since they quote formats.
- **A relative link to a missing file or heading** in any page under `docs/` or the README, because a broken link strands the reader.
- **A test function name in a page**, because the name changes with the test. Pages link the test file.
- **A page under `docs/` not linked from the README, or a requirement page missing from the index**, because a page nobody can reach is not read. `docs/README.md` is exempt, because it is the folder's own guide, found by opening the folder.
- **A root folder without `README.md`**, for every top-level folder with tracked files except hidden ones, so that a reader opening a folder learns what it holds and where to start. Hidden folders hold tool configuration, and GitHub would show a `.github/README.md` in place of the repository's README. The links in these READMEs are checked like the pages'.
- **A tracked file at the repository root other than `.gitignore`, `AGENTS.md`, `CHANGELOG.md`, `LICENSE`, `Package.swift` and `README.md`**, because the root is the project's front page, and source and scripts belong in a folder named for what they are.
- **An installation guide whose Python minimum differs from `minimum_python` in `scripts/build.sh`**, the number the build checks before it compiles, so that the guide asks for the interpreter the build accepts.
- **A page over 4,000 words**, about 20 minutes of reading, because a longer page should be split by subject.

Whether a page explains the system for its reader, rather than recording history or restating code, is judged in review.

The [user guides](usage.md) are written for people using the app, and this page and [architecture](architecture.md) for developers. The README is the entry point and lists every page. `CHANGELOG.md` holds the history of releases, so the pages do not.

## Versions and formats

- The git tag `vX.Y.Z` is the product version, and no file in the repository holds it. `product_version` in `scripts/build.sh` derives it with `git describe --tags --match 'v[0-9]*'`. A build exactly on a tag is `X.Y.Z`. Any other build carries semantic-versioning build metadata, `X.Y.Z+N.gHASH`, the `N` commits after the last tag and the abbreviated commit, such as `1.0.0+42.g56852a9`, and `.dirty` when the working tree has uncommitted changes, an untracked file included, since the build compiles whole source folders. A copy without git history, or a clone without tags, fails to build and says to build from a clone or to run `git fetch --tags`.
- The build writes the version into the app's and the helper's `Info.plist` as `CFBundleShortVersionString`, which About, `auto-kvpn --version` and `auto-kvpn status --json` report, and the source commit as `AutoKVPNCommit`. `CFBundleVersion` holds only `X.Y.Z`, because macOS requires it to be period-separated integers. The app and the helper of one build have equal versions, and those of two builds differ, so Setup and the installer notice a helper from another build. Local builds depend on this Mac's compiler, Homebrew libraries and certificate snapshot, so a tag selects source, not a byte-identical binary.
- Every format that outlives one run has its version in one place, `FormatVersions` in `macos/Shared/FormatVersions.swift`: the helper protocol, account preferences, the Activity database and the `status --json` report (`StatusReport`). The helper protocol, account preferences and the report have `major.minor` versions. The minor number grows when optional fields are added, and the major number for any other change. The app, the helper and the test fakes share its types, so a renamed field fails to compile.
- The Activity database has an integer version. Every format change needs migration of supported older data, tests for malformed and future data, and upgrade notes. Damaged preferences are never silently replaced, and an unknown format is never overwritten.
- Patch versions are compatible fixes, minor versions compatible additions, and major versions breaking changes to supported behavior, such as the `auto-kvpn` command, its JSON report and the saved formats.
- Each change adds its line under Unreleased in `CHANGELOG.md` in the same commit.

## Releasing

A release is a commit with an annotated tag `vX.Y.Z`. The tag is the version, so nothing else is edited to set it.

1. Move the lines under **Unreleased** in `CHANGELOG.md` to a new heading `## X.Y.Z — YYYY-MM-DD` and leave **Unreleased** empty. Update the user guides in the same commit.
2. Run `./scripts/test.sh` and `./scripts/build.sh` on that commit, and inspect changed interface interactions.
3. Tag it: `git tag -a vX.Y.Z -m "Auto KVPN X.Y.Z"`.
4. Run `./scripts/check-release.sh`. It fails unless HEAD is exactly on the tag, the changelog heading names the same version, Unreleased is empty and the working tree is clean.
5. Build from the tag with `./scripts/build.sh`, so that About and `auto-kvpn --version` show exactly `X.Y.Z`.
6. Push the commit and the tag, and publish a GitHub release for the tag. Its notes give the changelog section, the checks run on the tagged commit, and each [live check](live-checks.md) as passed or still open. Never move a published tag or attach a locally signed binary as a general download.

A stable release is the maintainer's declaration that the version is ready for use. Its notes say honestly which live checks are still open, so a user can tell what was observed on a real network from what was only tested offline.

To update dependencies, read the OpenConnect release notes and the Homebrew packages being copied, rebuild, run the packaged-runtime tests, then install and repeat the live checks. After a macOS upgrade, recheck `sandbox-exec` and the system roots. Keep the installed Python interpreter, or reinstall to record its new path. Build with every available Swift toolchain when qualifying portability, and report which were used.

## Live checks

What only the installed app on a real network can show is on its own page, [Live checks](live-checks.md). Each release's notes say which of them passed.

## References

- [OpenConnect manual](https://www.infradead.org/openconnect/manual.html): transport, signals and reconnect options.
- [OpenConnect network script](https://www.infradead.org/openconnect/vpnc-script.html): the split between transport and routes and DNS.
- [OpenConnect shutdown](https://gitlab.com/openconnect/openconnect/-/blob/v9.21/tun.c): the disconnect hook runs while the old tunnel closes.
- [Apple route(8) source](https://github.com/apple-oss-distributions/network_cmds/blob/main/route.tproj/route.c): why route state is checked rather than the command's exit status.
- [Apple launchd jobs](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html): background service lifetime.
- [Apple timers](https://developer.apple.com/documentation/foundation/timer): run-loop modes decide when timers fire.
- [Apple popovers](https://developer.apple.com/documentation/appkit/nspopover): the status panel's presentation.
- [Apple network reachability](https://developer.apple.com/documentation/systemconfiguration/scnetworkreachability-g7d): observations versus real connection attempts.
- [Apple file-based Keychain interaction](https://developer.apple.com/documentation/security/seckeychainsetuserinteractionallowed(_:)): suppressing dialogs during unattended reads.
- [Apple Keychain access control lists](https://developer.apple.com/documentation/security/access-control-lists): a denied read does not mean the item is missing.
- [p11-kit configuration](https://p11-glue.github.io/p11-glue/p11-kit/manual/pkcs11-conf.html): why copied load paths alone do not stop optional module loading.
- [AWS timeouts, retries and backoff](https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/): capped retries and uncertainty after a timeout.
- [Pandoc manual](https://pandoc.org/MANUAL.html): offline guides from Markdown.
