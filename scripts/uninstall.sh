#!/bin/bash
# Disconnect and remove Auto KVPN. The KAIST account settings and the Keychain password stay.
#
# Usage: ./scripts/uninstall.sh, as the normal user. sudo asks for an administrator for uninstall-system.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $EUID != 0 ]] || { echo 'Run as your normal Mac user.' >&2; exit 1; }
# Disconnect first, so a later installation starts disconnected.
/Applications/AutoKVPN.app/Contents/MacOS/auto-kvpn disconnect 2>/dev/null || true
# sudo prompts directly. Auto KVPN never reads, saves or receives the administrator password.
sudo /bin/bash "$PWD/scripts/uninstall-system.sh" "$(id -u)"
