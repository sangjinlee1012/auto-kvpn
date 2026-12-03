#!/bin/bash
# Build a local macOS app and root helper. No administrator privileges are used.
set -euo pipefail
cd "$(dirname "$0")/.."
rm -rf build/AutoKVPN.app build/helper
mkdir -p build/AutoKVPN.app/Contents/MacOS build/AutoKVPN.app/Contents/Resources build/helper
APP=build/AutoKVPN.app/Contents
xcrun swiftc -O -o "$APP/MacOS/AutoKVPN" macos/Version.swift macos/IPC.swift macos/Recovery.swift macos/Validation.swift macos/Authentication.swift macos/Controller.swift macos/MenuApp.swift
xcrun swiftc -O -o "$APP/MacOS/auto-kvpn" macos/Version.swift macos/IPC.swift macos/Client.swift
xcrun swiftc -O -o build/helper/AutoKVPNHelper macos/IPC.swift macos/Recovery.swift macos/Validation.swift macos/SystemNetwork.swift macos/NetworkConfiguration.swift macos/Helper.swift macos/HelperMain.swift
cp auth_worker.py kvpn_gateway.py kvpn_sms.py "$APP/Resources/"
command -v python3 > "$APP/Resources/python-path"
cp docs/usage.html "$APP/Resources/usage.html"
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
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>$(sw_vers -productVersion | cut -d. -f1,2)</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
cp macos/Transport.sb build/helper/Transport.sb
/usr/bin/security find-certificate -a -p /System/Library/Keychains/SystemRootCertificates.keychain > build/helper/ca.pem
[[ -s build/helper/ca.pem ]]
python3 scripts/bundle-runtime.py
/usr/bin/sandbox-exec -D "ROOT=$PWD/build/helper" -f build/helper/Transport.sb "$PWD/build/helper/runtime/openconnect" --version > build/sandbox-runtime-version.txt 2>&1
codesign --force --sign - "$APP/MacOS/auto-kvpn"
codesign --force --sign - build/helper/AutoKVPNHelper
codesign --force --sign - build/AutoKVPN.app
AUTO_KVPN_TEST_BUILT_RUNTIME=1 python3 -m unittest discover -s tests -p test_runtime.py -v
printf 'Built %s/build/AutoKVPN.app\n' "$PWD"
