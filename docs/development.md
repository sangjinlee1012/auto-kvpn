# Development and verification

See [installation requirements](installation.md#requirements). The normal development entry points are:

```sh
./scripts/test.sh
./scripts/create-signing-certificate.sh
./scripts/build.sh
```

The build is local and signed with the **Auto KVPN Local Signing** certificate, which `scripts/create-signing-certificate.sh` creates once. The same identity is intended to preserve privacy and Keychain access across rebuilds. Recheck Setup after installation. `macos/AppIcon.icns` is a committed image.

The build runs the separate packaged-runtime test lane, which checks that the transport loads, that its sandbox lets OpenConnect's `/bin/sh` start the network hook, and that it blocks user configuration reads and unapproved subprocesses. It produces `build/AutoKVPN.app` and a helper payload. `scripts/bundle-runtime.py` follows OpenConnect's dynamic library dependencies, copies them into the payload and rewrites their load paths to the private directory. Unknown non-absolute dependencies and conflicting library names fail the build. Runtime binaries are not committed.

Python tests use standard `unittest` discovery with synthetic gateway pages and Messages databases. Native tests use Swift Testing and substitute the helper, clock and network operations. Keychain tests substitute Security results and also create and delete one isolated Keychain containing only synthetic credentials. They never read the login Keychain. Logout tests use a private URLProtocol without network access. Installer tests use real temporary file moves with launchd operations substituted. Test commands never connect to a VPN, read real credentials or modify network settings.

## Failure coverage

The failure model follows Apple's launchd and network guidance, OpenConnect's transport and cleanup model, and bounded retry practice. A repeated request must not duplicate its effects. A usable network path does not prove that the VPN or a particular remote service works. Temporary outages may recover automatically, while authentication or permission failures need a clear action.

| Failure | Required behavior | Verification |
| --- | --- | --- |
| App opened twice or Connect repeated | One app owner, one sign-in and one transport. Preserve the current healthy connection. | Controller/helper tests. Actual simultaneous app launch remains a live check. |
| Status panel held open, background changes or expanded sections | Show status and recovery actions immediately, retain expansion and selected time, scroll long content, stop the display timer when closed. | Popover/history tests and focused native interaction review. |
| History period changes or unavailable direct route | Filter timelines and summaries consistently. Preserve unknown gaps and failed samples. Never infer VPN overhead from different endpoints. | Statistics, controller and paired-probe tests. |
| Sleep, cable removal or changing networks | Discard stale replies, reuse a valid session, retry with capped delay. Explicit Stop stays stopped. | Controller tests plus physical transitions below. |
| No DNS, captive portal, unreachable gateway or silent tunnel | Name the failed link. Do not request SMS for a known broken physical path. Confirm tunnel health separately. | Path/controller tests plus live DNS and portal checks. |
| Expired session, wrong password, missing/stale SMS or another session | Fresh sign-in only when needed, pause after failed or interrupted SMS authentication, no silent session replacement, actionable manual recovery. | Gateway, SMS and controller tests, including same-attempt replacement and immediate manual retry and cancellation of pending consent. Real expiry remains a live check. |
| Keychain locked, access denied or permission revoked | Suppress background dialogs, retain the current request’s credential in memory, preflight before teardown, preserve stored credentials and offer explicit authorization. | Keychain/Setup tests, including locked synthetic storage. Installed upgrade permissions remain a live check. |
| Stop races with sign-in, helper is unresponsive or cleanup fails | Reject late results, bound owned-child shutdown, do not claim confirmed disconnection, retain route recovery state. | Controller/native failure tests plus privileged lifecycle checks. |
| Interrupted upgrade, component mismatch, damaged settings or disk write failure | Restore or retain recoverable files, refuse incompatible operations and preserve unreadable settings. | Installer, settings and controller tests plus actual upgrade/removal checks. |
| Invalid certificate, changed sign-in page, another VPN or unsupported routing | Keep certificate checks, reject unsafe/unsupported input and explain the supported limits. Never silently weaken security. | Gateway destination/parsing and native validation tests. Certificate, VPN conflict and platform cases also need live checks. |

Certificate failures are rejected, but some lower-level failures still receive a general connection error. The app supports one installed Mac user and one VPN client at a time. Recovery after forced power loss may require reinstallation. The live checklist below is a bounded qualification set, not a claim to reproduce every network fault.

The old terminal supervisor and its sudo-ticket/single-session interface were retired. Its command-specific tests were removed with that behavior. Authentication and SMS protections remain. Native coverage replaces route ownership, cookie validation and recovery-delay protections. Live privilege, lifecycle and transport behavior needs the separate checks below.

## Repository checks and documentation

Automatic GitHub Actions runs are paused during pre-1.0 development. The workflow retains manual dispatch only. Use focused local tests and a build during interface iteration. Restore push and pull-request triggers when preparing 1.0.0, then run the full offline suite and the live checklist below. The retained workflow runs `scripts/test.sh` on macOS. It requires no KAIST account, administrator password, Messages access or signing key. It runs offline Python/Swift behavior tests, type-checks the application views, checks shell syntax and generates help. Packaged-runtime tests are skipped in this lane because they require a locally built payload. A separate local `scripts/build.sh` run performs those tests and signs the app. The same ordered build operations drive the installer’s stage-two progress. Installer tests exercise both successful progress and failure before completion. Do not upload a personal signing identity to CI.

The README is the project entry point. `docs/installation.md` owns installation, upgrades and removal. `docs/usage.md` owns everyday behavior and troubleshooting. `docs/architecture.md` owns component and security boundaries. This page owns development and release verification. `CHANGELOG.md` records public release history.

The build generates `usage.html` and `installation.html` with Pandoc from the two Markdown guides, using `docs/help.css` and `scripts/help-links.lua` to preserve offline links. Edit the Markdown, not generated HTML. Preview with:

```sh
./scripts/build-help.sh
open build/help/usage.html
```

Generated files and local evidence belong under ignored `build/`. Disposable experiments belong under ignored `_scratch/` and are removed afterwards. Neither belongs in a release commit. Inspect the final source and affected callers in addition to running tests.

## Versioning and maintenance

`VERSION` is the product-version authority. The build copies it and the source commit into app/helper metadata. About and the command report that installed build. Local builds depend on this Mac's compiler, Homebrew libraries and certificate snapshot, so source tags are reproducible source selections, not a promise of byte-identical binaries.

The helper protocol number in `macos/IPC.swift` changes only for incompatible request or response changes. Update both components and their tests together. Preferences have an independent format version in `AccountSettings`. A format change needs explicit migration of supported older data, tests for malformed/future data and upgrade notes. Do not silently default damaged preferences or overwrite an unknown format. Password storage remains separate.

Before 1.0.0, interfaces can change with explicit release notes. After 1.0.0, use patch versions for compatible fixes, minor versions for compatible additions and major versions for breaking supported behavior. A pre-release designation states that live qualification remains incomplete, even if the numeric source version has three components.

To update dependencies, review the OpenConnect release notes and the Homebrew packages being copied, rebuild, run the sandbox/runtime checks, then install and exercise the live checklist. Keep the installed Python interpreter available, or reinstall to record its replacement. Recheck `sandbox-exec` and system-root compatibility after macOS upgrades. Only one Swift toolchain is required for local installation. Run another available toolchain when qualifying portability, and report which were actually used.

For a candidate release, update VERSION, changelog and user guides together, run local checks appropriate to the change and build the packaged runtime, inspect changed UI interactions, commit and integrate into main. Avoid repeating broad qualification during interface iteration. Make the final build from the clean commit so About identifies it precisely. Publish a matching `vX.Y.Z` source tag and GitHub pre-release with the tests actually run and remaining live checks. Do not move published tags or attach locally signed binaries as generally installable downloads. A stable release requires the live evidence below. Maintenance does not guarantee a support response time.

## Before promoting to a stable release

Use the current installed build and record actual results:

1. Start with a clean supported installation. Verify that Setup opens and Account Save returns to a visible Connect action. Upgrade and reinstall with the saved connection both on and off. Check that Installation complete and the next action appear once, while a normal login uses the shield. Connect with manual SMS and notifications disabled, then verify the optional setup actions. Confirm Keychain access and that no password, cookie or code appears in status, events, process arguments or persistent state.
2. Verify automatic SMS with Full Disk Access and manual SMS without it. Cancel and stop during every authentication stage. Confirm stale replies cannot restart a stopped connection.
3. Connect and verify a known authorized KAIST service. Check with `scutil --dns` that the tunnel's resolver matches only KAIST domains, that a KAIST name resolves and that other names use the network's DNS. Record saved Wi-Fi/Ethernet DNS before connection, during connection and after disconnection. Saved values must remain identical.
4. Disconnect and reconnect physical internet, switch Wi-Fi and Ethernet, move the dock to another port, close the lid for two minutes and for an hour, and try a captive network if one is available. Check the named link, recovery without a new SMS code where the session is still valid, bounded retries, explicit Stop and absence of overlapping sign-ins.
5. Open the app repeatedly and send concurrent Connect requests. Confirm one app, one transport and no extra SMS. Kill the app and the helper separately, and quit the app from System Settings' Quit & Reopen. Confirm launchd recovery, adoption of the running tunnel, route cleanup, no unwanted new connection after Stop and no orphan transport process.
6. With a working connection and no active transfer, open **Renew Session…** and cancel. Confirm the session stays in place. Open it again and choose **Renew Session**. Confirm that the new tunnel reaches KAIST, the next renewal moves to the new expiry, and Activity records a requested renewal. Leave a working connection requested through one scheduled renewal with automatic SMS available, then confirm the corresponding scheduled row. Check logout outcomes, stage times and observed errors in **Renewal Details**. Restart the app and verify the rows remain. Offline checks cover case ordering, duplicate and stale consent, Keychain failure before teardown, logout results, same-account repair and verified completion. Both live renewal checks need the installed app and gateway.
7. Review every state of the menu and the complete Settings window with all four tabs, including inner margins, long setup failures, notification refusal and replacement consent. Verify a failed sign-in after an SMS request pauses across network changes and offers immediate Retry Now. Confirmation must continue the verified attempt without another SMS, and expiry must expose Sign In Again, which starts a new sign-in and asks for fresh confirmation if the conflict remains. Test desktop and quiet notification delivery without disturbing an active tunnel. Confirm that an alert opens the panel and that alert refusal leaves the action visible. Switch between Color and Monochrome in General and verify green Connected, amber required actions, and the attention symbol in both styles. An expired SMS dialog must close and show current status. Hold the panel open through sign-in and a controller change, and confirm the state and actions update without reopening. Change the display interval, click a history point and confirm its time remains fixed as the axis advances. Clear it without adding panel height. Across midnight, the selected time retains seconds and gains a date. Connection Details milestones always show a date. Exercise all four history periods, disclosures, scrolling and reopening at the top. Compare Routes must show a matched result or an explicit unavailable result. Measure idle CPU and memory over a stated observation interval. Verify an upgrade over a running connection, retained Stop intent, failed-upgrade recovery, Repair Installation and both removal paths. Confirm helper/app versions and saved permissions afterwards.

Do not describe those live checks as passed based on an offline build or test suite. Version 1.0.0 is released only after this qualification.

Verify saved Activity with repeated retries, a successful recovery, a restart during an unresolved issue, both retention bounds and Clear Activity. Check filter totals, paging and the three latest problems from the popover. A storage error must leave the live connection and controls available.

## References

- [OpenConnect manual](https://www.infradead.org/openconnect/manual.html): transport, signals and reconnect options.
- [OpenConnect network script](https://www.infradead.org/openconnect/vpnc-script.html): separation of transport and routing/DNS configuration.
- [Apple popovers](https://developer.apple.com/documentation/appkit/nspopover): native content controllers and presentation lifecycle for interactive status panels.
- [Apple timers](https://developer.apple.com/documentation/foundation/timer): run-loop modes determine when timers execute.
- [Apple launchd jobs](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html): background service lifecycle.
- [Apple network reachability guidance](https://developer.apple.com/documentation/systemconfiguration/scnetworkreachability-g7d): network observations and actual connection attempts.
- [Apple file-based Keychain interaction](https://developer.apple.com/documentation/security/seckeychainsetuserinteractionallowed(_:)): suppressing unattended permission dialogs.
- [Apple Keychain access controls](https://developer.apple.com/documentation/security/access-control-lists): locked or denied access does not establish that an item is absent.
- [AWS retry guidance](https://aws.amazon.com/builders-library/timeouts-retries-and-backoff-with-jitter/): timeouts, safe repeated requests and bounded retry load.
- [Pandoc manual](https://pandoc.org/MANUAL.html): generating standalone offline guides from Markdown.
- [Apple Keychain guidance](https://developer.apple.com/documentation/security/using-the-keychain-to-manage-user-secrets): credential storage.

The transport isolation design also follows the [p11-kit configuration model](https://p11-glue.github.io/p11-glue/p11-kit/manual/pkcs11-conf.html). Copied library load paths alone do not control optional module loading.
