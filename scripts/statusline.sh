#!/bin/bash
# Claude Code statusLine hook for Punpun Me Token.
# Saves only rate_limits.five_hour / seven_day plus a timestamp to ~/.punpun-me-token/claude.json.
umask 077
dir="$HOME/.punpun-me-token"
out="$dir/claude.json"
input=$(cat)

jq=/usr/bin/jq
[ -x "$jq" ] || jq=$(PATH="$PATH:/opt/homebrew/bin:/usr/local/bin" command -v jq)

line=""
if [ -n "$jq" ]; then
  mkdir -p "$dir"
  old=$(cat "$out" 2>/dev/null)
  # A window missing from the input keeps its saved value until resets_at passes.
  # Line 1 is the status line. Line 2 is the new file, or empty when nothing new arrived.
  result=$(printf '%s' "$input" | "$jq" -r --arg old "$old" '
    now as $now
    | def valid: type == "object" and (.used_percentage | type) == "number"
        and (.resets_at | type) == "number" and .resets_at > $now
        # Reject nonsense: the longest window is 7 days.
        and .resets_at < $now + 31 * 86400 and .used_percentage >= 0 and .used_percentage <= 1000;
      def pick: if valid then {used_percentage, resets_at} else null end;
      def show: if . then "\(.used_percentage | round)%" else "–" end;
      ($old | try fromjson catch {} | if type == "object" then . else {} end) as $saved
    | (.rate_limits | if type == "object" then . else {} end) as $new
    | ($new.five_hour | pick) as $n5 | ($new.seven_day | pick) as $n7
    | ($n5 // ($saved.five_hour | pick)) as $five
    | ($n7 // ($saved.seven_day | pick)) as $week
    | "5h \($five | show) · 7d \($week | show)",
      (if $n5 or $n7
       then {five_hour: $five, seven_day: $week, updated_at: ($now | floor)} | tojson
       else "" end)' 2>/dev/null)
  line=${result%%$'\n'*}
  json=""
  case "$result" in *$'\n'*) json=${result#*$'\n'} ;; esac
  if [ -n "$json" ] && tmp=$(mktemp "$dir/.claude.XXXXXX"); then
    trap 'rm -f "$tmp"' EXIT
    printf '%s\n' "$json" >"$tmp" && mv -f "$tmp" "$out"
  fi
fi

# If a statusLine existed before Punpun Me Token, show its output instead of ours.
if [ -s "$dir/wrapped-command" ]; then
  printf '%s' "$input" | /bin/sh -c "$(cat "$dir/wrapped-command")"
else
  printf '%s\n' "${line:-5h – · 7d –}"
fi
