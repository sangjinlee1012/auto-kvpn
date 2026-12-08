#!/bin/bash
# The privileged part of installation: stage the payload, hand the session over, replace the app, the helper and
# its launchd job as one transaction, and roll back on failure. The running helper never loads or executes this
# script. The transaction can be sourced by offline tests, which substitute only service lifecycle operations.
#
# Usage: sudo install-system.sh BUILD_DIRECTORY USER_UID, run only by install.sh.
set -euo pipefail

helper_loaded() { /bin/launchctl print system/local.auto-kvpn.helper >/dev/null 2>&1; }

unload_helper() {
    /bin/launchctl bootout system/local.auto-kvpn.helper 2>/dev/null || true
    for _ in {1..40}; do helper_loaded || return 0; sleep 0.5; done
    echo 'The previous helper is still unloading. No installation files were replaced.' >&2
    return 1
}

load_helper() { /bin/launchctl bootstrap system "$1"; }

# Ask the installed helper to keep its working session for the helper being installed, so replacing it
# does not log out. A helper that cannot hand over logs the session out when it stops, and the upgrade goes on.
hand_over_session() { [[ -x $1/AutoKVPNHelper ]] && "$1/AutoKVPNHelper" --hand-over >/dev/null 2>&1; }

check_new_helper() {
    for _ in {1..20}; do
        /Library/PrivilegedHelperTools/local.auto-kvpn/AutoKVPNHelper --check && return 0
        sleep 0.25
    done
    echo 'The new helper did not become ready.' >&2
    return 1
}

# Replace app, helper and service definition as one recoverable operation. A failed rollback keeps
# the staged backups. Power loss/SIGKILL cannot run this trap, so the stage is also the recovery copy.
replace_installation() (
    set -euo pipefail
    stage=$1
    root=$2
    app=$3
    plist=$4
    old_helper=0
    old_app=0
    old_plist=0
    new_helper=0
    new_app=0
    new_plist=0
    was_loaded=0
    unloaded=0
    committed=0
    helper_loaded && was_loaded=1

    restore_entry() {
        local target=$1
        local backup=$2
        local had_old=$3
        local installed_new=$4
        if [[ $installed_new == 1 ]]; then /bin/rm -rf "$target" || return 1; fi
        if [[ $had_old == 1 ]]; then /bin/mv "$backup" "$target" || return 1; fi
    }

    finish() {
        local result=$?
        trap - EXIT INT TERM
        set +e
        if [[ $committed == 1 ]]; then /bin/rm -rf "$stage"; exit 0; fi
        if [[ $unloaded == 0 ]]; then /bin/rm -rf "$stage"; exit "$result"; fi
        echo 'Installation failed. Restoring the previous app and helper.' >&2
        # Never replace binaries beneath a service that could not be stopped.
        if ! unload_helper; then
            echo "Recovery could not stop the helper. Backups remain in $stage. Reinstall to recover." >&2
            exit 1
        fi
        local restored=1
        restore_entry "$root" "$stage/previous-helper" "$old_helper" "$new_helper" || restored=0
        restore_entry "$app" "$stage/previous-app" "$old_app" "$new_app" || restored=0
        restore_entry "$plist" "$stage/previous.plist" "$old_plist" "$new_plist" || restored=0
        if [[ $restored == 1 && $was_loaded == 1 ]]; then load_helper "$plist" || restored=0; fi
        if [[ $restored == 1 ]]; then
            echo 'Previous installation restored. The upgrade did not complete.' >&2
            /bin/rm -rf "$stage"
        else
            echo "Recovery needs attention. Retained files are in $stage. Reinstall Auto KVPN before connecting." >&2
        fi
        exit 1
    }
    trap finish EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    hand_over_session "$root" || true
    unload_helper
    unloaded=1
    if [[ -e $root ]]; then /bin/mv "$root" "$stage/previous-helper"; old_helper=1; fi
    if [[ -e $app ]]; then /bin/mv "$app" "$stage/previous-app"; old_app=1; fi
    if [[ -e $plist ]]; then /bin/mv "$plist" "$stage/previous.plist"; old_plist=1; fi
    /bin/mv "$stage/helper" "$root"
    new_helper=1
    /bin/mv "$stage/AutoKVPN.app" "$app"
    new_app=1
    /bin/mv "$stage/helper.plist" "$plist"
    new_plist=1
    load_helper "$plist"
    check_new_helper
    committed=1
)

install_system() {
    if [[ $EUID != 0 || $# != 2 || ! $2 =~ ^[0-9]+$ || $2 -lt 501 ]]; then
        echo 'Usage: install-system.sh BUILD_DIRECTORY USER_UID (as administrator)' >&2
        return 1
    fi
    local payload=$1
    local owner_uid=$2
    local root=/Library/PrivilegedHelperTools/local.auto-kvpn
    local app=/Applications/AutoKVPN.app
    local plist=/Library/LaunchDaemons/local.auto-kvpn.helper.plist
    [[ -f "$payload/AutoKVPN.app/Contents/MacOS/AutoKVPN" && -f "$payload/helper/AutoKVPNHelper" && -f "$payload/helper/runtime/openconnect" ]]
    /usr/bin/codesign --verify --deep --strict "$payload/AutoKVPN.app"
    /usr/bin/codesign --verify --strict "$payload/helper/AutoKVPNHelper"
    for destination in "$root" "$app" "$plist" /var/run/auto-kvpn-helper; do
        if [[ -L $destination ]]; then echo "Refusing symbolic-link destination: $destination" >&2; return 1; fi
    done
    if [[ -e $app ]]; then
        local installed_id
        installed_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")
        [[ $installed_id == local.auto-kvpn.app ]] || { echo 'An unrelated app occupies the installation path.' >&2; return 1; }
    fi
    # Stage and validate before stopping the old service. All destinations are fixed, protected paths.
    local stage
    stage=$(/usr/bin/mktemp -d /Library/PrivilegedHelperTools/auto-kvpn-install.XXXXXX)
    trap "$(printf '/bin/rm -rf -- %q' "$stage")" EXIT
    /usr/bin/ditto "$payload/helper" "$stage/helper"
    /usr/bin/ditto "$payload/AutoKVPN.app" "$stage/AutoKVPN.app"
    if [[ -n $(/usr/bin/find "$stage" -type l -print -quit) ]]; then
        echo 'The installation payload must not contain symbolic links.' >&2
        exit 1
    fi
    printf '%s\n' "$owner_uid" > "$stage/helper/allowed-uid"
    cat > "$stage/helper.plist" <<PLIST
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
    /usr/sbin/chown -R root:wheel "$stage"
    /bin/chmod -R go-w "$stage"
    /bin/chmod 644 "$stage/helper.plist" "$stage/helper/allowed-uid"
    /usr/bin/codesign --verify --deep --strict "$stage/AutoKVPN.app"
    /usr/bin/codesign --verify --strict "$stage/helper/AutoKVPNHelper"
    /bin/mkdir -p /var/run/auto-kvpn-helper
    /usr/sbin/chown root:wheel /var/run/auto-kvpn-helper
    /bin/chmod 711 /var/run/auto-kvpn-helper
    # The transaction now owns cleanup, including retaining backups if recovery fails.
    trap - EXIT
    replace_installation "$stage" "$root" "$app" "$plist"
    printf 'System helper installed for user %s.\n' "$owner_uid"
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then install_system "$@"; fi
