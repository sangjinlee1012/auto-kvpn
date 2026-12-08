#!/bin/bash
# Remove the installed app, its system helper and the user's login item, as administrator.
# Used by ./scripts/uninstall.sh and by Settings → Setup → Remove Auto KVPN… in the app, which runs the copy inside
# the protected helper directory. The KAIST account settings and the Keychain password stay.
#
# Usage: sudo uninstall-system.sh USER_UID
set -euo pipefail
if [[ $EUID != 0 || $# != 1 || ! $1 =~ ^[0-9]+$ || $1 -lt 501 ]]; then
    echo 'Usage: uninstall-system.sh USER_UID (as administrator)' >&2
    exit 1
fi
owner_uid=$1
user=$(/usr/bin/id -un "$owner_uid")
user_home=$(/usr/bin/dscl . -read "/Users/$user" NFSHomeDirectory | /usr/bin/sed -n 's/^NFSHomeDirectory: //p')
[[ -d $user_home ]] || { echo "No home folder for user $owner_uid." >&2; exit 1; }
if [[ -e /Applications/AutoKVPN.app ]]; then
    installed_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' /Applications/AutoKVPN.app/Contents/Info.plist)
    [[ $installed_id == local.auto-kvpn.app ]] || { echo 'An unrelated app occupies the installation path.' >&2; exit 1; }
fi
# Stopping the helper closes the tunnel and restores routes and DNS.
/bin/launchctl bootout system/local.auto-kvpn.helper 2>/dev/null || true
for _ in {1..40}; do /bin/launchctl print system/local.auto-kvpn.helper >/dev/null 2>&1 || break; sleep 0.5; done
if /bin/launchctl print system/local.auto-kvpn.helper >/dev/null 2>&1; then
    echo 'The helper is still stopping. Nothing was removed. Try removal again after it stops.' >&2
    exit 1
fi
# Never erase the recovery journal when cleanup is incomplete. Keep the installation available for repair.
if [[ -f /var/run/auto-kvpn-helper/routes.json ]] &&
   [[ $(/usr/bin/tr -d '[:space:]' < /var/run/auto-kvpn-helper/routes.json) != '[]' ]]; then
    /bin/launchctl bootstrap system /Library/LaunchDaemons/local.auto-kvpn.helper.plist 2>/dev/null || true
    echo 'VPN route cleanup is incomplete. Nothing was removed. Choose Disconnect and retry removal.' >&2
    exit 1
fi
/bin/rm -rf /Applications/AutoKVPN.app /Library/PrivilegedHelperTools/local.auto-kvpn /var/run/auto-kvpn-helper /Library/Logs/auto-kvpn
/bin/rm -f /Library/LaunchDaemons/local.auto-kvpn.helper.plist "$user_home/Library/LaunchAgents/local.auto-kvpn.app.plist"
if [[ $(/usr/bin/readlink "$user_home/.local/bin/auto-kvpn" || true) == /Applications/AutoKVPN.app/Contents/MacOS/auto-kvpn ]]; then
    /bin/rm -f "$user_home/.local/bin/auto-kvpn"
fi
# Last, because unloading the login item ends the app, which may be the caller.
/bin/launchctl bootout "gui/$owner_uid/local.auto-kvpn.app" 2>/dev/null || true
printf 'Auto KVPN removed. The KAIST account settings and the Keychain password were kept.\n'
