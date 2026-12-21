#!/usr/bin/env bash
# Crée une fois pour toutes le certificat de signature « Calliope Dev » dans le trousseau de session.
#
#   Scripts/create-signing-cert.sh
#
# Pourquoi : macOS lie les autorisations (micro, Accessibilité) à la signature de l'app. Signée
# « ad hoc », chaque recompilation est une nouvelle app et il faut tout réautoriser. Avec ce
# certificat (auto-signé, gratuit, valable 10 ans, utilisable seulement sur ce Mac), les
# autorisations restent après chaque recompilation.
set -euo pipefail

NAME="Calliope Dev"
KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"

if security find-identity -p codesigning 2>/dev/null | grep -F "\"${NAME}\"" >/dev/null; then
  echo "✓ Le certificat « ${NAME} » existe déjà. Rien à faire."
  exit 0
fi

# OpenSSL d'Apple (LibreSSL) : son format .p12 est celui qu'accepte le trousseau.
OPENSSL=/usr/bin/openssl
# (Chaîne plutôt que tableau : un tableau vide plante le bash 3.2 de macOS avec « set -u ».)
LEGACY=""
if ! "$OPENSSL" version | grep LibreSSL >/dev/null; then LEGACY="-legacy"; fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/cert.conf" <<CONF
[req]
distinguished_name = dn
prompt = no
[dn]
CN = ${NAME}
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONF

echo "→ Création du certificat « ${NAME} »…"
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -config "$WORK/cert.conf" -extensions ext \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
# Mot de passe temporaire : le fichier .p12 ne sert qu'à l'import et est effacé ensuite.
"$OPENSSL" pkcs12 -export $LEGACY -name "$NAME" \
  -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -out "$WORK/cert.p12" -passout pass:calliope

echo "→ Ajout au trousseau de session (macOS peut demander votre mot de passe)…"
security import "$WORK/cert.p12" -k "$KEYCHAIN" -P calliope -T /usr/bin/codesign >/dev/null

if security find-identity -p codesigning | grep -F "\"${NAME}\"" >/dev/null; then
  echo "✓ Certificat « ${NAME} » prêt. Scripts/make-app.sh l'utilisera automatiquement."
else
  echo "✗ Le certificat a été importé mais n'apparaît pas comme certificat de signature." >&2
  security find-identity -p codesigning >&2
  exit 1
fi
