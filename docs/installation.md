# Install, upgrade and remove Auto KVPN

For account setup and everyday use, see [Using Auto KVPN](usage.md).

## Requirements

- A KAIST VPN account and a local build for this Mac. Development uses Apple silicon and macOS 27. Other macOS versions and Intel Macs are not yet live-qualified. The app records the build Mac's OS version as its minimum deployment version.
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

If Command Line Tools are already installed, macOS says so. Then clone this repository to build the current candidate on its default branch, `main`:

```sh
git clone https://github.com/sangjinlee1012/auto-kvpn.git
cd auto-kvpn
./scripts/test.sh
./scripts/install.sh
```

Run the installer as your normal Mac user, without putting `sudo` before it. It builds the checked-out source, checks the packaged runtime, then asks `sudo` to install the helper. Terminal shows no characters while you type the administrator password. The app never receives that password.

Each of the four installer stages shows the current operation and the percentage of operations completed in that stage. Each operation counts once, regardless of its duration. A terminal shows elapsed time during long build operations. Redirected output and dumb terminals get plain milestone lines. `NO_COLOR` disables color. A failed build names the operation and shows recent diagnostics. Each run replaces `build/install.log`.

On the first build, macOS may separately ask whether `codesign` may use **Auto KVPN Local Signing**. Enter your login password in that macOS dialog and choose **Always Allow** if you want unattended future builds. The installer creates this local signing identity in the login Keychain. It needs no Apple Developer Program membership. Preserve this identity for subsequent builds on this Mac. The app is not notarized for general distribution.

The installer opens **Setup** when your KAIST account or system helper needs attention. If setup is ready, it opens the status panel at the menu bar shield. Save your KAIST account and choose **Connect** to make your first connection. Follow [First connection](usage.md#first-connection) for manual and automatic SMS.

For command-line use, add the command directory to your shell's PATH. Put this line in your shell configuration, such as `~/.zshrc`, then open a new terminal:

```sh
export PATH="$HOME/.local/bin:$PATH"
```

## Upgrade

Read the [changelog](../CHANGELOG.md) first. In your existing clone, check for local edits before moving to the current candidate on `main`:

```sh
git status --short
git switch main
git pull --ff-only
./scripts/test.sh
./scripts/install.sh
```

If Git reports local modifications, preserve or commit them before switching. A fast-forward-only pull stops if your branch has diverged. Review the branch before building. **About Auto KVPN** identifies the installed commit and whether the build included local changes.

The installer builds before stopping the installed app. Installing restarts the VPN transport, so SSH sessions, transfers and downloads may be interrupted. Choose a suitable time. The account, Keychain password and saved Connect/Disconnect choice are preserved. From 0.3.17 the installed helper hands its working session to the new one, so the VPN reconnects without a sign-in or SMS code. An upgrade from an earlier version signs in once. Version 0.3.4 removes the earlier hourly sign-in quota. It reads the existing account and intent, then saves settings format 2. Older releases cannot read that format. Keep a backup before downgrading. The status panel shows what happens next. If the VPN was requested, follow the sign-in progress there. If it was off, choose **Connect** when ready. KAIST may still report a session left by a failed logout. Choose **Replace Other Session** if that session can be disconnected.

The same signing identity is intended to preserve privacy and Keychain access. macOS may still ask again for Keychain access after each rebuild, because the locally signed app has no Apple Team ID. The app checks access as soon as it reconnects after an upgrade. If the panel shows **Allow Keychain Access**, choose it while the tunnel keeps working, then choose **Always Allow**. Check **Settings → Setup** after an upgrade for other permissions. If the signing identity or its private key is lost, fix that in Keychain Access, rebuild, then grant Full Disk Access and review Keychain access when requested. Follow the [password recovery guidance](usage.md#troubleshooting) if saving fails. A failed update never deletes the previous password automatically. Never store the Mac password in a configuration file or script.

The app and helper are installed together. Their internal protocol versions must match. **Open Installation Help** means to rerun the installer, not just restart the helper. The command below reports the running app, helper and copied OpenConnect versions:

```sh
auto-kvpn status --json
```

Homebrew updates do not replace the root-owned OpenConnect copy. Rebuild and reinstall to update it and the certificate snapshot. If Homebrew removes or changes the Python interpreter used by the app, rebuild and reinstall to record its new path.

### Failed upgrades and downgrades

A failure while replacing the system payload restores the previous app, helper and service definition and attempts to restart the previous service. The user installer also attempts to restart the installed app after a failure. Read its error before assuming service is restored. Build and installation output is saved in `build/install.log` in the source checkout.

If recovery fails, the installer reports the retained staging directory under `/Library/PrivilegedHelperTools/auto-kvpn-install.*`. Do not delete it until recovery is complete. Rerunning the installer is the normal recovery path. If the system payload installed successfully but the login item could not start, fix the reported error and rerun installation. Power loss or a forced process kill cannot run the rollback handler. Those cases may require reinstalling from the checkout or recovering the retained files with administrator assistance.

There is no one-click downgrade. Check the selected tag's settings format and platform requirements and keep a preferences backup. Versions from 0.3.1 onward refuse to overwrite unreadable or newer preferences. The 0.3.15 Activity upgrade preserves earlier entries and adds renewal details. Older builds leave the upgraded database intact. Reinstall 0.3.15 or later to display or update that history.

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
| `~/Library/Application Support/auto-kvpn/preferences.json` | Account name, realm, connection choice and format version. No password, cookie or SMS code. |
| `~/Library/Preferences/local.auto-kvpn.app.plist` | Menu bar icon style, display refresh interval and Settings window restoration. No credentials. |
| Login Keychain | KAIST password and the separate local signing identity |

Live measurements and recent diagnostic messages reset with the app. Saved Activity remains in the local database. The root route journal is temporary recovery state under `/var/run/auto-kvpn-helper`. Saved Wi-Fi/Ethernet DNS is not an Auto KVPN setting and is never rewritten.
