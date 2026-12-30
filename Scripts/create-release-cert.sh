#!/usr/bin/env bash
# À faire une seule fois : crée le certificat « Calliope Release » et prépare le secret GitHub qui
# permet de publier les mises à jour.
#
#   Scripts/create-release-cert.sh
#
# Le certificat reste le même à chaque version : les autorisations (micro, Accessibilité) sont
# conservées, et Calliope refuse toute mise à jour signée autrement. Ne partagez jamais ce secret.
set -euo pipefail

NAME="Calliope Release"
KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"
PAGE="https://github.com/Subcher/Calliope/settings/secrets/actions/new"

if security find-identity -p codesigning 2>/dev/null | grep -F "\"${NAME}\"" >/dev/null; then
  echo "✗ Le certificat « ${NAME} » existe déjà sur ce Mac." >&2
  echo "  Si le secret GitHub est en place, il n'y a rien à faire. Pour recommencer à zéro, supprimez" >&2
  echo "  « ${NAME} » dans Trousseaux d'accès, puis relancez ce script." >&2
  exit 1
fi

OPENSSL=/usr/bin/openssl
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
"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 7300 \
  -config "$WORK/cert.conf" -extensions ext \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
PASSWORD="$("$OPENSSL" rand -hex 24)"
"$OPENSSL" pkcs12 -export $LEGACY -name "$NAME" \
  -inkey "$WORK/key.pem" -in "$WORK/cert.pem" \
  -out "$WORK/cert.p12" -passout "pass:${PASSWORD}"

echo "→ Ajout au trousseau de session (macOS peut demander votre mot de passe)…"
security import "$WORK/cert.p12" -k "$KEYCHAIN" -P "$PASSWORD" -T /usr/bin/codesign >/dev/null

printf '%s:%s' "$PASSWORD" "$(base64 < "$WORK/cert.p12" | tr -d '\n')" | pbcopy
open "$PAGE"
cat <<TEXT

✓ Certificat créé. Le secret est copié dans le presse-papiers.

Sur la page GitHub qui vient de s'ouvrir :
  1. Name   : CALLIOPE_SIGNING_CERT
  2. Secret : collez avec ⌘V
  3. Cliquez sur « Add secret »

TEXT
read -r -p "Une fois le secret enregistré, appuyez sur Entrée (le presse-papiers sera vidé)… " _
pbcopy < /dev/null
echo "✓ Terminé. La prochaine modification poussée sur GitHub publiera l'app."
