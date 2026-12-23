#!/bin/bash
# Restores the statusLine that existed before Punpun Me Token. Other settings, including
# any you changed since installing, are left alone.
set -euo pipefail
umask 077
dir="$HOME/.punpun-me-token"
settings="$HOME/.claude/settings.json"
hook='"$HOME/.punpun-me-token/statusline.sh"'
export PATH="/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"
[ -e "$settings" ] || { echo "No settings.json; nothing to restore."; exit 0; }
settings=$(realpath "$settings")
if [ "$(jq -r '.statusLine.command? // ""' "$settings")" != "$hook" ]; then
  echo "statusLine is not the Punpun Me Token hook; settings.json left alone."
  exit 0
fi
[ -s "$dir/original-statusline.json" ] || { echo "Missing $dir/original-statusline.json; restore from a backup in $dir." >&2; exit 1; }
tmp=$(mktemp "$settings.XXXXXX")
trap 'rm -f "$tmp"' EXIT
jq --slurpfile old "$dir/original-statusline.json" \
  'if $old[0] == null then del(.statusLine) else .statusLine = $old[0] end' "$settings" >"$tmp"
chmod "$(stat -f %Lp "$settings")" "$tmp"
mv -f "$tmp" "$settings"
echo "statusLine restored."
