#!/bin/bash
# Build, install and start Auto KVPN for this user. Also upgrades an installed copy: a requested connection
# stays requested and comes back by itself after the new helper starts.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $EUID != 0 ]] || { echo 'Run this installer as your normal Mac user.' >&2; exit 1; }
./scripts/create-signing-certificate.sh
# Always build, so the installed app is the checked-out version signed with that identity.
./scripts/build.sh
# Two VPN clients would fight over routes and DNS. Auto KVPN's own OpenConnect is replaced below.
if ps -axo comm= | grep -E '(^|/)openconnect$' | grep -vqx /Library/PrivilegedHelperTools/local.auto-kvpn/runtime/openconnect; then
    echo 'Another OpenConnect is running. Stop it before installing Auto KVPN.' >&2
    exit 1
fi
uid=$(id -u)
launch_agent="$HOME/Library/LaunchAgents/local.auto-kvpn.app.plist"
launchctl bootout "gui/$uid/local.auto-kvpn.app" 2>/dev/null || true
# Bootstrapping a job that is still unloading fails, so wait until the old app is gone.
for _ in {1..40}; do launchctl print "gui/$uid/local.auto-kvpn.app" >/dev/null 2>&1 || break; sleep 0.5; done
# Also close a copy of an earlier version that was started outside launchd.
pkill -u "$uid" -f '^/Applications/AutoKVPN.app/Contents/MacOS/AutoKVPN( |$)' 2>/dev/null || true
# sudo prompts directly. KVPN does not read, save or receive the administrator password.
sudo /bin/bash "$PWD/scripts/install-system.sh" "$PWD/build" "$uid"
mkdir -p "$HOME/Library/LaunchAgents" "$HOME/.local/bin"
cat > "$launch_agent" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>local.auto-kvpn.app</string>
<key>ProgramArguments</key><array><string>/Applications/AutoKVPN.app/Contents/MacOS/AutoKVPN</string></array>
<key>RunAtLoad</key><true/>
<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
<key>ThrottleInterval</key><integer>5</integer>
</dict></plist>
PLIST
chmod 600 "$launch_agent"
ln -sfn /Applications/AutoKVPN.app/Contents/MacOS/auto-kvpn "$HOME/.local/bin/auto-kvpn"
launchctl bootstrap "gui/$uid" "$launch_agent"
printf 'Installed Auto KVPN %s. Its shield is in the menu bar. On first use its Settings window lists what is left to set up.\n' "$(cat VERSION)"
