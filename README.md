# auto-kvpn

[![Checks](https://github.com/sangjinlee1012/auto-kvpn/actions/workflows/checks.yml/badge.svg)](https://github.com/sangjinlee1012/auto-kvpn/actions/workflows/checks.yml)

Auto KVPN keeps a Mac on the KAIST VPN (KVPN). Choose **Connect** once, and it signs in, renews the session and restores the connection after sleep and network moves until you choose **Disconnect**. It can read the SMS code that your iPhone forwards to Messages on this Mac, so a renewal at night can finish without you.

It is for KAIST members who reach KAIST hosts from a Mac, such as over SSH, and do not want to reconnect and type codes by hand. It lives in the menu bar, in the Dock with a status window, or both, and offers an `auto-kvpn` command for scripts and AI coding agents.

**Status:** maintained. Release 1.1.0 is tested live on macOS 27 with Apple silicon. [Compatibility](docs/user/compatibility.md) says what is tested, how, and when KAIST's sign-in last worked.

Auto KVPN is an independent project. It is not affiliated with or endorsed by KAIST. It uses [OpenConnect](https://www.infradead.org/openconnect/) and KAIST's web sign-in.

## What it needs

- A Mac. Auto KVPN is developed and used on macOS 27 with Apple silicon. Other macOS versions and Intel Macs are untested: see [compatibility](docs/user/compatibility.md).
- A KAIST VPN account. Check that unattended use fits KAIST's rules for your VPN account.
- For automatic SMS codes: an iPhone with **Text Message Forwarding** to this Mac, and Full Disk Access for Auto KVPN. Without them you type each code, from the text or from an email that KAIST sends instead. [What these grant](docs/user/usage.md#first-connection).
- Apple's Command Line Tools and Homebrew, because the app is built and signed on your Mac. No paid Apple Developer membership is needed. There is no prebuilt download.

## Install

```sh
xcode-select --install
brew install python openconnect pandoc
git clone https://github.com/sangjinlee1012/auto-kvpn.git
cd auto-kvpn
./scripts/install.sh
```

The installer asks once for your Mac administrator password, in Terminal. Auto KVPN then opens **Setup**: save your KAIST account and choose **Connect**. The [installation guide](docs/user/installation.md) has the details, upgrades and removal.

## Guides

| What you need | Guide |
| --- | --- |
| Install, upgrade or remove the app | [Installation](docs/user/installation.md) |
| Connect for the first time, use the menu, commands and renewal, fix a problem | [Using Auto KVPN](docs/user/usage.md) |
| Understand every state, message and button in the status | [Reading the status](docs/user/status.md) |
| Read the history, Activity and performance | [History, Activity and performance](docs/user/status-details.md) |
| Understand automatic recovery and its limits | [Failure and recovery model](docs/user/recovery.md) |
| Check what Auto KVPN is tested on, and who maintains it | [Compatibility and maintenance](docs/user/compatibility.md) |
| Work on the project | [Development](docs/developer/development.md), [Releasing](docs/developer/releasing.md), [Live checks](docs/developer/live-checks.md) |
| Understand how it is built and what it must do | [Architecture](docs/architecture/README.md), in the twelve chapters of arc42 |

[CHANGELOG.md](CHANGELOG.md) lists the changes of each version, and each of the [releases](https://github.com/sangjinlee1012/auto-kvpn/releases) says which live checks it has passed.

## Limits

- A green shield means the tunnel is up and a KAIST DNS check through it answered. It does not prove that your SSH host is reachable.
- Sleep, network moves, renewals and upgrades can break open SSH sessions and transfers, even when the tunnel comes back.
- It cannot renew while the Mac is asleep or logged out. A renewal takes the VPN offline for about a minute.
- There is no automatic updater. You upgrade by pulling the repository and running the installer again.
- It depends on KAIST's sign-in pages, which KAIST can change, on iPhone forwarding for automatic codes, and on OpenConnect's experimental `nc` protocol (Juniper Network Connect), which KAIST's Ivanti gateway accepts.

[Limits](docs/user/usage.md#limits) in the usage guide lists them all.

## Problems and contributions

Read [troubleshooting](docs/user/usage.md#troubleshooting) first. Report a reproducible problem through [GitHub Issues](https://github.com/sangjinlee1012/auto-kvpn/issues), with the version, the macOS version, what you expected and what happened. Review diagnostics before sharing them. Never post passwords, cookies, SMS codes or the Messages database. There is no guaranteed response time.

A change includes its tests and documentation. The [development guide](docs/developer/development.md) explains the tools, the offline checks, the build and the release.

## License

MIT licensed. The authentication flow derives from [choidjkaist/kvpn](https://github.com/choidjkaist/kvpn) and [predict-woo/kaist-openconnect](https://github.com/predict-woo/kaist-openconnect), both MIT licensed. [LICENSE](LICENSE) keeps their copyright notice.

OpenConnect and its dependencies have their own licenses. The build copies the locally installed OpenConnect into the app for local use, and this repository distributes no binaries. Review [OpenConnect's licensing](https://www.infradead.org/openconnect/) before redistributing a build.
