# Development and verification

Build with Apple's Swift 6 Command Line Tools and Homebrew Python/OpenConnect:

```sh
./scripts/test.sh
./scripts/build.sh
```

The build is local and signed with the **Auto KVPN Local Signing** certificate, which `scripts/create-signing-certificate.sh` creates once. Its stable identity keeps privacy and Keychain permissions across rebuilds. `macos/AppIcon.icns` is a committed image. It also runs the separate packaged-runtime test lane, which checks that the transport loads, that its sandbox lets OpenConnect's `/bin/sh` start the network hook, and that it blocks user configuration reads and unapproved subprocesses. It produces `build/AutoKVPN.app` and a helper payload. `scripts/bundle-runtime.py` follows OpenConnect's dynamic library dependencies, copies them into the payload and rewrites their load paths to the private directory. Unknown non-absolute dependencies and conflicting library names fail the build. Runtime binaries are not committed.

Python tests use standard `unittest` discovery and synthetic gateway pages and Messages databases. Native tests use Swift Testing through Swift Package Manager. A fake system boundary verifies network validation, route rollback and cleanup after a location change. Controller tests exercise explicit Stop, stale replies, existing-session recovery, expiry and persisted sign-in limits. These tests do not establish the live macOS DNS behavior. Test commands never connect to a VPN or modify network settings.

The old terminal supervisor and its sudo-ticket/single-session interface were retired. Its command-specific tests were removed with that behavior. Authentication and SMS protections remain. Native coverage replaces route ownership, cookie validation and recovery-delay protections. Live privilege, lifecycle and transport behavior needs the separate checks below.

## Before promoting an installation candidate

Use the current installed build and record actual results:

1. Save an account through the app. Confirm Keychain access and that no password, cookie or code appears in status, events, process arguments or persistent state.
2. Verify automatic SMS with Full Disk Access and manual SMS without it. Cancel and stop during every authentication stage. Confirm stale replies cannot restart a stopped connection.
3. Connect and verify a known authorized KAIST service. Record effective DNS and saved Wi-Fi/Ethernet DNS before connection, during connection and after disconnection. Saved values must remain identical.
4. Disconnect and reconnect physical internet, switch Wi-Fi and Ethernet, and sleep/wake. Check recovery, bounded retries, explicit Stop and absence of overlapping sign-ins.
5. Kill the app and helper separately. Confirm launchd recovery, route cleanup, no unwanted new connection after Stop and no orphan transport process.
6. Exercise real session expiry. A simulated timer check does not establish that KAIST accepts ten-hour renewal.
7. Review normal, waiting, code and failure menu states. Measure idle CPU and memory. Verify installer updates and uninstallation.

Do not describe those live checks as passed based on an offline build or test suite. The 0.2.2 candidate has not yet completed this qualification.

## References

- [OpenConnect manual](https://www.infradead.org/openconnect/manual.html): transport, signals and reconnect options.
- [OpenConnect network script](https://www.infradead.org/openconnect/vpnc-script.html): separation of transport and routing/DNS configuration.
- [Apple launchd jobs](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html): background service lifecycle.
- [Apple Network framework](https://developer.apple.com/documentation/network): path-change observation.
- [Apple Keychain guidance](https://developer.apple.com/documentation/security/using-the-keychain-to-manage-user-secrets): credential storage.

The transport isolation design also follows the [p11-kit configuration model](https://p11-glue.github.io/p11-glue/p11-kit/manual/pkcs11-conf.html). Copied library load paths alone do not control optional module loading.
