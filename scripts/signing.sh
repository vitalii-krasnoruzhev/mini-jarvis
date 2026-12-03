#!/bin/bash
# One permanent local signing identity, so macOS keeps the privacy permissions after a rebuild.
# It lives in its own keychain; system trust and the login keychain are not changed.
set -euo pipefail
umask 077
DIR="$HOME/Library/Application Support/Mini Jarvis/signing"
KEYCHAIN="$DIR/signing.keychain-db"
NAME="Mini Jarvis Local Signing"
if [[ ! -e "$DIR" ]]; then
  WORK="$(mktemp -d "$(dirname "$DIR")/signing.XXXXXX")"
  trap 'rm -rf "$WORK"' EXIT
  /usr/bin/openssl rand -hex 32 > "$WORK/password"
  printf '[req]\ndistinguished_name=dn\nx509_extensions=v3\nprompt=no\n[dn]\nCN=%s\n[v3]\nbasicConstraints=critical,CA:false\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' "$NAME" > "$WORK/c.cnf"
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout "$WORK/k.pem" -out "$WORK/c.pem" -days 3650 -config "$WORK/c.cnf" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$WORK/k.pem" -in "$WORK/c.pem" -out "$WORK/i.p12" -passout "file:$WORK/password" -name "$NAME"
  PASSWORD="$(cat "$WORK/password")"
  security create-keychain -p "$PASSWORD" "$WORK/signing.keychain-db" >&2
  security import "$WORK/i.p12" -k "$WORK/signing.keychain-db" -P "$PASSWORD" -T /usr/bin/codesign >&2
  security set-key-partition-list -S apple-tool:,apple: -s -k "$PASSWORD" "$WORK/signing.keychain-db" >/dev/null
  rm -f "$WORK/k.pem" "$WORK/i.p12" "$WORK/c.cnf"
  mv "$WORK" "$DIR"
  trap - EXIT
fi
security unlock-keychain -p "$(cat "$DIR/password")" "$KEYCHAIN"
IDENTITY="$(security find-identity -p codesigning "$KEYCHAIN" | awk -v name="\"$NAME\"" 'index($0, name) {print $2; exit}')"
[[ -n "$IDENTITY" ]] || { printf 'Signing identity is missing in %s\n' "$KEYCHAIN" >&2; exit 1; }
printf '%s' "$IDENTITY"
