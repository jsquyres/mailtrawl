#!/bin/bash
# Creates a self-signed code-signing certificate, "MailTrawl Local Signing",
# in the login keychain, and trusts it for code signing.
#
# Why: an ad-hoc signed app looks like a different app to macOS after every
# rebuild, so Full Disk Access and Contacts permission are lost each time.
# Signed with one stable certificate, every build is the same app and the
# permissions stay. build-app.sh uses this certificate when it exists.
#
# macOS asks for your password once, to trust the certificate.
set -euo pipefail

NAME="MailTrawl Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if [[ "$(security find-identity -v -p codesigning)" == *"\"$NAME\""* ]]; then
    echo "\"$NAME\" already exists and is trusted for code signing."
    exit 0
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

trust() {
    echo "macOS will ask for your password to trust it for code signing…"
    if ! security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$1"; then
        echo "\"$NAME\" is in your keychain but isn't trusted yet. Run this again to finish." >&2
        exit 1
    fi
    security find-identity -v -p codesigning | grep "\"$NAME\"" \
        && echo "Done. Rebuild with scripts/build-app.sh, then grant Full Disk Access once more."
}

# Imported by an earlier run that stopped before trusting it: finish that,
# rather than add a second certificate with the same name.
if [[ "$(security find-identity -p codesigning "$KEYCHAIN")" == *"\"$NAME\""* ]]; then
    security find-certificate -c "$NAME" -p "$KEYCHAIN" > "$TMP/cert.pem"
    trust "$TMP/cert.pem"
    exit 0
fi

cat > "$TMP/cert.conf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

# /usr/bin/openssl (LibreSSL) writes a PKCS#12 file that `security` can import.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -config "$TMP/cert.conf" -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
PASS=$(/usr/bin/openssl rand -hex 16)
/usr/bin/openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
    -name "$NAME" -passout "pass:$PASS" -out "$TMP/cert.p12"

# Let codesign use the key without asking each time.
security import "$TMP/cert.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign >/dev/null
echo "Imported \"$NAME\" into the login keychain."

trust "$TMP/cert.pem"
