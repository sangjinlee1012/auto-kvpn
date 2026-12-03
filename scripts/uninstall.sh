#!/bin/bash
# Stop Auto KVPN and remove installed executables. User preferences and Keychain entries remain.
set -euo pipefail
[[ $EUID != 0 ]] || { echo 'Run as your normal Mac user.' >&2; exit 1; }
uid=$(id -u)
if [[ -e /Applications/AutoKVPN.app ]]; then
    installed_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' /Applications/AutoKVPN.app/Contents/Info.plist)
    [[ $installed_id == local.auto-kvpn.app ]] || { echo 'An unrelated app occupies the installation path.' >&2; exit 1; }
fi
/Applications/AutoKVPN.app/Contents/MacOS/auto-kvpn disconnect 2>/dev/null || true
launchctl bootout "gui/$uid/local.auto-kvpn.app" 2>/dev/null || true
pkill -u "$uid" -f '^/Applications/AutoKVPN.app/Contents/MacOS/AutoKVPN( |$)' 2>/dev/null || true
sudo /bin/launchctl bootout system/local.auto-kvpn.helper 2>/dev/null || true
sudo /bin/rm -rf /Applications/AutoKVPN.app /Library/PrivilegedHelperTools/local.auto-kvpn
sudo /bin/rm -f /Library/LaunchDaemons/local.auto-kvpn.helper.plist
rm -f "$HOME/Library/LaunchAgents/local.auto-kvpn.app.plist"
if [[ $(readlink "$HOME/.local/bin/auto-kvpn" || true) == /Applications/AutoKVPN.app/Contents/MacOS/auto-kvpn ]]; then
    rm "$HOME/.local/bin/auto-kvpn"
fi
printf 'Auto KVPN removed. Account preferences and Keychain password were kept.\n'
