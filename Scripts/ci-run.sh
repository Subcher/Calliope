#!/usr/bin/env bash
# Lance une commande sur GitHub ; si elle échoue, résume ses erreurs dans une annotation.
set -uo pipefail
LOG="$(mktemp)"
"$@" 2>&1 | tee "$LOG"
STATUS=${PIPESTATUS[0]}
if [ "$STATUS" -ne 0 ]; then
  SUMMARY="$(grep -E "error:|✘|✗|recorded an issue" "$LOG" | sort -u | head -60 | cut -c1-400)"
  [ -n "$SUMMARY" ] || SUMMARY="$(tail -30 "$LOG" | cut -c1-400)"
  SUMMARY="${SUMMARY//'%'/%25}"
  echo "::error title=Echec::${SUMMARY//$'\n'/%0A}"
fi
exit "$STATUS"
