#!/usr/bin/env bash
set -euo pipefail
umask 077

config_dir="$HOME/Library/Application Support/EasyMacTools"
identity_file="$config_dir/local-signing.sha1"
certificate_name="EasyMacTools Local Code Signing"
keychain=$( { security login-keychain -d user || security default-keychain -d user; } \
    | sed -n 's/^[[:space:]]*"\(.*\)"[[:space:]]*$/\1/p')
if [[ ! -f "$keychain" ]]; then
    echo "The macOS login keychain is unavailable." >&2
    exit 1
fi

identities=$(security find-identity -p codesigning "$keychain")
if [[ -e "$identity_file" ]]; then
    fingerprint=$(cat "$identity_file")
    if [[ "$fingerprint" =~ ^[[:xdigit:]]{40}$ ]] && grep -Fq -- "$fingerprint" <<< "$identities"; then
        echo "Reusing the configured EasyMacTools signing identity."
        exit 0
    fi
    echo "Restore the configured EasyMacTools identity in the login keychain before rebuilding." >&2
    exit 1
fi

fingerprint=$(awk -v name="$certificate_name" 'index($0, "\"" name "\"") { print $2 }' <<< "$identities" | sort -u)
if [[ -z "$fingerprint" ]]; then
    work=$(mktemp -d "${TMPDIR:-/tmp}/easymactools-signing.XXXXXX")
    trap 'rm -rf -- "$work"' EXIT
    cat > "$work/openssl.cnf" <<'CONFIG'
[req]
prompt = no
distinguished_name = subject
x509_extensions = signing
[subject]
CN = EasyMacTools Local Code Signing
[signing]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = codeSigning
CONFIG
    openssl req -x509 -newkey rsa:3072 -nodes -sha256 -days 3650 -config "$work/openssl.cnf" \
        -keyout "$work/key.pem" -out "$work/certificate.pem"
    password=$(openssl rand -hex 24)
    openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/certificate.pem" -out "$work/identity.p12" \
        -passout "pass:$password" -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1
    fingerprint=$(openssl x509 -in "$work/certificate.pem" -noout -fingerprint -sha1 | cut -d= -f2 | tr -d ':')
    security import "$work/identity.p12" -k "$keychain" -P "$password" -x -T /usr/bin/codesign
fi

if [[ ! "$fingerprint" =~ ^[[:xdigit:]]{40}$ ]]; then
    echo "More than one EasyMacTools signing identity exists in the login keychain." >&2
    exit 1
fi
identities=$(security find-identity -p codesigning "$keychain")
grep -Fq -- "$fingerprint" <<< "$identities"
mkdir -p "$config_dir"
pending=$(mktemp "$config_dir/.local-signing.XXXXXX")
printf '%s\n' "$fingerprint" > "$pending"
mv "$pending" "$identity_file"
echo "EasyMacTools local signing is configured. Future builds reuse this identity."
