# Development and verification

This guide is for working on Auto KVPN: the tools of the project, how the tests are built, and the conventions a change follows. [Releasing](releasing.md) covers versions, formats, releases and dependency updates, and [live checks](live-checks.md) what only the installed app on a real network can show. The [architecture](../architecture/README.md) explains how the program is built and what it must do.

A development Mac needs the [installation requirements](../user/installation.md#requirements). Everyday work uses three commands:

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
| `scripts/check-colors.py` | Checks that every color of the app comes from its palette, `macos/App/Palette.swift`, whose roles the contrast test reads. | `python3 scripts/check-colors.py` | Fails on a fixed color in any Swift file under `macos/` outside the palette: a named hue such as `Color.green` or `.orange`, a color built from components, any `NSColor` value or `Color(nsColor:)`, and an opacity set by hand on `.primary` or `.secondary` ([Light, dark or the system's](../architecture/quality-scenarios/status.md#light-dark-or-the-systems)). The styles `.primary`, `.secondary` and `.tertiary` themselves are allowed, because they adapt. |
| `scripts/check-controls.py` | Checks that every button's size and style come from their one owner, `macos/App/Controls.swift`, whose two roles are the action (regular) and the inline action (small). | `python3 scripts/check-controls.py` | Fails, in any Swift file under `macos/` outside the owner, on `.controlSize(`, `.buttonStyle(` and `.menuStyle(`, and on a `.font(` in the modifier chain of a `Button` or `Menu` ([One row for the connection's buttons](../architecture/quality-scenarios/status.md#one-row-for-the-connections-buttons)). A font on a container is allowed, because the roles reset the font of the buttons inside. Strings and comments are skipped. |
| `scripts/check-text.py` | Checks that every text takes its font from its one owner, `macos/App/Typography.swift`, whose roles, such as `sentence` or `note`, are each built on a system text style with a fixed weight and digit style. | `python3 scripts/check-text.py` | Fails, in any Swift file under `macos/` outside the owner and `Controls.swift`, on `.font(` and `\.font`, `.fontWeight(`, `.bold(`, `.italic(`, `.fontDesign(`, `.fontWidth(`, `.monospacedDigit(`, `.monospaced(`, `Font.`, `.system(size:`, `.custom(` and `NSFont` ([Text sizes from named roles](../architecture/quality-scenarios/status.md#text-sizes-from-named-roles)). `Controls.swift` is exempt, because its roles reset a button's font to its control size's. Strings and comments are skipped. |
| `scripts/check-scrolling.py` | Checks that every scrolling area comes from its one owner, `macos/App/Scrolling.swift`, whose `ScrollArea` keeps the content's trailing edge clear of the scroller. | `python3 scripts/check-scrolling.py` | Fails, in any Swift file under `macos/` outside the owner, on `ScrollView`, `List` and `Table` where a view is built, `ScrollViewReader` and `NSScrollView` ([Windows fit their content, and a scroller never covers it](../architecture/quality-scenarios/status.md#windows-fit-their-content-and-a-scroller-never-covers-it)). Strings and comments are skipped. |
| `scripts/check-clock.py` | Checks that views read the time only through its one owner, `macos/App/ViewClock.swift`, so a view picture is the same each time it is drawn. | `python3 scripts/check-clock.py` | Fails, in any Swift file under `macos/` outside the owner, on `TimelineView`. Strings and comments are skipped. |
| `scripts/build.sh` | Builds the app, the command and the root helper from whole source folders, bundles the runtime, signs, and runs the packaged-runtime tests. It passes `-j` with the active core count, because `swiftc` otherwise runs its per-file jobs one at a time. | `./scripts/build.sh` | Before compiling, the first `python3` on `PATH`, which the app records to run the sign-in worker, is at least `minimum_python` (`tests/test_install.py`). The runtime starts under its sandbox profile, runs its network hook, and cannot read user configuration or start other programs (`tests/test_runtime.py`). |
| `scripts/check-release.sh` | Confirms that the checkout is exactly a release before a release build. Not run by `test.sh`, because an ordinary commit is not a release. | `./scripts/check-release.sh` on the tagged commit | HEAD is exactly on a tag `vX.Y.Z`, the top released heading of `CHANGELOG.md` names `X.Y.Z`, the Unreleased section is empty, [the compatibility page](../user/compatibility.md) names `X.Y.Z`, and the working tree is clean. Each failure is named on its own line. |
| `scripts/bundle-runtime.py` | Copies OpenConnect and its whole chain of dynamic libraries into the helper payload and points their load paths at the private directory. Called by `build.sh`. | Through `build.sh` | Fails the build on an unknown relative dependency or two libraries with one name. |
| `scripts/build-help.sh` | Renders the user guides it lists from `docs/user/` into offline HTML with Pandoc, using `docs/user/help.css` and `scripts/help-links.lua`, which keeps links between the guides working offline. | `./scripts/build-help.sh`, then `open build/help/usage.html` | The three guides render. |
| `scripts/generate-state-diagram.sh` | Writes the connection's state diagram into [the connection's states and controls](../architecture/06-runtime-view.md#state-diagram), generated from every state the machine reaches (`tests/StateDiagram.swift`). | `./scripts/generate-state-diagram.sh` after a change to the machine or what it shows | Nothing by itself. The reachable-states test, which `test.sh` runs, fails while the committed diagram differs from the generated one. |
| `scripts/render-views.sh` | Draws the app's real views to PNG files from fixed example values, for review of a visible change without running the app. With `--docs` it also copies the user guide's pictures into `docs/user/images/`, so they show the release's views. A review tool, not a check: `test.sh` does not run it. | `./scripts/render-views.sh`, then open `build/views/`. At a release: `./scripts/render-views.sh --docs` | Nothing. `swift test` builds its Swift part, `macos/RenderViews/`, so it keeps compiling as the views change. See [View pictures](#view-pictures). |
| `scripts/create-signing-certificate.sh` | Creates the **Auto KVPN Local Signing** identity in the login Keychain, so every build keeps one signature. | Once per Mac | None. |
| `scripts/install.sh` | Builds and installs as the normal user, with one administrator step that runs `install-system.sh`. Each of its four stages shows the percentage of operations done, each operation counting once, and a terminal also shows elapsed time. Redirected output and dumb terminals get plain milestone lines, and `NO_COLOR` turns color off. Each run replaces `build/install.log`. | `./scripts/install.sh` | An upgrade completes or restores the earlier installation ([An upgrade succeeds or restores](../architecture/quality-scenarios/installation.md#an-upgrade-succeeds-or-restores)). Its stages and failures are tested by `tests/test_install.py` with launchd substituted. |
| `scripts/install-system.sh` | The privileged part of installation: payload, launchd jobs, session hand-over, rollback. | Only through `install.sh` | As `install.sh`. |
| `scripts/uninstall.sh`, `scripts/uninstall-system.sh` | Disconnect and remove the app, the helper and their launchd jobs. The app runs the copy installed in the helper directory. | `./scripts/uninstall.sh` | Removal refuses to erase files while route cleanup is incomplete ([Removal is complete and safe](../architecture/quality-scenarios/installation.md#removal-is-complete-and-safe)). |
| `.github/dependabot.yml` | Has Dependabot propose updates to the GitHub Actions that the workflow pins by commit. | On GitHub, monthly | That the pins do not age unnoticed. |
| `.github/workflows/checks.yml` | Runs `scripts/test.sh` on `macos-15` and `macos-latest` runners without an account, a password or a signing key. | On GitHub, for every push to `main`, every pull request and every Monday, or by hand from the Actions tab | As `scripts/test.sh`, except the packaged-runtime tests, which need a local build. |

Generated files and local evidence go under the ignored `build/`, and experiments under the ignored `_scratch/`, never in a commit. Never upload a personal signing identity to CI.

## Tests

Tests check behavior at its owner with stand-ins for everything outside the Mac's user session. None signs in to KAIST, reads Messages or the login Keychain, or changes routes.

- **Python** (`tests/test_*.py`, standard `unittest`) checks the sign-in worker, the gateway client and the Messages reader against synthetic gateway pages and Messages databases, and the installer with real temporary files and launchd substituted.
- **Swift** (`tests/*.swift`, Swift Testing) checks the app and the helper with the helper, the clock and network operations substituted. `tests/SimulatedKernel.swift` stands in for the kernel routing table, including an IPv6-only network with 464XLAT as a phone hotspot was observed, whose IPv6 table it models only by its default route, because the helper never changes it.
- **The connection machine** is checked twice. `tests/ConnectionMachineTests.swift` sends events to a machine and checks its next state and effects alone. `tests/ControllerTests.swift` runs the same machine through the controller against a fake helper and worker, for what also involves statistics and Activity. It checks the typed requests the fake helper received and the `Problem` shown, not sentences. `tests/DisplayTests.swift` builds the machine in each phase and checks what it shows: the state, the sentence, the fix, the deadline and exactly the enabled controls.
- **Reachable states.** `tests/StateExplorer.swift` explores every state the connection machine reaches from launch, and `tests/ReachableStatesTests.swift` checks each one: a way forward, one name per event, the end control by what is held and outstanding, sentences that name only offered controls, controls that act, and the Dock menu and Setup's footer agreeing with the panel ([Controls say what they will do](../architecture/quality-scenarios/status.md#controls-say-what-they-will-do)). It applies a declared, finite set of events: the person's controls as the runner lets them through, a reply to each request the machine waits for, the sign-in worker's messages, path checks, KAIST checks, the Keychain read that follows a read request, network changes, sleep and wake, and the timer at the machine's next deadline. Helper replies follow a small model of what the helper holds: a session after a start, at launch from an earlier run, and until a stop or KAIST's end of the session. States are told apart by an abstraction that keeps the phase with its step, the credential, the renewal, the helper's last status by kind, what the helper holds, whether the Mac is awake, and what the display shows, and ignores times, identifiers, the backoff count and the poll schedule. One machine stands for each abstract state, so a state reachable only through a hidden difference, such as the fifth retry's delay, is not seen, and nor is a helper that behaves outside the model. It finds about 15,000 states and 290,000 transitions in about 5 s on a 14-core Mac, exploring each level of states in parallel, so it takes longer on fewer cores.
- **Shared codes.** `tests/WorkerCodeTests.swift` runs Python to compare the worker's code sets (`GATEWAY_STEPS`, `REASONS`, `ERROR_KINDS`) with the app's types in both directions. The Python tests check that each module raises only codes from its set.
- **Keychain** tests substitute Security results, and create and delete one isolated keychain with synthetic credentials.
- **Real children, sockets and timers.** Some helper, sign-in and probe tests run real child processes, local sockets and the code's own timers, so their result must not depend on how fast or how loaded the machine is. The CI runner has three CPUs and runs every Swift test at once. Such a test waits for the event with `eventually` from `tests/Waiting.swift`, which suspends instead of holding one of the test runner's threads, and checks what happened afterwards. Its 30-second deadline only ends a hung test. A time bound is asserted only where the bound is the behavior, such as a command cut off at its timeout. The code's own deadlines and request handling run on a serial queue or a thread of their own, never on the shared global queues, because those wait while other busy threads fill every CPU. To run the Swift tests as on three CPUs, add a test that holds all but three of the runner's threads, such as `@Test(arguments: 0..<(ProcessInfo.processInfo.activeProcessorCount - 3)) func occupy(slot: Int) { Thread.sleep(forTimeInterval: 25) }`, and remove it afterwards.

The tests cover each category of the [failure and recovery model](../user/recovery.md) at its owning boundary: synthetic HTTPS pages and Messages databases, isolated Keychain storage, controller state transitions, real private child processes, substituted routing and DNS effects, SQLite persistence, installer file transactions and native view interactions. Failure tests assert the preserved state and the next operation, not merely the displayed message. The packaged-runtime tests, run by `build.sh`, also start the copied OpenConnect under the real sandbox and check its fixed network-hook launch path, but they do not show privileged routing on a live VPN.

Offline tests show that the transitions and invariants hold against stand-ins. They do not show that the installed gateway, root service or macOS permissions behave the same. The [live checks](#live-checks) cover that: requested renewals and renewals at expiry, sleep and network moves, upgrades and removal.

## View pictures

`./scripts/render-views.sh` builds `macos/RenderViews/RenderViews.swift` with the tests' build folder and writes two PNGs per view to `build/views/`, one in the light appearance ending in `-light.png` and one in the dark ending in `-dark.png`, each on the window's background. Each view is the app's own SwiftUI view, fed with fixed values built in that file, such as a machine in one phase or an Activity record in a temporary database. Nothing starts the helper, a sign-in, a network request or a timer, and the preferences are a private suite, so the developer's own settings are neither read nor written.

The pictures show one fixed moment, 10:20 on 9 December 2026, in Seoul's time zone and US English, whatever the Mac's clock and settings. Views read now from their environment's `viewClock` (`macos/App/ViewClock.swift`), which is the live clock in the app and that moment here, and `check-clock.py` keeps every timed view on it. So drawing the same views twice gives the same files, and a changed picture in `git status` means a changed view.

Each picture has the size the app gives the view: its content's own size, within the smallest display the windows are laid out for, 800 points of visible height (`ScreenRoom.smallestVisibleHeight`). Scroll bars are drawn as with **Show scroll bars: Always**, set for the render process alone, because an overlay scroller is never drawn offscreen. So a picture of a scrolling view shows where its scroller sits beside the content.

| Picture | Shows |
| --- | --- |
| `status-off-*.png` | The panel when no connection is requested, with **Connect** |
| `status-setup-required-*.png` | Setup required for a missing account: its fix leads the action row, and no Setup group repeats it |
| `status-disconnecting-*.png` | A stop the helper has not confirmed, headed **Disconnecting…**, with **Connect** |
| `status-connecting-*.png` | Connecting during a sign-in before its SMS request, with **Stop Trying** alone at the right of the action row |
| `status-waiting-*.png` | Waiting while the internet does not answer, with **Open Network Settings…**, **Retry Now** and **Stop Trying** |
| `status-code-wait-*.png` | Connecting in the first 20 s of the SMS code wait, with **Enter Verification Code…**, the deadline and **Cancel Sign-in** |
| `status-waiting-for-sms-code-*.png` | **Waiting for the SMS code** in amber when the KVPN text is late, with **Enter Verification Code…**, **Send Code by Email**, the deadline and **Cancel Sign-in** |
| `status-email-code-*.png` | **Action required** in a sign-in that asked KAIST for an email, with **Enter Verification Code…** and no **Send Code by Email** |
| `status-helper-stopped-*.png` | **Helper stopped** in amber, with **Restart Helper…** and **Retry Now** and no end control |
| `status-reinstall-needed-*.png` | **Reinstall needed** in red, with the install command, **Open Installation Help** and **Retry Now** |
| `status-connected-full-routes-*.png` | Connected with full routing: the traffic line for all internet traffic |
| `status-action-required-widest-row-*.png` | The widest action row, **Open Full Disk Access Settings…** and **Enter Verification Code…** beside **Cancel Sign-in**, continued on a second line |
| `status-replace-session-*.png` | A session confirmation, with **Replace Other Session** and **Keep Other Session** |
| `status-renewing-*.png` | Renewing during a renewal's sign-in |
| `status-connected-readiness-problem-*.png` | Connected with one readiness problem and its fix in Setup's group, between the connection and History |
| `status-connected-history-*.png` | Connected and ready, with **Renew Session…** and **Disconnect**, an hour of history, a recovery and event ticks |
| `status-connected-keychain-*.png` | Connected after a reinstall lost Keychain access: the amber line that names the renewal it stops, **Allow Keychain Access…** in the action row, and no Setup group repeating the password problem |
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
| `settings-setup-*.png`, `settings-general-*.png`, `settings-account-*.png`, `settings-activity-*.png` | Each tab at the height the window takes for it: Setup with mixed readiness states and its inline item actions, General with every state's icon as set, Account with a saved account, and Activity at its stated height with twenty saved entries, whose list scrolls with its scroller beside the entries |
| `settings-setup-typed-*.png` | Setup with **Verification code** set to **SMS, Typed**: the two checks of the automatic code, **Messages access** and **SMS code delivery**, are not shown |
| `settings-setup-email-*.png` | Setup with **Verification code** set to **Email, Typed** |
| `settings-account-change-*.png` | Account after **Change Account or Password…**: the form under **Change the account or password**, with **Cancel** and **Save** |
| `settings-account-keychain-*.png` | Account when the saved password needs permission: **Allow Keychain Access…** leads, and **Change Account or Password…** follows |
| `settings-account-allowed-*.png` | Account after **Allow Keychain Access…**, one picture per outcome (`lasting`, `this-run-only`, `not-saved`, `denied`, `cancelled`, `missing`, `failed`), with its one sentence |
| `menu-bar-icons-*.png` | The menu bar icon of every state, in color and monochrome, as a light or a dark menu bar draws it |
| `menu-bar-connection-symbols-*.png` | Off and Connected in each choice of **Connection Symbol**, in color and monochrome |
| `settings-general-symbol-*.png`, `status-symbol-*.png` | General and the status panel with each choice of **Connection Symbol**, **Chain** in monochrome |
| `dock-*.png` | The Dock icon's state badge in color and monochrome, which looks the same in both appearances |

The views are drawn in an offscreen `NSHostingView` with `cacheDisplay`, because SwiftUI's `ImageRenderer` draws no AppKit-backed controls, such as buttons and tab views. An offscreen window is never key, so prominent buttons draw gray, and the dark pictures' Settings tab bar draws blank. The pictures are evidence for review. They do not show that the installed app runs.

## Documentation check

`scripts/check-docs.py` fails on each of these, with the reason it exists:

- **A relative link to a missing file or heading** in any page under `docs/`, a folder README or the README, because a broken link strands the reader.
- **A test function name in a page**, because the name changes with the test. Pages link the test file.
- **A page under `docs/` that no chain of links reaches from the README**, because a page nobody can reach is not read.
- **A root folder without `README.md`**, for every top-level folder with tracked files except hidden ones, so that a reader opening a folder learns what it holds and where to start. Hidden folders hold tool configuration, and GitHub would show a `.github/README.md` in place of the repository's README.
- **A tracked file at the repository root other than `.gitignore`, `AGENTS.md`, `CHANGELOG.md`, `LICENSE`, `Package.swift` and `README.md`**, because the root is the project's front page, and source and scripts belong in a folder named for what they are.
- **An installation guide whose Python minimum differs from `minimum_python` in `scripts/build.sh`**, the number the build checks before it compiles, so that the guide asks for the interpreter the build accepts.
- **A page over 4,000 words**, about 20 minutes of reading. The limit is the project's own signal, not a standard: such a page usually holds more than one subject or kind of page, so it is split by subject, never trimmed to fit.
- **An architecture folder that is not the twelve arc42 chapters**, `01-introduction-and-goals.md` to `12-glossary.md` with their official titles, and the sections the template names in chapters 1, 3, 5, 7 and 10, because the template's fixed structure is what lets a reader find a subject.
- **A decision record that breaks [record 0000](../architecture/decisions/0000-use-markdown-architectural-decision-records.md)**: a name that is not `NNNN-title.md`, numbers with a gap or repeat, a status it does not allow, a missing MADR section, a supersede link to no record, or a chapter 9 table that differs from the records, because the records are found by number and the table is a copy of them.

Whether a page explains the system for its reader, rather than restating code, is judged in review.

## Conventions

These rules are judged in review.

- **Documentation in three parts.** The README is the entry point. The [user guides](../README.md#user-guides) explain the app to the people who use it, the developer guides how to work on it, and the [architecture](../architecture/README.md) how it is built and why, in the arc42 chapters. Guides and the architecture explain the system as it is and do not restate code. Decisions and their reasons live in numbered [decision records](../architecture/decisions/README.md), which keep their decision once made: a changed decision is a new record that supersedes the old one. `CHANGELOG.md` holds the history of releases. Pages mark what is not yet observed live.
- **Quality scenarios.** An agreed change to what the program must do changes its [quality scenario](../architecture/10-quality-requirements.md) in the same commit. A scenario links the test files that check it.
- **Plain user text.** Messages name the cause and the next step in words. Error numbers appear only in diagnostic details, such as Renewal Details. Labels use common status words ("Action required", not "Needs you").
- **Readable values.** Units scale with the value (ms or s, KB to GB). A time shows its date when it falls on another day, and its year when it falls in another year. Durations of days are shown in days.
- **Honest limits.** The app and its guides never promise what it cannot do. Examples: it cannot renew while the Mac sleeps or is logged out, cannot keep every SSH session across a move, and has no kill switch.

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
