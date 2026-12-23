#!/bin/bash
# Tests the hook scripts in a throwaway HOME. Never touches your real settings.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
export HOME; HOME=$(mktemp -d) || exit 1
trap 'rm -rf "$HOME"' EXIT
mkdir -p "$HOME/.claude"
s="$HOME/.claude/settings.json"; f="$HOME/.punpun-me-token/claude.json"; hook="$HOME/.punpun-me-token/statusline.sh"
later=$(($(date +%s) + 3600)); past=$(($(date +%s) - 10)); failures=0
window() { jq -nc --argjson u "$1" --argjson r "$later" '{used_percentage: $u, resets_at: $r, extra: 1}'; }
both=$(jq -nc --argjson a "$(window 33.6)" --argjson b "$(window 41)" '{email: "x", rate_limits: {five_hour: $a, seven_day: $b}}')
one=$(jq -nc --argjson a "$(window 50)" '{rate_limits: {five_hour: $a}}')
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2], got [$3]"; failures=$((failures + 1)); fi; }

echo '{"theme":"dark","n":{"a":[1,2]}}' >"$s"; chmod 600 "$s"; cp "$s" "$HOME/before"
"$here/install-hook.sh" >/dev/null
check "install keeps other settings" "$(jq -S . "$HOME/before")" "$(jq -S 'del(.statusLine)' "$s")"
check "install keeps permissions" 600 "$(stat -f %Lp "$s")"
check "no data" "5h – · 7d –" "$(echo '{}' | "$hook")"
check "no data writes no file" no "$([ -e "$f" ] && echo yes || echo no)"
check "normal" "5h 34% · 7d 41%" "$(printf '%s' "$both" | "$hook")"
check "saves only known fields" '["five_hour","resets_at","resets_at","seven_day","updated_at","used_percentage","used_percentage"]' "$(jq -c '[.. | objects | keys[]] | sort' "$f")"
check "one window missing keeps the other" "5h 50% · 7d 41%" "$(printf '%s' "$one" | "$hook")"
check "rate_limits missing keeps both" "5h 50% · 7d 41%" "$(echo '{}' | "$hook")"
jq -c ".five_hour.resets_at=$past" "$f" >"$HOME/t" && mv "$HOME/t" "$f"
check "expired shows dash" "5h – · 7d 41%" "$(echo '{}' | "$hook")"
huge='{"rate_limits":{"five_hour":{"used_percentage":1e300,"resets_at":1e300},"seven_day":{"used_percentage":5,"resets_at":1e300}}}'
check "absurd values are ignored" "5h – · 7d 41%" "$(printf '%s' "$huge" | "$hook")"
check "bad input still prints" "5h – · 7d –" "$(echo 'nope' | "$hook")"
check "no temp files left" 0 "$(find "$HOME/.punpun-me-token" -name '.claude.*' | wc -l | tr -d ' ')"
"$here/uninstall-hook.sh" >/dev/null
check "uninstall restores settings" "$(jq -S . "$HOME/before")" "$(jq -S . "$s")"

echo '{"statusLine":{"type":"command","command":"printf \"mine \"; jq -r .x","padding":2}}' >"$s"; cp "$s" "$HOME/before"
"$here/install-hook.sh" >/dev/null; "$here/install-hook.sh" >/dev/null
check "existing statusLine is wrapped" "mine 7" "$(echo '{"x":7}' | "$hook")"
check "wrapping keeps padding" 2 "$(jq .statusLine.padding "$s")"
"$here/uninstall-hook.sh" >/dev/null
check "uninstall restores wrapped line" "$(jq -S . "$HOME/before")" "$(jq -S . "$s")"
[ "$failures" = 0 ] && echo "All hook tests passed"
exit "$failures"
