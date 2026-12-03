#!/bin/bash
# Build a local macOS app and root helper. No administrator privileges are used.
set -euo pipefail
cd "$(dirname "$0")/.."
# A stable identity keeps Full Disk Access and Keychain trust across rebuilds.
identity="Auto KVPN Local Signing"
if ! /usr/bin/security find-certificate -c "$identity" >/dev/null 2>&1; then
    echo "Missing the \"$identity\" certificate. Run ./scripts/create-signing-certificate.sh once." >&2
    exit 1
fi
commit=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)
[[ -z $(git status --porcelain 2>/dev/null) ]] || commit="$commit with local changes"
rm -rf build/AutoKVPN.app build/helper
mkdir -p build/AutoKVPN.app/Contents/MacOS build/AutoKVPN.app/Contents/Resources build/helper
APP=build/AutoKVPN.app/Contents
xcrun swiftc -O -o "$APP/MacOS/AutoKVPN" macos/Version.swift macos/IPC.swift macos/Recovery.swift macos/Validation.swift macos/Authentication.swift macos/PathCheck.swift macos/Statistics.swift macos/Controller.swift macos/Notifications.swift macos/StatusCard.swift macos/StatusPopover.swift macos/DisplayPreferences.swift macos/ConnectionHistory.swift macos/Setup.swift macos/SettingsWindow.swift macos/ConnectionActivity.swift macos/ActivityStore.swift macos/ActivityView.swift macos/MenuApp.swift
xcrun swiftc -O -o "$APP/MacOS/auto-kvpn" macos/Version.swift macos/IPC.swift macos/Client.swift
xcrun swiftc -O -o build/helper/AutoKVPNHelper macos/Version.swift macos/IPC.swift macos/Recovery.swift macos/Validation.swift macos/SystemNetwork.swift macos/NetworkConfiguration.swift macos/Helper.swift macos/HelperMain.swift
cp auth_worker.py kvpn_gateway.py kvpn_sms.py "$APP/Resources/"
cp scripts/uninstall-system.sh build/helper/
command -v python3 > "$APP/Resources/python-path"
./scripts/build-help.sh "$APP/Resources"
cp LICENSE "$APP/Resources/LICENSE"
cp macos/AppIcon.icns "$APP/Resources/AppIcon.icns"
cat > "$APP/Info.plist" <<PLIST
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
cp "$APP/Info.plist" build/helper/Info.plist
cp macos/Transport.sb build/helper/Transport.sb
/usr/bin/security find-certificate -a -p /System/Library/Keychains/SystemRootCertificates.keychain > build/helper/ca.pem
[[ -s build/helper/ca.pem ]]
python3 scripts/bundle-runtime.py
cp build/runtime-version.txt build/helper/runtime-version.txt
/usr/bin/sandbox-exec -D "ROOT=$PWD/build/helper" -f build/helper/Transport.sb "$PWD/build/helper/runtime/openconnect" --version > build/sandbox-runtime-version.txt 2>&1
# codesign reports every replaced signature. Only its other output is shown.
sign() {
    local output
    output=$(codesign --force --sign "$identity" "$@" 2>&1) || { printf '%s\n' "$output" >&2; return 1; }
    grep -v 'replacing existing signature$' <<<"$output" || true
}
sign --identifier local.auto-kvpn.command "$APP/MacOS/auto-kvpn"
sign --identifier local.auto-kvpn.helper build/helper/AutoKVPNHelper
sign build/AutoKVPN.app
AUTO_KVPN_TEST_BUILT_RUNTIME=1 python3 -m unittest discover -s tests -p test_runtime.py
printf 'Built %s/build/AutoKVPN.app\n' "$PWD"
