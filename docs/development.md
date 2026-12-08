# Development and verification

This guide is for working on Auto KVPN: the tools of the project, how the tests are built, how a version is released, and the live checks that only the installed app on a real network can pass. [Architecture](architecture.md) explains how the program is built, and the [requirements](requirements/index.md) say what it must do.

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
| `scripts/build.sh` | Builds the app, the command and the root helper from whole source folders, bundles the runtime, signs, and runs the packaged-runtime tests. It passes `-j` with the active core count, because `swiftc` otherwise runs its per-file jobs one at a time. | `./scripts/build.sh` | The runtime starts under its sandbox profile, runs its network hook, and cannot read user configuration or start other programs (`tests/test_runtime.py`). |
| `scripts/check-release.sh` | Confirms that the checkout is exactly a release before a release build. Not run by `test.sh`, because an ordinary commit is not a release. | `./scripts/check-release.sh` on the tagged commit | HEAD is exactly on a tag `vX.Y.Z`, the top released heading of `CHANGELOG.md` names `X.Y.Z`, the Unreleased section is empty, and the working tree is clean. Each failure is named on its own line. |
| `scripts/bundle-runtime.py` | Copies OpenConnect and its whole chain of dynamic libraries into the helper payload and points their load paths at the private directory. Called by `build.sh`. | Through `build.sh` | Fails the build on an unknown relative dependency or two libraries with one name. |
| `scripts/build-help.sh` | Renders the user guides `docs/usage.md`, `docs/status-details.md` and `docs/installation.md` into offline HTML with Pandoc, using `docs/help.css` and `scripts/help-links.lua`, which keeps links between the guides working offline. | `./scripts/build-help.sh`, then `open build/help/usage.html` | The three guides render. |
| `scripts/render-views.sh` | Draws the app's real views to PNG files from fixed example values, for review of a visible change without running the app. A review tool, not a check: `test.sh` does not run it. | `./scripts/render-views.sh`, then open `build/views/` | Nothing. `swift test` builds its Swift part, `macos/RenderViews/`, so it keeps compiling as the views change. See [View pictures](#view-pictures). |
| `scripts/create-signing-certificate.sh` | Creates the **Auto KVPN Local Signing** identity in the login Keychain, so every build keeps one signature. | Once per Mac | None. |
| `scripts/install.sh` | Builds and installs as the normal user, with one administrator step that runs `install-system.sh`. | `./scripts/install.sh` | An upgrade completes or restores the earlier installation ([INS-2](requirements/installation.md)). Its stages and failures are tested by `tests/test_install.py` with launchd substituted. |
| `scripts/install-system.sh` | The privileged part of installation: payload, launchd jobs, session hand-over, rollback. | Only through `install.sh` | As `install.sh`. |
| `scripts/uninstall.sh`, `scripts/uninstall-system.sh` | Disconnect and remove the app, the helper and their launchd jobs. The app runs the copy installed in the helper directory. | `./scripts/uninstall.sh` | Removal refuses to erase files while route cleanup is incomplete ([INS-5](requirements/installation.md)). |
| `.github/workflows/checks.yml` | Runs `scripts/test.sh` on a macOS runner without an account, a password or a signing key. | Manual dispatch on GitHub | As `scripts/test.sh`, except the packaged-runtime tests, which need a local build. |

Generated files and local evidence go under the ignored `build/`, and experiments under the ignored `_scratch/`, never in a commit. Never upload a personal signing identity to CI.

## Tests

Tests check behavior at its owner with stand-ins for everything outside the Mac's user session. None signs in to KAIST, reads Messages or the login Keychain, or changes routes.

- **Python** (`tests/test_*.py`, standard `unittest`) checks the sign-in worker, the gateway client and the Messages reader against synthetic gateway pages and Messages databases, and the installer with real temporary files and launchd substituted.
- **Swift** (`tests/*.swift`, Swift Testing) checks the app and the helper with the helper, the clock and network operations substituted. `tests/SimulatedKernel.swift` stands in for the kernel routing table.
- **The connection machine** is checked twice. `tests/ConnectionMachineTests.swift` sends events to a machine and checks its next state and effects alone. `tests/ControllerTests.swift` runs the same machine through the controller against a fake helper and worker, for what also involves statistics and Activity. It checks the typed requests the fake helper received and the `Problem` shown, not sentences. `tests/DisplayTests.swift` builds the machine in each phase and checks what it shows: the state, the sentence, the fix, the deadline and exactly the enabled controls.
- **Shared codes.** `tests/WorkerCodeTests.swift` runs Python to compare the worker's code sets (`GATEWAY_STEPS`, `REASONS`, `ERROR_KINDS`) with the app's types in both directions. The Python tests check that each module raises only codes from its set.
- **Keychain** tests substitute Security results, and create and delete one isolated keychain with synthetic credentials.

A test that checks a requirement names it, so that the requirement page can link the test file and the docs check can confirm the link:

```swift
/// Checks SGN-3.
@Test func ...
```

```python
def test_...(self):
    """Checks SGN-3. ..."""
```

Offline tests show that the transitions and invariants hold against stand-ins. They do not show that the installed gateway, root service or macOS permissions behave the same. The [live checks](#live-checks) cover that.

## View pictures

`./scripts/render-views.sh` builds `macos/RenderViews/RenderViews.swift` with the tests' build folder and writes two PNGs per view to `build/views/`, one in the light appearance ending in `-light.png` and one in the dark ending in `-dark.png`, each on the window's background. Each view is the app's own SwiftUI view, fed with fixed values built in that file, such as a machine in one phase or an Activity record in a temporary database. Nothing starts the helper, a sign-in, a network request or a timer, and the preferences are a private suite, so the owner's settings are neither read nor written.

Each picture has the size the app gives the view: its content's own size, within the smallest display the windows are laid out for, 800 points of visible height (`ScreenRoom.smallestVisibleHeight`). Scroll bars are drawn as with **Show scroll bars: Always**, set for the render process alone, because an overlay scroller is never drawn offscreen. So a picture of a scrolling view shows where its scroller sits beside the content.

| Picture | Shows |
| --- | --- |
| `status-off-*.png` | The panel when no connection is requested, with **Connect** |
| `status-setup-required-*.png` | Setup required for a missing account: no action row, and the fix in the readiness line |
| `status-connecting-*.png` | Connecting during a sign-in, with **Disconnect** alone at the right of the action row |
| `status-waiting-*.png` | Waiting while the internet does not answer, with **Open Network Settings…**, **Retry Now** and **Disconnect** |
| `status-action-required-late-text-*.png` | Action required when the KVPN text is late, with **Enter Verification Code…** and the deadline |
| `status-action-required-widest-row-*.png` | The widest action row, **Open Full Disk Access Settings…** and **Enter Verification Code…** beside **Disconnect**, continued on a second line |
| `status-replace-session-*.png` | A session confirmation, with **Replace Other Session** and **Disconnect** |
| `status-renewing-*.png` | Renewing during a renewal's sign-in |
| `status-connected-readiness-problem-*.png` | Connected with one readiness problem and its fix in the readiness line |
| `status-connected-history-*.png` | Connected and ready, with **Renew Session…** and **Disconnect**, an hour of history, a recovery and event ticks |
| `status-connected-history-selected-*.png` | The same panel, same size, with a merged mark selected |
| `status-performance-scrolling-*.png` | The same status with **Performance** open, taller than the smallest display leaves, so the panel scrolls with its scroller in the panel's margin beside the readings |
| `window-connected-history-720-*.png` | The same status in the window at 720 points and its content's height, with the wider history bar |
| `history-selection-*.png` | The history bar with a selected time on a recovery, its events, and **Clear Selection** |
| `history-hover-*.png` | The history bar with the pointer on the renewal's tick: the tick highlighted and its events in the selection line |
| `settings-setup-*.png`, `settings-general-*.png`, `settings-account-*.png`, `settings-activity-*.png` | Each tab at the height the window takes for it: Setup with mixed readiness states and its inline item actions, General with **Show Auto KVPN in** and **Appearance**, Account with a saved account, and Activity at its stated height with twenty saved entries, whose list scrolls with its scroller beside the entries |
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
- **A page over 4,000 words**, about 20 minutes of reading, because a longer page should be split by subject.

Whether a page explains the system for its reader, rather than recording history or restating code, is judged in review.

The [user guides](usage.md) are written for people using the app, and this page and [architecture](architecture.md) for developers. The README is the entry point and lists every page. `CHANGELOG.md` holds the history of releases, so the pages do not.

## Versions and formats

- The git tag `vX.Y.Z` is the product version, and no file in the repository holds it. `product_version` in `scripts/build.sh` derives it with `git describe --tags --match 'v[0-9]*'`. A build exactly on a tag is `X.Y.Z`. Any other build carries semantic-versioning build metadata, `X.Y.Z+N.gHASH`, the `N` commits after the last tag and the abbreviated commit, such as `0.3.17+42.g56852a9`, and `.dirty` when the working tree has uncommitted changes, an untracked file included, since the build compiles whole source folders. A copy without git history, or a clone without tags, fails to build and says to build from a clone or to run `git fetch --tags`.
- The build writes the version into the app's and the helper's `Info.plist` as `CFBundleShortVersionString`, which About, `auto-kvpn --version` and `auto-kvpn status --json` report, and the source commit as `AutoKVPNCommit`. `CFBundleVersion` holds only `X.Y.Z`, because macOS requires it to be period-separated integers. The app and the helper of one build have equal versions, and those of two builds differ, so Setup and the installer notice a helper from another build. Local builds depend on this Mac's compiler, Homebrew libraries and certificate snapshot, so a tag selects source, not a byte-identical binary.
- Every format that outlives one run has its version in one place, `FormatVersions` in `macos/Shared/FormatVersions.swift`: the helper protocol, account preferences, the Activity database and the `status --json` report (`StatusReport`). The helper protocol, account preferences and the report have `major.minor` versions. The minor number grows when optional fields are added, and the major number for any other change. The app, the helper and the test fakes share its types, so a renamed field fails to compile.
- The Activity database has an integer version. Every format change needs migration of supported older data, tests for malformed and future data, and upgrade notes. Damaged preferences are never silently replaced, and an unknown format is never overwritten.
- Before 1.0.0, interfaces can change with release notes. After 1.0.0, patch versions are compatible fixes, minor versions compatible additions, and major versions breaking changes to supported behavior.
- Each change adds its line under Unreleased in `CHANGELOG.md` in the same commit.

## Releasing

A release is a commit with an annotated tag `vX.Y.Z`. The tag is the version, so nothing else is edited to set it.

1. Move the lines under **Unreleased** in `CHANGELOG.md` to a new heading `## X.Y.Z — YYYY-MM-DD (installation candidate)` and leave **Unreleased** empty. Update the user guides in the same commit.
2. Run `./scripts/test.sh` and `./scripts/build.sh` on that commit, and inspect changed interface interactions.
3. Tag it: `git tag -a vX.Y.Z -m "Auto KVPN X.Y.Z installation candidate"`.
4. Run `./scripts/check-release.sh`. It fails unless HEAD is exactly on the tag, the changelog heading names the same version, Unreleased is empty and the working tree is clean.
5. Build from the tag with `./scripts/build.sh`, so that About and `auto-kvpn --version` show exactly `X.Y.Z`.
6. Push the commit and the tag, and publish a GitHub pre-release that lists the checks actually run and the live checks still open. Never move a published tag or attach a locally signed binary as a general download.

A stable release needs every [live check](#live-checks) recorded on the installed build.

To update dependencies, read the OpenConnect release notes and the Homebrew packages being copied, rebuild, run the packaged-runtime tests, then install and repeat the live checks. After a macOS upgrade, recheck `sandbox-exec` and the system roots. Keep the installed Python interpreter, or reinstall to record its new path. Build with every available Swift toolchain when qualifying portability, and report which were used.

## Live checks

These need the installed app, the KAIST gateway and a person, so no offline run can pass them. Each records its actual result. An offline build or test suite never counts as one of them.

### Install and upgrade

Start from a clean installation. Setup opens with its readiness list, and **Save** in Account returns to a visible **Connect**. After each later installation Setup opens again, also when every item is ready. Upgrade and reinstall with the saved connection both on and off. With it on and connected, a reinstall of 0.3.17 or later reconnects without an SMS code, Activity records no logout, and `/var/run/auto-kvpn-helper/session.json` is gone afterwards. If the panel then asks for Keychain access, the tunnel keeps working while it asks. Installation complete and its next action appear once, and a normal login shows only the shield. No password, cookie or code appears in status, Activity, process arguments, the transport log or saved state, apart from the root-only hand-over file while the helper is replaced.

### SMS codes

Sign in with Full Disk Access (automatic codes), without it (typed codes), and with **Automatic SMS** off, which asks for the code at once and shows three Setup items Off by choice. Leave a requested text undelivered to this Mac until the deadline, for example with Text Message Forwarding off, and confirm that **SMS code delivery** turns red with both causes named and turns ready again after the next text arrives. Cancel and stop during every sign-in stage, and confirm that a late reply cannot restart a stopped connection. Record, from Activity, when each code arrived and when it was accepted or rejected, to measure how long a code stays valid. Record **KAIST's Reply to the Code Request** of a sign-in whose text came and of one whose text reached neither this Mac nor the iPhone, to learn what KAIST answers in each case.

### Routes and DNS

Connect and reach a known authorized KAIST service. `scutil --dns` shows the tunnel's resolver for KAIST domains only, a KAIST name resolves, and other names use the network's DNS. The saved Wi-Fi and Ethernet DNS is identical before, during and after the connection. `route -n get kvpn.kaist.ac.kr` names the physical interface, not `utun`.

### Network moves and sleep

Unplug and replug the network, switch between Wi-Fi and Ethernet, move the dock to another port, close the lid for two minutes and for an hour, and try a captive network if one is available. Each time the panel names the broken link, the connection returns without a new SMS code while the session is valid, retries stay bounded, and no sign-ins overlap. Once the tunnel is back, repeat the server-route check and find the `attempt-reconnect` steps in `/Library/Logs/auto-kvpn/transport.log`.

### Restarts and one instance

Open the app repeatedly and send concurrent Connect requests: one app, one transport and no extra SMS. Kill the app and the helper separately, and quit the app from **Quit & Reopen** in System Settings. launchd restarts each, the app adopts the running tunnel, and after Disconnect no new connection or orphan transport appears.

### Renewal

With a working connection and no transfer running, open **Renew Session…** and cancel: the session stays. Open it again and choose **Renew Session**: the new tunnel reaches KAIST, the renewal time moves to the new expiry, and Activity records a requested renewal. Then leave the connection requested through its expiry with automatic SMS available. The tunnel stays up until KAIST ends the session, the renewal completes with no human step, its row shows no logout, and the check records whether KAIST asked to replace the ended session. Restart the app and confirm the rows remain, with stage times and outcomes in **Renewal Details**.

### The interface

Review every state of the panel and all four Settings tabs. A sign-in that fails after its SMS request pauses across network changes with **Retry Now**. Confirmation continues the verified sign-in without another SMS, and an expired confirmation offers **Sign In Again**. Send desktop and quiet test notifications without disturbing the tunnel, and confirm that an alert opens the panel. Switch between Color and Monochrome. Switch **Appearance** through System, Light and Dark with the panel, the status window and Settings open: each follows at once, an alert opened afterwards follows too, and the menu bar shield and the Dock badge keep their look. With **System**, change the macOS appearance and confirm that the app follows. An expired code dialog closes and shows the current status. Keep the panel open through a sign-in: its state and actions update without reopening. Point at a history mark: it is highlighted at once and its events show in the lines under the bar, while dragging across it and clicking it still select a time. Move across several marks, select one and clear it: nothing below the bar moves. Select a history point, let the axis advance, cross midnight, and use all four periods. **Compare Routes** shows a result or says why none is available. Open each Settings tab with **System Settings → Appearance → Show scroll bars** set to **Always** and to **Automatic**: General, Setup and Account show all their content without a scroll bar and do not move when scrolled with a trackpad or a mouse wheel, the window takes each tab's height with its top edge in place, and the tab bar sits whole below the title bar. Where Activity's list, the diagnostic messages or the panel with **Performance** open scroll, the scroller sits beside the content and covers no control. The status window opens tall enough for its content with both sections closed. With Keychain access lost after a reinstall, choose **Allow Keychain Access…** in Account and allow, deny and cancel the macOS dialog: each time Settings is in front on Account with the result, also after **Allow Notifications**. Switch **Show Auto KVPN in** through all three choices: the menu bar shield and the Dock icon appear and disappear at once, and the Dock badge follows the state. Close and reopen the window from the Dock and from Finder, use the Dock menu, and choose **Quit** from the Dock and ⌘Q in each choice: each asks before disconnecting. Log out with the window open, and log in again with and without a problem: the window opens only with one, and logout does not ask.

### Idle cost

Measure the app's CPU and memory while connected and idle over a stated interval, and record the interval with the result.

### Saved Activity

Produce repeated retries, a recovery, a restart during an unresolved problem, and both retention limits, then **Clear Activity**. Filter totals, paging and the three latest problems in the panel match. A storage error leaves the connection and its controls working.

### Removal

Remove the app both from Settings and with `./scripts/uninstall.sh`. No Auto KVPN process, launchd job or helper file remains, and the account preferences, Keychain item and Activity stay. Also check a failed upgrade's rollback and **Repair Installation…**, then the app and helper versions and saved permissions.

## References

- [OpenConnect manual](https://www.infradead.org/openconnect/manual.html): transport, signals and reconnect options.
- [OpenConnect network script](https://www.infradead.org/openconnect/vpnc-script.html): the split between transport and routes and DNS.
- [Apple launchd jobs](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html): background service lifetime.
- [Apple timers](https://developer.apple.com/documentation/foundation/timer): run-loop modes decide when timers fire.
- [Apple popovers](https://developer.apple.com/documentation/appkit/nspopover): the status panel's presentation.
- [Apple network reachability](https://developer.apple.com/documentation/systemconfiguration/scnetworkreachability-g7d): observations versus real connection attempts.
- [Apple file-based Keychain interaction](https://developer.apple.com/documentation/security/seckeychainsetuserinteractionallowed(_:)): suppressing dialogs during unattended reads.
- [Apple Keychain access control lists](https://developer.apple.com/documentation/security/access-control-lists): a denied read does not mean the item is missing.
- [p11-kit configuration](https://p11-glue.github.io/p11-glue/p11-kit/manual/pkcs11-conf.html): why copied load paths alone do not stop optional module loading.
- [AWS timeouts, retries and backoff](https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/): bounded retries.
- [Pandoc manual](https://pandoc.org/MANUAL.html): offline guides from Markdown.
