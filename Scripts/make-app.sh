#!/usr/bin/env bash
# Construit Calliope.app à partir du package SwiftPM, puis le signe localement.
#
#   Scripts/make-app.sh            # version optimisée (release)
#   Scripts/make-app.sh debug      # version de débogage
#
# Signature : avec le certificat « Calliope Release » (celui des versions publiées, créé par
# Scripts/create-release-cert.sh), sinon « Calliope Dev » (Scripts/create-signing-cert.sh), sinon
# « ad hoc ». macOS lie les autorisations (micro,
# Accessibilité) à la signature : en ad hoc, il faut les redonner après chaque recompilation.
# Autre certificat : CALLIOPE_SIGN_IDENTITY="Mon certificat" Scripts/make-app.sh
set -euo pipefail

cd "$(dirname "$0")/.."
CONFIGURATION="${1:-release}"
REQUESTED="${CALLIOPE_SIGN_IDENTITY:-}"
APP="build/Calliope.app"

# Le certificat demandé existe-t-il (avec sa clé privée) dans les trousseaux ?
# Sinon, codesign échoue avec « The specified item could not be found in the keychain » :
# on le signale clairement et on signe « ad hoc » pour que l'app fonctionne quand même.
IDENTITIES="$(security find-identity -p codesigning 2>/dev/null || true)"
IDENTITY="Calliope Dev"
[[ "$IDENTITIES" == *"\"Calliope Release\""* ]] && IDENTITY="Calliope Release"
[ -n "$REQUESTED" ] && IDENTITY="$REQUESTED"
if [ "$IDENTITY" != "-" ] && [[ "$IDENTITIES" != *"\"${IDENTITY}\""* ]]; then
  echo "⚠︎ Certificat « ${IDENTITY} » introuvable : signature « ad hoc »."
  echo "  macOS redemandera l'autorisation Accessibilité après chaque recompilation."
  if [ -n "$REQUESTED" ]; then
    echo "  Certificats de signature disponibles :"
    echo "$IDENTITIES" | sed 's/^/    /'
  else
    echo "  Pour l'éviter, une seule fois : Scripts/create-signing-cert.sh"
  fi
  IDENTITY="-"
fi

echo "→ Compilation (${CONFIGURATION})…"
swift build -c "$CONFIGURATION" --product Calliope
BIN_DIR="$(swift build -c "$CONFIGURATION" --show-bin-path)"

echo "→ Assemblage de ${APP}…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Calliope" "$APP/Contents/MacOS/Calliope"
cp Support/Info.plist "$APP/Contents/Info.plist"
# Version : 1.0.<nombre de commits>, comparée par la mise à jour automatique.
BUILD="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
/usr/libexec/PlistBuddy -c "Set CFBundleShortVersionString 1.0.${BUILD}" -c "Set CFBundleVersion ${BUILD}" "$APP/Contents/Info.plist"
# Icône : toutes les tailles à partir d'une seule image.
if [ -f Support/AppIcon.png ]; then
  ICONSET="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$ICONSET"
  for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Support/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size * 2))" "$((size * 2))" Support/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
fi
# Templates par défaut, recopiés dans ~/Library/Application Support/Calliope/Templates au lancement.
cp -R Templates "$APP/Contents/Resources/Templates"
# Programmes scolaires officiels ; les corrections de l'enseignant sont gardées ailleurs.
cp -R Programmes "$APP/Contents/Resources/Programmes"
# Polices livrées avec Calliope (OpenDyslexic, licence SIL OFL).
cp -R Fonts "$APP/Contents/Resources/Fonts"
# Ressources éventuelles produites par SwiftPM pour les dépendances.
for bundle in "$BIN_DIR"/*.bundle; do
  [ -e "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done

echo "→ Signature (identité : ${IDENTITY/#-/ad hoc})…"
codesign --force --deep --sign "$IDENTITY" --entitlements Support/Calliope.entitlements "$APP"
codesign --verify --verbose=1 "$APP"

echo "✓ ${APP} prêt. Lancez-le avec : open ${APP}"
