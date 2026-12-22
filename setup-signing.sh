#!/bin/bash
# One-time: makes a local signing identity so macOS keeps the Accessibility grant across rebuilds.
# (An unsigned build gets a new identity every time, and the grant would have to be redone.)
set -euo pipefail
NAME="Chrome Sidebar Local"
KC="$HOME/Library/Keychains/chrome-sidebar-signing.keychain-db"
PW="chrome-sidebar"   # protects only this throwaway signing key
if security find-identity -p codesigning "$KC" 2>/dev/null | grep -q "$NAME"; then echo "signing identity exists"; exit 0; fi
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cat > "$T/c.cnf" <<CNF
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$NAME
[ext]
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
basicConstraints=critical,CA:false
CNF
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$T/c.cnf" -keyout "$T/k.pem" -out "$T/c.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$T/k.pem" -in "$T/c.pem" -out "$T/id.p12" -passout pass:x -name "$NAME"
[ -f "$KC" ] || security create-keychain -p "$PW" "$KC"
security set-keychain-settings "$KC"
security unlock-keychain -p "$PW" "$KC"
security import "$T/id.p12" -k "$KC" -P x -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$PW" "$KC" >/dev/null
# Add to the keychain search list, keeping what is already there.
security list-keychains -d user -s $(security list-keychains -d user | tr -d '"') "$KC"
echo "created signing identity"
