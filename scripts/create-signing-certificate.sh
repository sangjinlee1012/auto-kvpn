#!/bin/bash
# Create the local code-signing identity that every Auto KVPN build is signed with.
# macOS remembers Full Disk Access and Keychain trust by signing identity. With an ad-hoc
# signature every rebuild would look like a new app and lose both. This identity stays the same.
# Runs as the normal user. Restricted temporary key files are deleted after import into the login Keychain.
#
# Usage: ./scripts/create-signing-certificate.sh, once per Mac. It does nothing when the identity exists.
set -euo pipefail
name="Auto KVPN Local Signing"
keychain="$HOME/Library/Keychains/login.keychain-db"
if /usr/bin/security find-certificate -c "$name" "$keychain" >/dev/null 2>&1; then
    printf '"%s" already exists in the login Keychain.\n' "$name"
    exit 0
fi
umask 077
work=$(/usr/bin/mktemp -d)
trap '/bin/rm -rf "$work"' EXIT
cat > "$work/request.cnf" <<CONFIG
[req]
distinguished_name = subject
prompt = no
x509_extensions = signing
[subject]
CN = $name
[signing]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONFIG
# macOS LibreSSL writes a PKCS #12 file that the security tool can import.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$work/request.cnf" \
    -keyout "$work/key.pem" -out "$work/certificate.pem" 2>/dev/null
# A throwaway password protects the transfer file only while it exists.
transfer=$(/usr/bin/openssl rand -hex 24)
export transfer
/usr/bin/openssl pkcs12 -export -name "$name" -inkey "$work/key.pem" -in "$work/certificate.pem" \
    -passout env:transfer -out "$work/identity.p12"
# Only codesign may use the key without asking.
/usr/bin/security import "$work/identity.p12" -k "$keychain" -P "$transfer" -T /usr/bin/codesign >/dev/null
printf 'Created "%s" in the login Keychain.\n' "$name"
printf 'If macOS asks whether codesign may use this key, choose Always Allow.\n'
