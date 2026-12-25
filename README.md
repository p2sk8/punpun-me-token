# Punpun Me Token

A macOS 14+ menu bar app showing how much of your Claude and Antigravity limits you have used, e.g. `C 34% · A 12%`. `C` is Claude's 5-hour window. `A` is Antigravity's Gemini 5-hour window. `–` means unknown.

Pick a theme in the dropdown: P2SK8 Cobalt (default), Native Glass, Catppuccin Mocha or Retro Terminal. They match [WhereIsPP](https://github.com/p2sk8/WhereIsPP).

![The dropdown in P2SK8 Cobalt, Catppuccin Mocha, Retro Terminal, and Native Glass in light and dark](docs/themes.png)

## Install

Needs Xcode or the Command Line Tools, `jq` (built into macOS 15+), and the Claude Code (`claude`) and Antigravity (`agy`) CLIs, both signed in.

```bash
./build.sh
```

```bash
./scripts/install-hook.sh
```

Then move `dist/Punpun Me Token.app` to `/Applications` and open it. Do this before turning on Launch at Login.

## Where the numbers come from

- **Claude:** two official sources, and the newer one wins.
  - `claude -p "/usage"` runs every 60 seconds while the Claude app or a terminal `claude` session is open. It covers the desktop app, calls no model and saves no chat. Its output is plain text, so a Claude Code update could change it. If that happens, the last value is marked stale.
  - Claude Code's `statusLine` hook runs `~/.punpun-me-token/statusline.sh` after each reply in a terminal session, which saves the two limits to `~/.punpun-me-token/claude.json`. If you already had a statusLine, its output is still shown.
- **Antigravity:** runs `agy usage --json` every 60 seconds, whether the Antigravity app is open or not, and checks again soon after the Mac wakes up. After repeated failures it waits longer between checks, and marks the last value stale if a check fails or is more than 5 minutes old.

The app makes no network connections and reads no credentials. `claude` and `agy` use their own sign-ins and contact Anthropic and Google to fetch the numbers.

## Tests

```bash
swift test
```

```bash
./scripts/test-hook.sh
```

## Uninstall

1. Turn off Launch at Login and quit the app.
2. Restore your previous `statusLine`. Other settings are left alone:

   ```bash
   ./scripts/uninstall-hook.sh
   ```

   Full copies of the original file are in `~/.punpun-me-token/settings.json.backup-*`. Copy one back only if you want to undo every later settings change too.
3. Delete `Punpun Me Token.app` and `~/.punpun-me-token`.
4. Optional: remove the CLI by deleting `~/.local/bin/agy` and the "Added by Antigravity CLI installer" lines in your shell profiles.
