#!/usr/bin/env bash
set -euo pipefail

CERT_NAME="${MINIBOX_SIGN_IDENTITY:-MiniBox Local Dev}"
KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"

has_admin_trust() {
  security dump-trust-settings -d 2>/dev/null | awk -v cert="$CERT_NAME" '
    /^Cert [0-9]+: / {
      sub(/^Cert [0-9]+: /, "")
      selected = ($0 == cert || $0 == "\"" cert "\"")
      signing = 1
    }
    selected && /Trust Setting [0-9]+:/ { signing = 1 }
    selected && /Policy OID/ { signing = /Code Signing|codeSign/ }
    selected && signing && /Result Type.*TrustRoot/ { trusted = 1 }
    END { exit !trusted }
  '
}

trust_certificate() {
  local cert_pem="$1" answer
  if has_admin_trust; then
    echo "✅ '$CERT_NAME' has admin trust for Code Signing."
    return 0
  fi
  echo "⚠️  '$CERT_NAME' lacks admin trust for Code Signing." >&2
  echo "    User trust alone may leave the system TCC service (tccd) unable to recognize rebuilds." >&2
  if [[ -t 0 ]] && read -r -p "Trust '$CERT_NAME' system-wide for Code Signing with sudo? [y/N] " answer &&
      [[ "$answer" == [yY] ]]; then
    if sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$cert_pem" &&
        has_admin_trust; then
      echo "✅ Verified admin trust for '$CERT_NAME'."
      return 0
    fi
    echo "Could not verify admin trust." >&2
  fi
  # The EXIT trap removes the original PEM. Export a fresh public certificate on retry.
  echo "To finish setup, run this command in Terminal:" >&2
  printf '%s\n' '(cert_pem="$(mktemp)" || exit 1' >&2
  printf 'trap '\''rm -f "$cert_pem"'\'' EXIT\nsecurity find-certificate -c %q -p %q > "$cert_pem" &&\n' "$CERT_NAME" "$KEYCHAIN" >&2
  echo 'sudo security add-trusted-cert -d -r trustRoot -p codeSign -k /Library/Keychains/System.keychain "$cert_pem")' >&2
  return 1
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
