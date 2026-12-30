#!/usr/bin/env bash
# À partir de build/Calliope.app : Calliope.dmg (installation) et Calliope.zip (mise à jour).
set -euo pipefail
cd "$(dirname "$0")/.."

FOLDER="$(mktemp -d)"
trap 'rm -rf "$FOLDER"' EXIT
rm -f build/Calliope.dmg build/Calliope.zip
ditto -c -k --keepParent build/Calliope.app build/Calliope.zip

ditto build/Calliope.app "$FOLDER/Calliope.app"
ln -s /Applications "$FOLDER/Applications"
# hdiutil échoue parfois avec « Resource busy » : on réessaie.
for attempt in 1 2 3; do
  if hdiutil create -volname Calliope -srcfolder "$FOLDER" -ov -format UDZO build/Calliope.dmg; then break; fi
  [ "$attempt" -lt 3 ] || exit 1
  sleep 5
done
echo "✓ build/Calliope.dmg et build/Calliope.zip prêts."
