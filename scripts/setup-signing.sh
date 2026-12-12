#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="${MINIBOX_SIGN_IDENTITY:-MiniBox Local Dev}"
KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"

trust_certificate() {
  local cert_pem="$1"
  if security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null | grep -Fq "\"${CERT_NAME}\""; then
    echo "✅ '$CERT_NAME' is already trusted for Code Signing."
    return 0
  fi
  echo "==> Marking '$CERT_NAME' as trusted for Code Signing so macOS TCC keeps permissions across rebuilds..."
  if sudo -n true 2>/dev/null; then
    sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$cert_pem"
  else
    security add-trusted-cert -r trustRoot -p codeSign -k "$KEYCHAIN" "$cert_pem"
  fi
  security find-identity -v -p codesigning "$KEYCHAIN" | grep -F "$CERT_NAME" || true
}

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

if security find-certificate -c "$CERT_NAME" -p "$KEYCHAIN" > "$TMP_DIR/existing.pem" 2>/dev/null && [[ -s "$TMP_DIR/existing.pem" ]]; then
  echo "✅ Local code-signing certificate '$CERT_NAME' already exists in login keychain."
  trust_certificate "$TMP_DIR/existing.pem"
  exit 0
fi

echo "==> Creating persistent local code-signing certificate '$CERT_NAME'..."
echo "    This gives MiniBox.app a stable macOS code signature so Accessibility,"
echo "    Screen Recording, and Microphone permissions persist across local rebuilds."

cat > "$TMP_DIR/cert.conf" <<EOF
[ req ]
default_bits       = 2048
distinguished_name = req_distinguished_name
x509_extensions    = v3_codesign
prompt             = no

[ req_distinguished_name ]
CN = ${CERT_NAME}

[ v3_codesign ]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
subjectKeyIdentifier = hash
EOF

openssl req -x509 -newkey rsa:2048 -nodes \
  -keyout "$TMP_DIR/key.pem" \
  -out "$TMP_DIR/cert.pem" \
  -days 3650 \
  -config "$TMP_DIR/cert.conf" \
  2>/dev/null

# Export PKCS#12 with legacy-compatible macOS keychain encryption
PASS="minibox-local-cert-import"
openssl pkcs12 -export \
  -legacy \
  -out "$TMP_DIR/cert.p12" \
  -inkey "$TMP_DIR/key.pem" \
  -in "$TMP_DIR/cert.pem" \
  -passout "pass:${PASS}" \
  2>/dev/null || \
openssl pkcs12 -export \
  -out "$TMP_DIR/cert.p12" \
  -inkey "$TMP_DIR/key.pem" \
  -in "$TMP_DIR/cert.pem" \
  -passout "pass:${PASS}" \
  2>/dev/null

security import "$TMP_DIR/cert.p12" \
  -k "$KEYCHAIN" \
  -P "$PASS" \
  -T /usr/bin/codesign \
  -T /usr/bin/security >/dev/null

trust_certificate "$TMP_DIR/cert.pem"

echo "✅ Installed & trusted '$CERT_NAME' into $KEYCHAIN."
echo "    Future runs of ./scripts/build-app.sh will automatically sign MiniBox.app with a valid trusted identity."
