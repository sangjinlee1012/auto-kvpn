# Install, upgrade and remove Auto KVPN

For account setup and everyday use, see [Using Auto KVPN](usage.md).

## Requirements

- A KAIST VPN account and a local build for this Mac. Auto KVPN is developed and used on macOS 27 with Apple silicon. Other macOS versions and Intel Macs are untested. The app records the build Mac's OS version as its minimum deployment version.
- Apple's Command Line Tools with Swift 6, Homebrew Python 3.10 or newer, OpenConnect and Pandoc. Pandoc generates the offline help during the build. It is not part of the running app.
- For automatic SMS, Messages on the Mac, iPhone Text Message Forwarding, a recent KVPN message and Full Disk Access for Auto KVPN.
- Administrator authorization for installation, removal or helper repair. Routine Connect and Disconnect need no administrator prompt.

Use one VPN client at a time. Disconnect Ivanti and stop any terminal-based OpenConnect before installing. The installer rejects another OpenConnect process. It cannot reliably detect every VPN product.

## Install

Install [Homebrew](https://brew.sh/) first if it is not available. Install the build prerequisites in Terminal:

```sh
xcode-select --install
brew install python openconnect pandoc
```

If Command Line Tools are already installed, macOS says so. Then clone this repository and install from its default branch, `main`, which holds the latest release and any changes since:

```sh
git clone https://github.com/sangjinlee1012/auto-kvpn.git
cd auto-kvpn
./scripts/test.sh
./scripts/install.sh
```

Build from a clone, not from a downloaded archive, because the version comes from the repository's release tags. A build of a release tag is named by it, such as 1.0.0, and a build of a later commit adds the commits since, such as 1.0.0+3.g1a2b3c4. To build exactly a release, run `git switch --detach v1.0.0`, with that release's tag, before installing. A clone without tags stops with a message that says to run `git fetch --tags`.

Run the installer as your normal Mac user, without putting `sudo` before it. It builds the checked-out source, checks the packaged runtime, then asks `sudo` to install the helper. Terminal shows no characters while you type the administrator password. The app never receives that password.

Each of the four installer stages shows the current operation and the percentage of operations completed in that stage. Each operation counts once, regardless of its duration. A terminal shows elapsed time during long build operations. Redirected output and dumb terminals get plain milestone lines. `NO_COLOR` disables color. A failed build names the operation and shows recent diagnostics. Each run replaces `build/install.log`.

On the first build, macOS may separately ask whether `codesign` may use **Auto KVPN Local Signing**. Enter your login password in that macOS dialog and choose **Always Allow** if you want unattended future builds. The installer creates this local signing identity in the login Keychain. It needs no Apple Developer Program membership. Preserve this identity for subsequent builds on this Mac. The app is not notarized for general distribution.

After each installation the app opens **Setup**, the list of what it needs from this Mac and your iPhone. Save your KAIST account and choose **Connect** to make your first connection. Follow [First connection](usage.md#first-connection) for manual and automatic SMS.

For command-line use, add the command directory to your shell's PATH. Put this line in your shell configuration, such as `~/.zshrc`, then open a new terminal:

```sh
export PATH="$HOME/.local/bin:$PATH"
```

## Upgrade

Read the [changelog](../CHANGELOG.md) first. In your existing clone, check for local edits before moving to the latest `main`:

```sh
git status --short
git switch main
git pull --ff-only
./scripts/test.sh
./scripts/install.sh
```

If Git reports local modifications, preserve or commit them before switching. A fast-forward-only pull stops if your branch has diverged. Review the branch before building. **About Auto KVPN** names the installed version, the commit and whether the build included local changes.

The installer builds before stopping the installed app. Installing restarts the VPN transport, so SSH sessions, transfers and downloads may be interrupted. Choose a suitable time. The account, Keychain password and saved Connect/Disconnect choice are kept. An installed version of 0.3.17 or later hands its working session to the new helper, so the VPN reconnects without a sign-in or SMS code. An upgrade from an older version signs in once. The status, in the panel or the window, shows what happens next. If the VPN was requested, follow the sign-in progress there. If it was off, choose **Connect** when ready. KAIST may still report a session left by a failed logout. Choose **Replace Other Session** if that session can be disconnected.

The same signing identity keeps Full Disk Access across builds. macOS may still ask again for Keychain access after each rebuild, because the locally signed app has no Apple Team ID. The app checks access as soon as it reconnects after an upgrade. If the panel's readiness line shows a **KAIST password** problem, choose **Open Account Settings…**, then **Allow Keychain Access…** while the tunnel keeps working, then **Always Allow**. Setup, which opens after each installation, lists the other permissions. If the signing identity or its private key is lost, fix that in Keychain Access, rebuild, then grant Full Disk Access and review Keychain access when requested. Follow the [password recovery guidance](usage.md#troubleshooting) if saving fails. A failed update never deletes the previous password automatically. Never store the Mac password in a configuration file or script.

The app and helper are installed together. Their internal protocol versions must match. **Open Installation Help** means to rerun the installer, not just restart the helper. The command below reports the running app, helper and copied OpenConnect versions:

```sh
auto-kvpn status --json
```

Homebrew updates do not replace the root-owned OpenConnect copy. Rebuild and reinstall to update it and the certificate snapshot. If Homebrew removes or changes the Python interpreter used by the app, rebuild and reinstall to record its new path.

### Failed upgrades and downgrades

A failure while replacing the system payload restores the previous app, helper and service definition and attempts to restart the previous service. The user installer also attempts to restart the installed app after a failure. Read its error before assuming service is restored. Build and installation output is saved in `build/install.log` in the source checkout.

If recovery fails, the installer reports the retained staging directory under `/Library/PrivilegedHelperTools/auto-kvpn-install.*`. Do not delete it until recovery is complete. Rerunning the installer is the normal recovery path. If the system payload installed successfully but the login item could not start, fix the reported error and rerun installation. Power loss or a forced process kill cannot run the rollback handler. Those cases may require reinstalling from the checkout or recovering the retained files with administrator assistance.

There is no one-click downgrade. Check the selected tag's settings format and platform requirements, and keep a backup of `preferences.json`. Releases before 1.0.0 cannot read the current settings format, 2.1, and releases from 0.3.1 refuse to overwrite settings they cannot read. Releases before 0.3.15 leave saved Activity intact but cannot show its renewal details.

## Uninstall

Choose **Settings → Setup → Remove Auto KVPN…**, or run this in the source checkout:

```sh
./scripts/uninstall.sh
```

Removal stops the helper and removes the app, helper payload, transport log, launchd definitions and command link. It refuses to erase installation files while the helper is still unloading or its route journal shows incomplete cleanup. Follow the reported recovery step and retry. Do not simply drag the app to Trash, because that leaves the privileged helper installed.

Removal retains the account preferences, display refresh preference and the Keychain item. It also retains saved Activity and the local signing identity so a later installation can use it. To remove the account and saved Activity completely after removal:

1. In Finder, use **Go → Go to Folder…** and open `~/Library/Application Support/auto-kvpn`. Remove that folder.
2. In Keychain Access, delete **Auto KVPN KAIST password**, whose service is `local.auto-kvpn`. Each saved account can have its own item.
3. Remove Auto KVPN's Full Disk Access entry in System Settings if it remains.

To reset the retained display preferences after removal, run:

```sh
defaults delete local.auto-kvpn.app
```

The signing identity is not the KAIST password. Keep it if you may reinstall. Legacy `kvpn` terminal-tool files and Keychain entries are separate and are not deleted by this uninstaller.

## Installed files and retained data

| Location | Purpose |
| --- | --- |
| `/Applications/AutoKVPN.app` | Menu app, command, authentication worker, generated offline guides and license |
| `/Library/PrivilegedHelperTools/local.auto-kvpn` | Root-owned helper, OpenConnect, libraries, certificates, removal script and version metadata |
| `/Library/LaunchDaemons/local.auto-kvpn.helper.plist` | Supervises the helper |
| `/Library/Logs/auto-kvpn/transport.log` | The helper's redacted record of OpenConnect messages and its network steps. Readable by administrators. At most two 1 MiB files. No cookie, code, password, user name or phone number. Removed with the app. |
| `~/Library/LaunchAgents/local.auto-kvpn.app.plist` | Starts the app after login and unexpected exits |
| `~/.local/bin/auto-kvpn` | Link to the installed command |
| `~/Library/Application Support/auto-kvpn/activity.sqlite3` | On-device connection activity. Up to 30 days and 1,000 entries. Clear it from Settings → Activity. |
| `~/Library/Application Support/auto-kvpn/preferences.json` | Account name, realm, connection choice, the **Automatic SMS** setting and format version. No password, cookie or SMS code. |
| `~/Library/Preferences/local.auto-kvpn.app.plist` | Where the app is shown, the status icon style, the display refresh interval, the status window's place and Settings window restoration. No credentials. |
| Login Keychain | KAIST password and the separate local signing identity |

Live measurements and recent diagnostic messages reset with the app. Saved Activity remains in the local database. The root route journal is temporary recovery state under `/var/run/auto-kvpn-helper`. Saved Wi-Fi/Ethernet DNS is not an Auto KVPN setting and is never rewritten.
