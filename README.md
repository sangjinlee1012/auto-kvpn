# auto-kvpn

Auto KVPN is a small macOS app for KAIST KVPN that lives in the menu bar, in the Dock with a status window, or both. Choose **Connect** once. It keeps trying to restore and renew the connection until you choose **Disconnect**. It uses OpenConnect and KAIST's web sign-in, and can read verification codes from Messages.

**The current version, 0.3.17, is an installation candidate on `main`.** Version 1.0.0 follows the [live checks](docs/development.md#live-checks): requested and unattended renewals, sleep and network moves on the installed app. See the [changelog](CHANGELOG.md) and [releases](https://github.com/sangjinlee1012/auto-kvpn/releases). Auto KVPN is an independent project.

## Start here

| What you need | Guide |
| --- | --- |
| Install on this Mac | [Requirements and installation](docs/installation.md#install) |
| Update an existing installation | [Upgrade and recovery](docs/installation.md#upgrade) |
| Set up the account and automatic SMS | [First connection](docs/usage.md#first-connection) |
| Understand the icon, commands or a failure | [Using Auto KVPN](docs/usage.md) |
| Read the history, Activity and performance | [History, Activity and performance](docs/status-details.md) |
| Remove the app and understand retained data | [Uninstall](docs/installation.md#uninstall) |
| Understand automatic recovery and its limits | [Failure and recovery model](docs/recovery.md) |
| Work on the project | [Development and verification](docs/development.md) |
| See what the program must do | [Requirements](docs/requirements/index.md) |
| Understand privileges and network changes | [Architecture and security](docs/architecture.md) |
| Understand the root helper, its protocol and its routes | [The root helper](docs/helper.md) |

Installation builds and signs the app locally. It needs Apple's Swift Command Line Tools, Homebrew dependencies and one administrator authorization. No paid Apple Developer Program membership is required. There is no notarized binary download or automatic updater.

## What to expect

- A shield icon shows **Off**, **Connecting**, **Waiting**, **Action required** or **Connected**. The menu explains failures and offers the relevant action.
- A working session is never ended early. When KAIST ends it at expiry, Auto KVPN signs in again without a logout. **Renew Session…** in the status panel replaces a working session at once, with a logout first. An upgrade or reinstall keeps the session, so no new SMS code is needed. Saved Activity records renewal and logout outcomes. Recovery reuses a valid session before requesting a fresh SMS code. A failed or interrupted sign-in after an SMS request pauses with an immediate Retry Now action.
- The KAIST password lives in your login Keychain. Auto KVPN never receives or stores your Mac administrator password. Automatic SMS requires Text Message Forwarding and Full Disk Access.
- The helper changes connection-owned routes and temporary DNS. It never rewrites saved Wi-Fi or Ethernet DNS. The gateway decides split versus full routing.
- The live status panel and status window update connection changes immediately. Statistics refresh every five seconds while open, configurable in Settings.
- History covers 15 minutes, 1 hour, 6 hours or 24 hours. Click the bar to inspect a time. Performance includes an optional comparison of VPN and direct route delay. No traffic capture or telemetry.
- After initial setup, agents running as your Mac user use the same installed controller through the `auto-kvpn` command.

A healthy icon confirms a configured tunnel and a successful KAIST DNS check. It does not prove that your particular SSH host is reachable. Sleep, network changes and upgrades can interrupt application connections. Read the [limits](docs/usage.md#limits) before relying on unattended access.

## Problems and contributions

Read [troubleshooting](docs/usage.md#troubleshooting) first. Report reproducible problems through [GitHub Issues](https://github.com/sangjinlee1012/auto-kvpn/issues), with the version, macOS version, expected behavior and what happened. Review diagnostics before sharing them. Never post credentials, cookies, SMS codes or the Messages database. There is no guaranteed support response time.

Changes should include the affected tests and documentation. The [development guide](docs/development.md) explains the project's tools, the offline checks, the local build and the live checks a release needs.

## License and acknowledgments

MIT licensed. The authentication flow derives from [choidjkaist/kvpn](https://github.com/choidjkaist/kvpn) and [predict-woo/kaist-openconnect](https://github.com/predict-woo/kaist-openconnect). Attribution is preserved in [LICENSE](LICENSE).

OpenConnect and its dependencies have separate licenses. Builds copy a locally installed runtime for local use. This repository does not distribute those binaries. Review [OpenConnect's licensing](https://www.infradead.org/openconnect/) and the bundled dependencies before redistribution.
