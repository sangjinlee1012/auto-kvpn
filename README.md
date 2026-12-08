# auto-kvpn

Auto KVPN keeps a Mac on the KAIST VPN (KVPN). Choose **Connect** once, and it signs in, renews the session and restores the connection after sleep and network moves until you choose **Disconnect**. It can read the SMS code that your iPhone forwards to Messages on this Mac, so a renewal at night can finish without you.

It is for KAIST members who reach KAIST hosts from a Mac, such as over SSH, and do not want to reconnect and type codes by hand. It lives in the menu bar, in the Dock with a status window, or both, and offers an `auto-kvpn` command for scripts and AI coding agents.

Auto KVPN is an independent project. It is not affiliated with or endorsed by KAIST. It uses [OpenConnect](https://www.infradead.org/openconnect/) and KAIST's web sign-in.

## What it needs

- A Mac. Auto KVPN is developed and used on macOS 27 with Apple silicon. Other macOS versions and Intel Macs are untested.
- A KAIST VPN account. Check that unattended use fits KAIST's rules for your VPN account.
- For automatic SMS codes: an iPhone with **Text Message Forwarding** to this Mac, and Full Disk Access for Auto KVPN. Without them you type each code. [What these grant](docs/usage.md#first-connection).
- Apple's Command Line Tools and Homebrew, because the app is built and signed on your Mac. No paid Apple Developer membership is needed. There is no prebuilt download.

## Install

```sh
xcode-select --install
brew install python openconnect pandoc
git clone https://github.com/sangjinlee1012/auto-kvpn.git
cd auto-kvpn
./scripts/install.sh
```

The installer asks once for your Mac administrator password, in Terminal. Auto KVPN then opens **Setup**: save your KAIST account and choose **Connect**. The [installation guide](docs/installation.md) has the details, upgrades and removal.

## Guides

| What you need | Guide |
| --- | --- |
| Install, upgrade or remove the app | [Installation](docs/installation.md) |
| Connect for the first time, read the status, fix a problem | [Using Auto KVPN](docs/usage.md) |
| Read the history, Activity and performance | [History, Activity and performance](docs/status-details.md) |
| Understand automatic recovery and its limits | [Failure and recovery model](docs/recovery.md) |
| Work on the project | [Development and verification](docs/development.md) |
| Check the installed app on a real network | [Live checks](docs/live-checks.md) |
| See what the program must do | [Requirements](docs/requirements/index.md) |
| Understand the processes, privileges and data | [Architecture and security](docs/architecture.md) |
| Understand the root helper, its protocol and its routes | [The root helper](docs/helper.md) |

[CHANGELOG.md](CHANGELOG.md) lists the changes of each version, and each of the [releases](https://github.com/sangjinlee1012/auto-kvpn/releases) says which live checks it has passed.

## Limits

- A green shield means the tunnel is up and a KAIST DNS check through it answered. It does not prove that your SSH host is reachable.
- Sleep, network moves, renewals and upgrades can break open SSH sessions and transfers, even when the tunnel comes back.
- It cannot renew while the Mac is asleep or logged out. A renewal takes the VPN offline for about a minute.
- There is no automatic updater. You upgrade by pulling the repository and running the installer again.
- It depends on KAIST's sign-in pages, which KAIST can change, on iPhone forwarding for automatic codes, and on OpenConnect's experimental `nc` protocol (Juniper Network Connect), which KAIST's Ivanti gateway accepts.

[Limits](docs/usage.md#limits) in the usage guide lists them all.

## Problems and contributions

Read [troubleshooting](docs/usage.md#troubleshooting) first. Report a reproducible problem through [GitHub Issues](https://github.com/sangjinlee1012/auto-kvpn/issues), with the version, the macOS version, what you expected and what happened. Review diagnostics before sharing them. Never post passwords, cookies, SMS codes or the Messages database. Report a security problem privately through [Security advisories](https://github.com/sangjinlee1012/auto-kvpn/security/advisories/new), not in an issue. There is no guaranteed response time.

A change includes its tests and documentation. The [development guide](docs/development.md) explains the tools, the offline checks, the build and the release.

## License

MIT licensed. The authentication flow derives from [choidjkaist/kvpn](https://github.com/choidjkaist/kvpn) and [predict-woo/kaist-openconnect](https://github.com/predict-woo/kaist-openconnect), both MIT licensed. [LICENSE](LICENSE) keeps their copyright notice.

OpenConnect and its dependencies have their own licenses. The build copies the locally installed OpenConnect into the app for local use, and this repository distributes no binaries. Review [OpenConnect's licensing](https://www.infradead.org/openconnect/) before redistributing a build.
