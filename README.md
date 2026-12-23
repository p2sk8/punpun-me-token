# Punpun Me Token

A macOS 14+ menu bar app showing how much of your Claude and Antigravity limits you have used, e.g. `C 34% · A 12%`. `C` is Claude's 5-hour window. `A` is Antigravity's most-used limit. `–` means unknown.

## Install

Needs Xcode or the Command Line Tools, `jq` (built into macOS 15+), and the Antigravity CLI `agy`, signed in.

```bash
./build.sh
```

```bash
./scripts/install-hook.sh
```

Then move `dist/Punpun Me Token.app` to `/Applications` and open it. Do this before turning on Launch at Login.

## Where the numbers come from

- **Claude:** Claude Code's official `statusLine` hook runs `~/.punpun-me-token/statusline.sh`, which saves the two limits to `~/.punpun-me-token/claude.json`. They update only when Claude Code runs the hook, after a reply in a terminal session. If you already had a statusLine, its output is still shown.
- **Antigravity:** runs `agy usage --json` every 60 seconds while the Antigravity app is open. When it is closed, the last value is marked stale.

The app makes no network connections and reads no credentials. `agy` uses its own sign-in and contacts Google to fetch the quota.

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
