# Development and verification

See [installation requirements](installation.md#requirements). The normal development entry points are:

```sh
./scripts/test.sh
./scripts/create-signing-certificate.sh
./scripts/build.sh
```

The build is local and signed with the **Auto KVPN Local Signing** certificate, which `scripts/create-signing-certificate.sh` creates once. The same identity is intended to preserve privacy and Keychain access across rebuilds. Recheck Setup after installation. `macos/AppIcon.icns` is a committed image.

The build runs the separate packaged-runtime test lane, which checks that the transport loads, that its sandbox lets OpenConnect's `/bin/sh` start the network hook, and that it blocks user configuration reads and unapproved subprocesses. It produces `build/AutoKVPN.app` and a helper payload. `scripts/bundle-runtime.py` follows OpenConnect's dynamic library dependencies, copies them into the payload and rewrites their load paths to the private directory. Unknown non-absolute dependencies and conflicting library names fail the build. Runtime binaries are not committed.

Python tests use standard `unittest` discovery and synthetic gateway pages and Messages databases. Native tests use Swift Testing through Swift Package Manager. A fake system boundary verifies network validation, split DNS domains, route rollback and cleanup after a location change. Controller tests inject path reports and KAIST answers and exercise the five states, the rule that no code is requested while the path is broken, explicit Stop, stale replies, existing-session recovery, expiry, persisted sign-in limits and the tunnel rebuild after KAIST falls silent. Path tests check which link is named, the dock sentence and the interruption count across sleep. Notification tests use a synthetic clock. Setup tests substitute helper, account metadata, Messages readiness and notification results. Settings tests cover the original preferences format, explicit Stop and preservation of damaged or newer files. Installer tests run the actual file transaction in a temporary tree with only service lifecycle commands substituted. They cover rollback, an unhealthy new helper, first-install failure and failed recovery. These tests do not establish privileged launchd or live macOS DNS behavior. Test commands never connect to a VPN or modify network settings.

The old terminal supervisor and its sudo-ticket/single-session interface were retired. Its command-specific tests were removed with that behavior. Authentication and SMS protections remain. Native coverage replaces route ownership, cookie validation and recovery-delay protections. Live privilege, lifecycle and transport behavior needs the separate checks below.

## Repository checks and documentation

GitHub Actions runs `scripts/test.sh` on macOS for pushes to main and pull requests. It requires no KAIST account, administrator password, Messages access or signing key. It runs offline Python/Swift behavior tests, type-checks the application views, checks shell syntax and generates help. Packaged-runtime tests are skipped in this lane because they require a locally built payload. A separate local `scripts/build.sh` run performs those tests and signs the app. Do not upload a personal signing identity to CI.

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

For a candidate release, update VERSION, changelog and user guides together, run the offline and packaged-runtime checks, inspect the UI, commit and integrate into main. Build again from the clean commit so About identifies it precisely. Publish a matching `vX.Y.Z` source tag and GitHub pre-release with the tests actually run and remaining live checks. Do not move published tags or attach locally signed binaries as generally installable downloads. A stable release requires the live evidence below. Maintenance does not guarantee a support response time.

## Before promoting to a stable release

Use the current installed build and record actual results:

1. Save an account through the app. Confirm Keychain access and that no password, cookie or code appears in status, events, process arguments or persistent state.
2. Verify automatic SMS with Full Disk Access and manual SMS without it. Cancel and stop during every authentication stage. Confirm stale replies cannot restart a stopped connection.
3. Connect and verify a known authorized KAIST service. Check with `scutil --dns` that the tunnel's resolver matches only KAIST domains, that a KAIST name resolves and that other names use the network's DNS. Record saved Wi-Fi/Ethernet DNS before connection, during connection and after disconnection. Saved values must remain identical.
4. Disconnect and reconnect physical internet, switch Wi-Fi and Ethernet, move the dock to another port, close the lid for two minutes and for an hour, and try a captive network if one is available. Check the named link, recovery without a new SMS code where the session is still valid, bounded retries, explicit Stop and absence of overlapping sign-ins.
5. Kill the app and the helper separately, and quit the app from System Settings' Quit & Reopen. Confirm launchd recovery, adoption of the running tunnel, route cleanup, no unwanted new connection after Stop and no orphan transport process.
6. Exercise real session expiry. A simulated timer check does not establish that KAIST accepts ten-hour renewal.
7. Review every state of the menu and Settings, including long setup failures, notification refusal and replacement consent. Measure idle CPU and memory over a stated observation interval. Verify an upgrade over a running connection, retained Stop intent, failed-upgrade recovery, Repair Installation and both removal paths. Confirm helper/app versions and saved permissions afterwards.

Do not describe those live checks as passed based on an offline build or test suite. Version 1.0.0 is released only after this qualification.

## References

- [OpenConnect manual](https://www.infradead.org/openconnect/manual.html): transport, signals and reconnect options.
- [OpenConnect network script](https://www.infradead.org/openconnect/vpnc-script.html): separation of transport and routing/DNS configuration.
- [Apple launchd jobs](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html): background service lifecycle.
- [Apple Network framework](https://developer.apple.com/documentation/network): path-change observation.
- [Pandoc manual](https://pandoc.org/MANUAL.html): generating standalone offline guides from Markdown.
- [Apple Keychain guidance](https://developer.apple.com/documentation/security/using-the-keychain-to-manage-user-secrets): credential storage.

The transport isolation design also follows the [p11-kit configuration model](https://p11-glue.github.io/p11-glue/p11-kit/manual/pkcs11-conf.html). Copied library load paths alone do not control optional module loading.
