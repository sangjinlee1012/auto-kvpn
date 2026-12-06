#!/bin/bash
# Build a local macOS app and root helper. No administrator privileges are used.

# Color is only an aid to text. Logs, redirected streams, NO_COLOR and dumb terminals remain plain.
terminal_line() {
    local descriptor=$1
    local color=$2
    local message=$3
    if [[ -t $descriptor && -z ${NO_COLOR+x} && ${TERM:-dumb} != dumb ]]; then
        printf '\033[%sm%s\033[0m\n' "$color" "$message" >&"$descriptor"
    else
        printf '%s\n' "$message" >&"$descriptor"
    fi
}

start_progress() {
    progress_total=$1
    progress_done=0
}

# Progress is a count of successful operations in this stage, never a time estimate.
begin_operation() {
    progress_operation=$1
    printf '  %3d%%  %s · %d/%d operations complete\n' \
        "$((100 * progress_done / progress_total))" "$progress_operation" \
        "$progress_done" "$progress_total" >&"$progress_fd"
}

complete_operation() {
    progress_done=$((progress_done + 1))
    if [[ $progress_done == "$progress_total" ]]; then
        terminal_line "$progress_fd" 32 '  100%  Complete'
    fi
}

report_operation_failure() {
    terminal_line 2 31 "      Failed: $progress_operation"
    if [[ -n ${log:-} ]]; then
        printf '\nLast output from %s:\n' "$log" >&2
        tail -n 25 "$log" >&2
    fi
}

prepare_build() {
    # A stable identity keeps Full Disk Access and Keychain trust across rebuilds.
    if ! /usr/bin/security find-certificate -c "$identity" >/dev/null 2>&1; then
        echo "Missing the \"$identity\" certificate. Run ./scripts/create-signing-certificate.sh once." >&2
        return 1
    fi
    commit=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)
    [[ -z $(git status --porcelain 2>/dev/null) ]] || commit="$commit with local changes"
    rm -rf build/AutoKVPN.app build/helper
    mkdir -p build/AutoKVPN.app/Contents/MacOS build/AutoKVPN.app/Contents/Resources build/helper
}

compile_app() {
    xcrun swiftc -O -o "$app/MacOS/AutoKVPN" macos/Version.swift macos/IPC.swift macos/Recovery.swift macos/Validation.swift macos/Authentication.swift macos/Credentials.swift macos/PathCheck.swift macos/Statistics.swift macos/Controller.swift macos/Notifications.swift macos/StatusCard.swift macos/StatusDetails.swift macos/StatusPopover.swift macos/DisplayPreferences.swift macos/ConnectionHistory.swift macos/Setup.swift macos/SettingsWindow.swift macos/ConnectionActivity.swift macos/ActivityStore.swift macos/ActivityView.swift macos/MenuApp.swift
}

compile_command() {
    xcrun swiftc -O -o "$app/MacOS/auto-kvpn" macos/Version.swift macos/IPC.swift macos/Client.swift
}

compile_helper() {
    xcrun swiftc -O -o build/helper/AutoKVPNHelper macos/Version.swift macos/IPC.swift macos/Recovery.swift macos/Validation.swift macos/SystemNetwork.swift macos/RoutingTable.swift macos/NetworkConfiguration.swift macos/TransportLog.swift macos/SessionHandoff.swift macos/Helper.swift macos/SessionLogout.swift macos/HelperMain.swift
}

package_app() {
    cp auth_worker.py kvpn_gateway.py kvpn_sms.py "$app/Resources/"
    cp scripts/uninstall-system.sh build/helper/
    command -v python3 > "$app/Resources/python-path"
    ./scripts/build-help.sh "$app/Resources"
    cp LICENSE "$app/Resources/LICENSE"
    cp macos/AppIcon.icns "$app/Resources/AppIcon.icns"
    cat > "$app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.auto-kvpn.app</string>
<key>CFBundleName</key><string>Auto KVPN</string>
<key>CFBundleExecutable</key><string>AutoKVPN</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$(cat VERSION)</string>
<key>CFBundleVersion</key><string>$(cat VERSION)</string>
<key>AutoKVPNCommit</key><string>$commit</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>NSHumanReadableCopyright</key><string>MIT License</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>$(sw_vers -productVersion | cut -d. -f1,2)</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
    cp "$app/Info.plist" build/helper/Info.plist
    cp macos/Transport.sb build/helper/Transport.sb
    /usr/bin/security find-certificate -a -p /System/Library/Keychains/SystemRootCertificates.keychain > build/helper/ca.pem
    [[ -s build/helper/ca.pem ]]
}

bundle_runtime() {
    python3 scripts/bundle-runtime.py
    cp build/runtime-version.txt build/helper/runtime-version.txt
}

# codesign reports every replaced signature. Only its other output is shown.
sign() {
    local output
    output=$(codesign --force --sign "$identity" "$@" 2>&1) || { printf '%s\n' "$output" >&2; return 1; }
    grep -v 'replacing existing signature$' <<<"$output" || true
}
sign_build() {
    sign --identifier local.auto-kvpn.command "$app/MacOS/auto-kvpn"
    sign --identifier local.auto-kvpn.helper build/helper/AutoKVPNHelper
    sign build/AutoKVPN.app
}

verify_build() {
    /usr/bin/sandbox-exec -D "ROOT=$PWD/build/helper" -f build/helper/Transport.sb \
        "$PWD/build/helper/runtime/openconnect" --version > build/sandbox-runtime-version.txt 2>&1 || {
        local result=$?
        cat build/sandbox-runtime-version.txt >&2
        return "$result"
    }
    AUTO_KVPN_TEST_BUILT_RUNTIME=1 python3 -m unittest discover -s tests -p test_runtime.py
}

# Only the elapsed-time display runs in the background. Build commands stay in the foreground.
build_local() (
    set -euo pipefail
    local identity="Auto KVPN Local Signing"
    local app="build/AutoKVPN.app/Contents"
    local commit
    # The trap also runs after Bash unwinds this function's local variables on failure.
    build_elapsed_pid=''
    local operation
    local -a operations=(
        'prepare_build:Preparing build'
        'compile_app:Compiling menu app'
        'compile_command:Compiling command'
        'compile_helper:Compiling system helper'
        'package_app:Packaging resources and help'
        'bundle_runtime:Bundling OpenConnect'
        'sign_build:Signing app and helper'
        'verify_build:Checking packaged runtime'
    )

    stop_elapsed() {
        if [[ -n $build_elapsed_pid ]]; then
            kill "$build_elapsed_pid" 2>/dev/null || true
            wait "$build_elapsed_pid" 2>/dev/null || true
            printf '\r\033[K' >&"$progress_fd"
            build_elapsed_pid=''
        fi
    }

    finish_build() {
        local result=$?
        trap - EXIT
        stop_elapsed
        if [[ $result != 0 ]]; then
            if [[ -n ${log:-} ]]; then
                report_operation_failure 2>&"$progress_error_fd"
            else
                report_operation_failure
            fi
        fi
        exit "$result"
    }

    start_progress "${#operations[@]}"
    trap finish_build EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    for operation in "${operations[@]}"; do
        begin_operation "${operation#*:}"
        if [[ -n ${log:-} && -t $progress_fd && ${TERM:-dumb} != dumb ]]; then
            (
                SECONDS=0
                while sleep 1; do printf '\r        Elapsed: %d s\033[K' "$SECONDS" >&"$progress_fd"; done
            ) &
            build_elapsed_pid=$!
        fi
        "${operation%%:*}"
        stop_elapsed
        complete_operation
    done
    printf 'Built %s/build/AutoKVPN.app\n' "$PWD"
)

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    set -euo pipefail
    cd "$(dirname "$0")/.."
    log=''
    progress_fd=1
    build_local
fi
