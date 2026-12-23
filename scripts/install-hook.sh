#!/bin/bash
# Adds the Punpun Me Token statusLine hook to Claude Code, keeping every other setting.
set -euo pipefail
umask 077
here=$(cd "$(dirname "$0")" && pwd)
dir="$HOME/.punpun-me-token"
settings="$HOME/.claude/settings.json"
hook='"$HOME/.punpun-me-token/statusline.sh"'
export PATH="/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin"
command -v jq >/dev/null || { echo "jq is required (built into macOS 15 and later)." >&2; exit 1; }

mkdir -p "$dir" "$HOME/.claude"
[ -e "$settings" ] || echo '{}' >"$settings"
settings=$(realpath "$settings")
jq -e 'type == "object"' "$settings" >/dev/null || { echo "$settings is not a JSON object; nothing changed." >&2; exit 1; }

install -m 700 "$here/statusline.sh" "$dir/statusline.sh"
if [ "$(jq -r '.statusLine.command? // ""' "$settings")" = "$hook" ]; then
  echo "Hook already installed; script updated."
  exit 0
fi

backup="$dir/settings.json.backup-$(date +%Y%m%d-%H%M%S)"
cp -p "$settings" "$backup"
# Remember the previous statusLine (or null) so uninstall can put it back.
jq '.statusLine // null' "$settings" >"$dir/original-statusline.json"
jq -j '.statusLine.command? // ""' "$settings" >"$dir/wrapped-command"

tmp=$(mktemp "$settings.XXXXXX")
trap 'rm -f "$tmp"' EXIT
jq --arg hook "$hook" '.statusLine = ((.statusLine // {}) + {type: "command", command: $hook})' "$settings" >"$tmp"
chmod "$(stat -f %Lp "$settings")" "$tmp"
mv -f "$tmp" "$settings"
echo "Hook installed. Backup: $backup"
