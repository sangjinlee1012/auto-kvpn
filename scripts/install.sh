#!/bin/bash
# Build, install and start Auto KVPN for this user. Also upgrades an installed copy: a requested connection
# stays requested and comes back by itself after the new helper starts.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $EUID != 0 ]] || { echo 'Run this installer as your normal Mac user, without sudo.' >&2; exit 1; }
version=$(cat VERSION)
log="$PWD/build/install.log"
mkdir -p build
: > "$log"
cat <<TEXT
Auto KVPN $version installer

This builds Auto KVPN on this Mac, installs it and starts it. It takes about a minute.
Your Mac may ask for your Mac login password, and for nothing else:
  - In a macOS window, if codesign asks to use the key "Auto KVPN Local Signing".
    Enter your login password and choose Always Allow. This happens once per Mac.
  - Here in Terminal, after "Password:", for sudo. Nothing is shown while you type.
    It installs the system helper that starts and stops the VPN tunnel.
Auto KVPN itself never sees or keeps this password.

TEXT
# Runs one step with its output in the log. On failure, shows the end of the log.
step() {
    local title=$1
    shift
    printf '%s... ' "$title"
    if "$@" >>"$log" 2>&1; then echo done; return; fi
    printf 'failed.\n\nThe last lines of %s:\n' "$log" >&2
    tail -n 25 "$log" >&2
    exit 1
}
step "1/4 Preparing the signing certificate" ./scripts/create-signing-certificate.sh
# Always build, so the installed app is the checked-out version signed with that identity.
step "2/4 Building and testing (a codesign window may appear)" ./scripts/build.sh
# Two VPN clients would fight over routes and DNS. Auto KVPN's own OpenConnect is replaced below.
if ps -axo comm= | grep -E '(^|/)openconnect$' | grep -vqx /Library/PrivilegedHelperTools/local.auto-kvpn/runtime/openconnect; then
    echo 'Another OpenConnect is running, for example the old terminal tool. Stop it, then run this again.' >&2
    exit 1
fi
echo "3/4 Installing the system helper. sudo asks for your Mac password:"
# Ask first, so a refused password leaves the installed version running and unchanged.
sudo -v -p "Password: " || { echo 'Nothing was changed.' >&2; exit 1; }
uid=$(id -u)
launch_agent="$HOME/Library/LaunchAgents/local.auto-kvpn.app.plist"
app_was_loaded=0
launchctl print "gui/$uid/local.auto-kvpn.app" >/dev/null 2>&1 && app_was_loaded=1
restore_app() {
    local result=$?
    trap - EXIT
    if [[ $result != 0 && $app_was_loaded == 1 && -f $launch_agent ]]; then
        launchctl bootstrap "gui/$uid" "$launch_agent" 2>/dev/null || true
        echo 'The installer tried to restart the installed app. Read the failure above before reconnecting.' >&2
    fi
    exit "$result"
}
trap restore_app EXIT
echo 'The VPN transport will restart. SSH sessions and transfers may be interrupted.'
launchctl bootout "gui/$uid/local.auto-kvpn.app" 2>/dev/null || true
# Bootstrapping a job that is still unloading fails, so wait until the old app is gone.
for _ in {1..40}; do launchctl print "gui/$uid/local.auto-kvpn.app" >/dev/null 2>&1 || break; sleep 0.5; done
if launchctl print "gui/$uid/local.auto-kvpn.app" >/dev/null 2>&1; then
    echo 'The app is still unloading. Nothing was replaced. Try again after it stops.' >&2
    exit 1
fi
# Also close a copy of an earlier version that was started outside launchd.
pkill -u "$uid" -f '^/Applications/AutoKVPN.app/Contents/MacOS/AutoKVPN( |$)' 2>/dev/null || true
for _ in {1..40}; do
    pgrep -u "$uid" -f '^/Applications/AutoKVPN.app/Contents/MacOS/AutoKVPN( |$)' >/dev/null || break
    sleep 0.5
done
if pgrep -u "$uid" -f '^/Applications/AutoKVPN.app/Contents/MacOS/AutoKVPN( |$)' >/dev/null; then
    echo 'An older app copy is still closing. Nothing was replaced. Try again after it stops.' >&2
    exit 1
fi
step "    Replacing the helper and the app" sudo /bin/bash "$PWD/scripts/install-system.sh" "$PWD/build" "$uid"
printf '4/4 Starting Auto KVPN... '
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
app_ready=0
for _ in {1..20}; do
    if /Applications/AutoKVPN.app/Contents/MacOS/auto-kvpn status --json 2>/dev/null |
       python3 -I -c 'import json,sys; sys.exit(json.load(sys.stdin).get("version") != sys.argv[1])' "$version" 2>/dev/null; then
        app_ready=1
        break
    fi
    sleep 0.5
done
if [[ $app_ready != 1 ]]; then
    echo 'The files are installed, but the app did not answer. Open Auto KVPN and read its startup error, then rerun installation.' >&2
    exit 1
fi
trap - EXIT
echo done
cat <<TEXT

Auto KVPN $version is installed and running. Its shield is in the menu bar.
If anything is still missing, such as your KAIST account or permission to read SMS codes,
its Settings window opens and shows what to do. Otherwise it reconnects by itself.
The command auto-kvpn is in ~/.local/bin. The full build output is in $log.
TEXT
