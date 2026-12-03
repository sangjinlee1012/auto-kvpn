#!/bin/bash
# Privileged installation only. The running service never executes this file.
set -euo pipefail
if [[ $EUID != 0 || $# != 2 || ! $2 =~ ^[0-9]+$ || $2 -lt 501 ]]; then
    echo 'Usage: install-system.sh BUILD_DIRECTORY USER_UID (as administrator)' >&2
    exit 1
fi
payload=$1
owner_uid=$2
root=/Library/PrivilegedHelperTools/local.auto-kvpn
[[ -f "$payload/AutoKVPN.app/Contents/MacOS/AutoKVPN" && -f "$payload/helper/AutoKVPNHelper" && -f "$payload/helper/runtime/openconnect" ]]
/usr/bin/codesign --verify --deep --strict "$payload/AutoKVPN.app"
/usr/bin/codesign --verify --strict "$payload/helper/AutoKVPNHelper"
# Refuse unsafe destination substitutions before any recursive operation.
for destination in "$root" /Applications/AutoKVPN.app /var/run/auto-kvpn-helper; do
    if [[ -L "$destination" ]]; then echo "Refusing symbolic-link destination: $destination" >&2; exit 1; fi
done
# Build the immutable installation before stopping the previous service.
stage=$(/usr/bin/mktemp -d /Library/PrivilegedHelperTools/auto-kvpn-install.XXXXXX)
trap '/bin/rm -rf "$stage"' EXIT
/usr/bin/ditto "$payload/helper" "$stage/helper"
/usr/bin/ditto "$payload/AutoKVPN.app" "$stage/AutoKVPN.app"
if [[ -n $(/usr/bin/find "$stage" -type l -print -quit) ]]; then
    echo 'The installation payload must not contain symbolic links.' >&2
    exit 1
fi
/usr/sbin/chown -R root:wheel "$stage"
/bin/chmod -R go-w "$stage"
/usr/bin/codesign --verify --deep --strict "$stage/AutoKVPN.app"
/usr/bin/codesign --verify --strict "$stage/helper/AutoKVPNHelper"
if [[ -e /Applications/AutoKVPN.app ]]; then
    installed_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' /Applications/AutoKVPN.app/Contents/Info.plist)
    [[ $installed_id == local.auto-kvpn.app ]] || { echo 'An unrelated app occupies the installation path.' >&2; exit 1; }
fi
/bin/launchctl bootout system/local.auto-kvpn.helper 2>/dev/null || true
# bootout returns before the old helper has exited (it allows itself three seconds to close the
# tunnel). Bootstrapping while it is still loaded fails with "Input/output error".
for _ in {1..40}; do /bin/launchctl print system/local.auto-kvpn.helper >/dev/null 2>&1 || break; sleep 0.5; done
if [[ -e "$root" ]]; then /bin/mv "$root" "$stage/previous-helper"; fi
if [[ -e /Applications/AutoKVPN.app ]]; then /bin/mv /Applications/AutoKVPN.app "$stage/previous-app"; fi
/bin/mv "$stage/helper" "$root"
/bin/mv "$stage/AutoKVPN.app" /Applications/AutoKVPN.app
/bin/mkdir -p /var/run/auto-kvpn-helper
/usr/sbin/chown root:wheel /var/run/auto-kvpn-helper
/bin/chmod 711 /var/run/auto-kvpn-helper
printf '%s\n' "$owner_uid" > "$root/allowed-uid"
/bin/chmod 644 "$root/allowed-uid"
cat > /Library/LaunchDaemons/local.auto-kvpn.helper.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>local.auto-kvpn.helper</string>
<key>ProgramArguments</key><array><string>$root/AutoKVPNHelper</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><true/>
<key>ThrottleInterval</key><integer>5</integer>
<key>ExitTimeOut</key><integer>10</integer>
<key>Umask</key><integer>63</integer>
</dict></plist>
PLIST
/usr/sbin/chown root:wheel /Library/LaunchDaemons/local.auto-kvpn.helper.plist
/bin/chmod 644 /Library/LaunchDaemons/local.auto-kvpn.helper.plist
/bin/launchctl bootstrap system /Library/LaunchDaemons/local.auto-kvpn.helper.plist
printf 'System helper installed for user %s.\n' "$owner_uid"
