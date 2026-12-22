#!/bin/bash
# Build, install and start Auto KVPN as the normal user, with one administrator step (install-system.sh). Its
# functions may be sourced for isolated output checks (tests/test_install.py).
#
# Usage: ./scripts/install.sh, without sudo.
source "$(dirname "${BASH_SOURCE[0]}")/build.sh"

# Preserve command output in the log and make the failing stage and its diagnostic visible.
run_step() {
    begin_operation "$1"
    shift
    if "$@" >>"$log" 2>&1; then
        complete_operation
        return
    fi
    report_operation_failure
    exit 1
}

# The app consumes this empty directory exactly once with rmdir.
prepare_installation_notice() {
    local notice=$1
    mkdir -p -m 700 "$(dirname "$notice")" || return 1
    [[ -d $notice && ! -L $notice ]] || mkdir -m 700 "$notice"
}

main() {
    set -euo pipefail
    cd "$(dirname "${BASH_SOURCE[0]}")/.."
    [[ $EUID != 0 ]] || { echo 'Run this installer as your normal Mac user, without sudo.' >&2; exit 1; }
    version=$(product_version)
    local log="$PWD/build/install.log"
    local progress_fd=3
    local progress_error_fd=4
    # Keep milestones and failures visible while build tools write diagnostics to the log.
    exec 3>&1 4>&2
    mkdir -p build
    : > "$log"
    terminal_line 1 1 "Auto KVPN $version — Install or upgrade"
    printf 'Build output: %s\n' "$log"
    printf '\n[1/4] Preparing signing certificate\n'
    start_progress 1
    run_step 'Checking local signing identity' ./scripts/create-signing-certificate.sh
    printf '\n[2/4] Building and checking\n'
    printf '      If macOS asks codesign to use “Auto KVPN Local Signing”,\n'
    printf '      enter your login password in that dialog. Always Allow permits future builds.\n'
    # Always build the selected source with the stable local identity.
    build_local >>"$log" 2>&1
    # Two VPN clients would fight over routes and DNS. Auto KVPN's own OpenConnect is replaced below.
    if ps -axo comm= | grep -E '(^|/)openconnect$' | grep -vqx /Library/PrivilegedHelperTools/local.auto-kvpn/runtime/openconnect; then
        echo 'Another OpenConnect is running, for example a `kvpn` command-line tool. Stop it, then run this again.' >&2
        exit 1
    fi
    printf '\n[3/4] Installing app and helper\n'
    start_progress 3
    begin_operation 'Requesting administrator authorization'
    terminal_line 1 33 '      sudo may ask for your Mac administrator password.'
    printf '      Nothing appears while you type. Auto KVPN never receives this password.\n'
    # Ask first, so a refused password leaves the installed version running and unchanged.
    sudo -v -p "Mac administrator password: " || { terminal_line 2 31 "      Installed copy was not replaced."; exit 1; }
    complete_operation
    begin_operation 'Stopping previous app'
    uid=$(id -u)
    launch_agent="$HOME/Library/LaunchAgents/local.auto-kvpn.app.plist"
    installation_notice=""
    app_was_loaded=0
    launchctl print "gui/$uid/local.auto-kvpn.app" >/dev/null 2>&1 && app_was_loaded=1
    restore_app() {
        local result=$?
        trap - EXIT
        if [[ $result != 0 && -n $installation_notice ]]; then
            rmdir "$installation_notice" 2>/dev/null || true
        fi
        if [[ $result != 0 && $app_was_loaded == 1 && -f $launch_agent ]]; then
            launchctl bootstrap "gui/$uid" "$launch_agent" 2>/dev/null || true
            echo 'The installer tried to restart the installed app. Read the failure above before reconnecting.' >&2
        fi
        exit "$result"
    }
    trap restore_app EXIT
    terminal_line 1 33 '      The VPN will restart. SSH sessions and transfers may be interrupted.'
    launchctl bootout "gui/$uid/local.auto-kvpn.app" 2>/dev/null || true
    # Bootstrapping a job that is still unloading fails, so wait until the old app is gone.
    for _ in {1..40}; do launchctl print "gui/$uid/local.auto-kvpn.app" >/dev/null 2>&1 || break; sleep 0.5; done
    if launchctl print "gui/$uid/local.auto-kvpn.app" >/dev/null 2>&1; then
        echo 'The app is still unloading. Nothing was replaced. Try again after it stops.' >&2
        exit 1
    fi
    # Also close a copy that was started outside launchd.
    pkill -u "$uid" -f '^/Applications/AutoKVPN.app/Contents/MacOS/AutoKVPN( |$)' 2>/dev/null || true
    for _ in {1..40}; do
        pgrep -u "$uid" -f '^/Applications/AutoKVPN.app/Contents/MacOS/AutoKVPN( |$)' >/dev/null || break
        sleep 0.5
    done
    if pgrep -u "$uid" -f '^/Applications/AutoKVPN.app/Contents/MacOS/AutoKVPN( |$)' >/dev/null; then
        echo 'An older app copy is still closing. Nothing was replaced. Try again after it stops.' >&2
        exit 1
    fi
    complete_operation
    run_step 'Installing and checking the system helper' sudo /bin/bash "$PWD/scripts/install-system.sh" "$PWD/build" "$uid"
    printf '\n[4/4] Starting Auto KVPN\n'
    start_progress 3
    begin_operation 'Preparing the login item'
    mkdir -p "$HOME/Library/LaunchAgents" "$HOME/.local/bin"
    notice="$HOME/Library/Application Support/auto-kvpn/installation-complete"
    if prepare_installation_notice "$notice"; then
        installation_notice="$notice"
    fi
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
    complete_operation
    begin_operation 'Starting the app'
    launchctl bootstrap "gui/$uid" "$launch_agent"
    complete_operation
    begin_operation 'Waiting for app readiness'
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
    complete_operation
    printf '\n'
    terminal_line 1 1 'Ready'
    printf '  App:      /Applications/AutoKVPN.app\n'
    printf '  Command:  ~/.local/bin/auto-kvpn\n'
    printf '  Log:      %s\n\n' "$log"
    if [[ -n $installation_notice ]]; then
        printf 'Auto KVPN opens Setup or its status. Check the menu bar icon or the status window for any action it needs.\n'
    else
        printf 'Open Auto KVPN from the menu bar icon or the Dock to see Setup or its status.\n'
    fi
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then main "$@"; fi
