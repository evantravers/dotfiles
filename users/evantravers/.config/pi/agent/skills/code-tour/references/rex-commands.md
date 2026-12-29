# Rex Commands for Guided Code Tours

This reference documents the core `rex` CLI commands needed to open, inspect, arrange, and clean up a companion Neovim pane beside the chat pane during a guided code tour.

## 1. Identify the Current Session, Pane, and Client

Rex injects `$REX_BLOCK` into the agent's terminal. Most commands automatically target the session containing `$REX_BLOCK`.

```sh
# Confirm connection, session_id, window_id, and current block_id
rex whoami --json

# Inspect active window and layout in the current session
rex session inspect --json

# Check which Rex client apps are attached (note: client ls needs -s)
rex client ls -s "$REX_BLOCK"
```

- Check the prompt's `<rex-client .../>` tag when present. On `platform="ios"` (small screen), ask before opening side-by-side splits and prefer narrower/minimal layouts or a separate tab (`rex window new`).
- If `$REX_BLOCK` is unset or stale, fall back to `rex whoami --json` and `rex ls --json` and pass `-s SESSION` / `-b BLOCK` explicitly.

## 2. Launch Neovim in a Split Beside Chat

Use `scripts/tour open` to launch Neovim anchored to `$REX_BLOCK` (falling back to `rex whoami --json`), wait until RPC answers `ping`, and save `{socket, block_id}` for the current pane:

```sh
<skill-dir>/scripts/tour open "$FIRST_FILE"

# Optional layout overrides (e.g. narrow/vertical displays)
<skill-dir>/scripts/tour open --split=below --ratio=55 "$FIRST_FILE"
```

### Why each underlying `rex split` flag matters

`scripts/tour open` invokes `rex split` with these flags under the hood:

| Flag | Purpose |
| --- | --- |
| `-b "$REX_BLOCK"` | Anchors the split next to the agent's chat pane rather than wherever focus moved. |
| `--split=right` | Places code beside chat (override with `--split=above` / `--split=below` on narrow/vertical displays). |
| `--ratio 60` | Gives code 60% width so lines + EOL virtual text hints fit comfortably. |
| `--focus=false` | Keeps cursor/keyboard focus in the chat pane so the user can answer questions immediately. |
| `--label Tour` | Labels the pane cleanly in the Rex UI. |
| `-c "$PWD"` | Starts Neovim in the repository root so relative paths, LSP, and quickfix resolve cleanly. |
| `--json` | Emits `.block_ids[0]` (`NVIM_BLOCK`) for health checks, layout changes, and cleanup. |
| `-- nvim --listen "$TOUR_SOCK"` | Opens a deterministic Unix RPC socket for flicker-free programmatic control. |

**Do not pass `--wait` or `--keep-open`** for Neovim: it is an interactive long-running process, and its pane should close naturally when the editor exits.

Run `<skill-dir>/scripts/tour info` anytime to inspect the saved `block_id` (`NVIM_BLOCK`) and `socket` (`TOUR_SOCK`).

## 3. Monitor Pane Health, Size, and Screen State

Use `rex block call` and `rex capture` to verify Neovim is alive, check viewport dimensions, or sanity-check rendered output.

```sh
# Confirm nvim is still running in the foreground (.last_exit == null, .foreground.name == "nvim")
rex block call -b "$NVIM_BLOCK" process

# Confirm alternate screen is active (.screen == "alternate")
rex block call -b "$NVIM_BLOCK" modes

# Read terminal dimensions ({columns, rows}) to decide whether vsplits or wide badges fit
rex block call -b "$NVIM_BLOCK" size

# Snapshot the live screen (useful to verify banners/badges didn't wrap awkwardly)
rex capture -b "$NVIM_BLOCK" --trim
```

## 4. Adjust Layout During the Tour

```sh
# Shift focus to Neovim if the user wants to explore manually, or back to chat
rex focus "$NVIM_BLOCK"
rex focus "$REX_BLOCK"

# Temporarily maximize Neovim for a wide file, then restore the side-by-side split
rex zoom "$NVIM_BLOCK" --on
rex zoom "$NVIM_BLOCK" --off

# Resize panes via API (rex resize CLI is not implemented yet)
rex api describe session.resize_pane --json
rex api call -s "$REX_BLOCK" session.resize_pane '{...}'
```

## 5. Fallback Input (Only When RPC Is Unavailable)

Prefer Neovim's RPC socket over terminal keystrokes. Only use `rex send` / `rex send-key` as a last resort when attaching to a pane whose socket cannot be reached:

```sh
rex send-key -b "$NVIM_BLOCK" escape
rex send --submit -b "$NVIM_BLOCK" ':edit path/to/file.rb'
```

Note: `rex send-key` treats letter key names as case-insensitive (use `shift+g` for `G`, or `rex send` for exact text). Never send input to `$REX_BLOCK`.

## 6. Remote Rex Hosts (`-S HOST`)

When the codebase lives on another Rex host, forward Neovim's Unix socket locally over Rex so the exact same RPC script works unchanged:

```sh
# 1. Start nvim on the remote host with --listen "$REMOTE_SOCK"
# 2. Forward the remote Unix socket to a local socket path
rex -S "$HOST" forward new -L "$LOCAL_SOCK:$REMOTE_SOCK"

# 3. Point scripts/tour at the forwarded socket
<skill-dir>/scripts/tour --sock "$LOCAL_SOCK" ping
```

Close the forward (`rex forward ls` / `rex forward close`) during cleanup.

## 7. Clean Up After the Tour

1. First ask the user if they want to keep Neovim open to explore on their own, clear decorations only (`<skill-dir>/scripts/tour clear`), or close the Tour pane.
2. Close cleanly with `scripts/tour close`, which runs RPC `quit` (refusing if any buffer has unsaved changes unless `--force` is passed), falls back to `rex block close "$NVIM_BLOCK"` if the pane is still open, and removes the socket and state file:

```sh
<skill-dir>/scripts/tour close

# Only if the user explicitly wants to discard unsaved edits:
<skill-dir>/scripts/tour close --force
```
