#!/bin/bash
# Build the signed menu app, the command and the root helper payload in build/, then check the packaged runtime.
# No administrator privileges are used.
#
# Usage: ./scripts/build.sh. install.sh and test.sh source it for its functions.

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

# Each binary is built from whole folders of macos/, so adding a source file edits no list. The folders are
# described in macos/README.md. Sets the array `sources`.
swift_sources() {
    local folder
    local file
    sources=()
    for folder in "$@"; do
        while IFS= read -r file; do
            sources+=("$file")
        done < <(find "macos/$folder" -name '*.swift' -type f | LC_ALL=C sort)
    done
}

# The product version comes from the git tag, its one owner, so that a build cannot carry a version its tag
# does not name. Exactly on tag vX.Y.Z it is X.Y.Z. Any other commit gets semantic-versioning build metadata,
# X.Y.Z+N.gHASH: N commits after the tag and the abbreviated commit. Uncommitted changes add ".dirty", also an
# untracked file that is not ignored, because the build compiles every file of a source folder. Prints the
# version, or one sentence on stderr and fails, because a build without a version would hide its source.
product_version() {
    local described
    local dirty=''
    local pattern='^v([0-9]+\.[0-9]+\.[0-9]+)-([0-9]+)-(g[0-9a-f]+)$'
    if ! command -v git >/dev/null 2>&1 || ! git rev-parse --git-dir >/dev/null 2>&1; then
        echo 'The version comes from a git tag, so build from a git clone of Auto KVPN with git installed.' >&2
        return 1
    fi
    if ! described=$(git describe --tags --match 'v[0-9]*' --long 2>/dev/null); then
        echo 'No version tag vX.Y.Z is reachable from this commit, so run git fetch --tags (with --unshallow in a shallow clone).' >&2
        return 1
    fi
    if [[ ! $described =~ $pattern ]]; then
        echo "The nearest version tag in $described is not of the form vX.Y.Z, so tag releases as vX.Y.Z." >&2
        return 1
    fi
    [[ -z $(git status --porcelain) ]] || dirty=.dirty
    if [[ ${BASH_REMATCH[2]} == 0 && -z $dirty ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
    else
        printf '%s+%s.%s%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" "$dirty"
    fi
}

# The oldest Python that runs the sign-in worker, whose annotations such as `str | None` need 3.10. The one owner
# of this number: docs/user/installation.md states it, and scripts/check-docs.py fails when the two differ.
minimum_python=3.10

# Sets `python` to the python3 on PATH, which the app records and runs the sign-in worker with, or fails with one
# sentence naming the interpreter, its version, the requirement and the fix. Apple's /usr/bin/python3 is too
# old, and a build that recorded it would install an app whose every sign-in ends before it starts.
find_python() {
    local reported
    local fix="Run brew install python, and put Homebrew's bin before /usr/bin on PATH."
    if ! python=$(command -v python3); then
        echo "No python3 is on PATH, and the sign-in worker needs Python $minimum_python or newer. $fix" >&2
        return 1
    fi
    if ! reported=$("$python" -c 'import sys; print("%d.%d.%d" % sys.version_info[:3])' 2>&1) ||
       [[ ! $reported =~ ^([0-9]+)\.([0-9]+)\.[0-9]+$ ]]; then
        echo "$python did not report its version ($reported), and the sign-in worker needs Python $minimum_python or newer. $fix" >&2
        return 1
    fi
    local major=${BASH_REMATCH[1]}
    local minor=${BASH_REMATCH[2]}
    if (( major < ${minimum_python%.*} || (major == ${minimum_python%.*} && minor < ${minimum_python#*.}) )); then
        echo "$python is Python $reported, and the sign-in worker needs Python $minimum_python or newer. $fix" >&2
        return 1
    fi
}

prepare_build() {
    # A stable identity keeps Full Disk Access and Keychain trust across rebuilds.
    if ! /usr/bin/security find-certificate -c "$identity" >/dev/null 2>&1; then
        echo "Missing the \"$identity\" certificate. Run ./scripts/create-signing-certificate.sh once." >&2
        return 1
    fi
    find_python || return 1
    version=$(product_version) || return 1
    commit=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)
    [[ -z $(git status --porcelain 2>/dev/null) ]] || commit="$commit with local changes"
    rm -rf build/AutoKVPN.app build/helper
    mkdir -p build/AutoKVPN.app/Contents/MacOS build/AutoKVPN.app/Contents/Resources build/helper
}

# swiftc splits a compilation into one job per source file and, unless -j says otherwise, runs those jobs one
# at a time. -j changes only how many run at once, not the jobs, so one per active core compiles the same code
# several times faster: the menu app in about 5 s instead of 26 s on a 14-core Mac. Used by the build and by
# the type check in test.sh.
parallel_swiftc() {
    xcrun swiftc -j "$(sysctl -n hw.activecpu)" "$@"
}

# Compiles one optimized binary at $1 from the whole folders of macos/ that follow.
compile_binary() {
    local output=$1
    shift
    swift_sources "$@"
    parallel_swiftc -O -o "$output" "${sources[@]}"
}

compile_app() { compile_binary "$app/MacOS/AutoKVPN" Shared App; }
compile_command() { compile_binary "$app/MacOS/auto-kvpn" Shared Client; }
compile_helper() { compile_binary build/helper/AutoKVPNHelper Shared Helper; }

package_app() {
    cp signin/auth_worker.py signin/kvpn_gateway.py signin/kvpn_sms.py "$app/Resources/"
    cp scripts/uninstall-system.sh build/helper/
    printf '%s\n' "$python" > "$app/Resources/python-path"
    ./scripts/build-help.sh "$app/Resources"
    cp LICENSE "$app/Resources/LICENSE"
    cp macos/App/AppIcon.icns "$app/Resources/AppIcon.icns"
    # The app and the helper read the full version from CFBundleShortVersionString. macOS requires
    # CFBundleVersion to hold only period-separated integers, so it takes the tag's X.Y.Z without build metadata.
    cat > "$app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.auto-kvpn.app</string>
<key>CFBundleName</key><string>Auto KVPN</string>
<key>CFBundleExecutable</key><string>AutoKVPN</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>${version%%+*}</string>
<key>AutoKVPNCommit</key><string>$commit</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>NSHumanReadableCopyright</key><string>MIT License</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>$(sw_vers -productVersion | cut -d. -f1,2)</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
    cp "$app/Info.plist" build/helper/Info.plist
    cp macos/Helper/Transport.sb build/helper/Transport.sb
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
    local python
    local version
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
