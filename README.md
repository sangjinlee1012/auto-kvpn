# auto-kvpn

A small macOS menu bar app that keeps a KAIST KVPN connection requested until you explicitly disconnect. It uses OpenConnect for the tunnel and the KAIST sign-in portal for authentication.

**Version 0.2.2 is a local installation candidate.** The native build and offline tests are available. Real gateway sign-in, ten-hour renewal, sleep recovery and dock changes still require verification on the installed app. Do not assume an uninterrupted connection while moving.

## What it does

- Shows connection, recovery, waiting and action-needed states in the menu bar. When you must act, the menu says why and offers the matching button, such as opening the Full Disk Access settings.
- Sends a macOS notification only when you must act, or when the VPN has been down for five minutes while the Mac is online. Recoveries it finishes alone stay silent.
- Renews at the gateway's session limit, capped at ten hours. If the gateway provides no limit, ten hours is an estimate.
- Keeps connection intent across sleep, network loss and app restart.
- Reuses a live session when possible. Fresh sign-ins are limited to three per hour.
- Reads a fresh verification SMS from Messages when macOS permission and iPhone forwarding allow it. Manual entry is available in the menu.
- Keeps passwords in the login Keychain. The app never stores or receives your Mac administrator password.
- Installs temporary VPN DNS without changing the DNS saved for Wi-Fi or Ethernet.

The project is independent of KAIST and is not the official KVPN client.

## Requirements

- A working KAIST VPN account and a locally built app for this Mac. Current development and offline testing use Apple silicon and macOS 27. Other macOS versions and Intel Macs are not yet qualified.
- Apple's Command Line Tools with Swift 6 and Homebrew's `python3` and `openconnect`.
- For automatic SMS: Messages on the Mac, iPhone SMS forwarding, a recent KVPN code message and Full Disk Access for Auto KVPN.
- Administrator authorization during installation. Routine Connect and Disconnect do not use `sudo`.

No paid Apple Developer Program membership is required. The installer creates a local code-signing certificate named **Auto KVPN Local Signing** in your login Keychain once, and every build is signed with it. macOS remembers Full Disk Access and Keychain trust by that identity, so updates keep them. If the certificate is deleted, the next install creates a new one and both permissions must be granted again. The app is not notarized for general distribution.

## Build and install

Install prerequisites if needed:

```sh
xcode-select --install
brew install python openconnect
```

Clone, test and install as your normal user:

```sh
git clone https://github.com/sangjinlee1012/auto-kvpn.git
cd auto-kvpn
./scripts/test.sh
./scripts/install.sh
```

The installer creates the signing certificate if it is missing, builds the app and installs it. To update, pull and run the installer again. The first build may show a macOS dialog asking whether `codesign` may use the key **Auto KVPN Local Signing**. Choose **Always Allow** and enter your Mac login password in that macOS dialog. The installer then asks `sudo` for administrator authorization directly. Do not put that password in a configuration file, shell command, chat or the app's account form. Quit the old terminal reconnect tool and disconnect any existing OpenConnect session before installing. Use only one VPN client at a time.

The installer creates:

| Location | Purpose |
| --- | --- |
| `/Applications/AutoKVPN.app` | Menu app, command client, authentication worker and help |
| `/Library/PrivilegedHelperTools/local.auto-kvpn` | Root-owned helper and private copy of OpenConnect with its libraries |
| `/Library/LaunchDaemons/local.auto-kvpn.helper.plist` | Starts and supervises the system helper |
| `~/Library/LaunchAgents/local.auto-kvpn.app.plist` | Starts the menu app after login and restarts it after a crash |
| `~/.local/bin/auto-kvpn` | Command-line link |

Add `~/.local/bin` to your shell's `PATH` if it is not already there. Homebrew updates do not change the installed root runtime. Rebuild and reinstall to update that copy and its snapshot of macOS root certificates. The transport requires the macOS `sandbox-exec` command. Apple has deprecated that command, so a future macOS release may require a different transport isolation design.

## First connection

1. Open **Auto KVPN** in Applications. Click its menu bar icon and choose **Account Settings…**.
2. Save your KAIST ID, KAIST password and realm. This form is never asking for the Mac administrator password. Existing terminal-tool credentials are not automatically imported.
3. To enable automatic codes, add **Auto KVPN** to **System Settings → Privacy & Security → Full Disk Access**. Quit and reopen the app after changing permission. iPhone SMS forwarding must also be enabled.
4. Choose **Connect**. If automatic reading is unavailable, choose **Enter Verification Code…** and enter the fresh SMS code.
5. Check that the icon becomes a checked shield and the menu reports a VPN address.

Allow notifications when macOS asks, so Auto KVPN can tell you when it needs a code or a setting. **About Auto KVPN** in the menu shows the installed version and commit.

Connect always enables automatic renewal. There is no single-session mode. **Disconnect** turns the request off until you choose Connect again. Closing the menu has no effect. **Quit and Disconnect** stops the request and quits the app.

## Daily use and automation

```sh
auto-kvpn connect
auto-kvpn status
auto-kvpn status --json
auto-kvpn logs
auto-kvpn disconnect
```

Connect is idempotent and launches the installed app if necessary. A successful command means the request was accepted. Check status to determine whether a tunnel is configured or the app needs a code or account correction. The JSON status includes connection intent, state, explanation, next attempt and tunnel information. No password, cookie or verification code is returned.

Agents running as your Mac user can use these same commands without a new administrator prompt. This does not grant permission to access remote machines. Any separate host-access authorization still applies.

The menu shows the next renewal, VPN address and recent state changes. It does not continuously collect traffic statistics. Events are limited to the latest 100 entries in the app's memory and disappear when it exits.

## Sleep, outages and limitations

Auto KVPN does not prevent sleep or renew while the Mac is asleep. Wake and network-change events trigger recovery. Transport failure retries use delays of 2, 5, 10, 20 and at most 30 seconds. OpenConnect also performs bounded transport retries. Fresh sign-in has a separate three-per-hour limit, retained across app restarts. Invalid credentials, a conflicting account session or an unexpected sign-in page require attention instead of repeated SMS requests.

A usable network interface is not proof of working internet. Captive portals require browser sign-in. The gateway, account, SMS forwarding and macOS permissions must work. A connected icon means the tunnel is configured, not that every remote host or application session is healthy. Failure detection may take tens of seconds. Existing SSH, transfers or downloads can fail while switching networks.

This version supports IPv4 and rejects IPv6 tunnel addresses or excluded-route configurations. It uses OpenConnect's experimental `nc` protocol. It is not a traffic kill switch. It starts after login, not before login. Gateway changes can break authentication. A new sign-in will not silently replace a session already active on another device.

## Troubleshooting and removal

- **Action needed:** read the menu explanation and use the button below it, such as **Open Full Disk Access Settings…** or **Account Settings…**. Then use **Retry Now**.
- **Waiting for internet:** restore Wi-Fi/Ethernet and complete any captive portal. Do not repeatedly request new SMS codes.
- **Helper unavailable:** rerun the installer and inspect the service with `launchctl print system/local.auto-kvpn.helper`.
- **Connected, but KAIST hosts are unreachable:** run `auto-kvpn status --json`. A working tunnel reports a `utun` interface and a VPN address under `tunnel`. Empty values mean the network setup did not run. Rebuild and reinstall the current version.
- **Codes not read automatically:** the menu names the cause: Full Disk Access is off, Messages has no texts (iPhone Text Message Forwarding is off), no KVPN code text arrived in the last 30 days, or two fresh codes arrived. Enter the code by hand meanwhile. After one hand-entered code, later codes are read automatically.
- **The saved password cannot be used after an update:** open Account Settings and save the password again. The app replaces the old Keychain item.
- **DNS disappeared after the old tool:** restore the DNS required by your network. For an office network that requires KAIST DNS, the addresses may be `143.248.1.177` and `143.248.2.177`. Auto KVPN does not automatically impose those settings on other networks.

Remove the installed app and services:

```sh
./scripts/uninstall.sh
```

Removal keeps `~/Library/Application Support/auto-kvpn/preferences.json` and the Keychain item named **Auto KVPN KAIST password** with service `local.auto-kvpn`. Remove those separately if you also want to forget the account. Legacy terminal-tool files and its `kvpn` Keychain entry are separate and are not deleted.

See [architecture and security](docs/architecture.md) for ownership and [development](docs/development.md) for tests and release checks. The app includes offline [usage help](docs/usage.html).

## License and acknowledgments

The project is MIT licensed. Its authentication flow derives from [choidjkaist/kvpn](https://github.com/choidjkaist/kvpn) and [predict-woo/kaist-openconnect](https://github.com/predict-woo/kaist-openconnect). Attribution is preserved in [LICENSE](LICENSE).

OpenConnect and its dependencies have their own licenses. The build copies your locally installed runtime for local use. This repository does not distribute those binaries. See [OpenConnect](https://www.infradead.org/openconnect/) and your Homebrew packages for source and licensing before redistributing a bundled app.
