# Neovim Decorations & RPC

## Control Path

Use `<skill-dir>/scripts/tour` which wraps RPC via `tour-nvim.lua`. Saves socket/block state automatically.

```sh
TOUR="<skill-dir>/scripts/tour"
"$TOUR" open "file.rb"      # split pane, wait for RPC, save state
"$TOUR" --sock PATH ...     # override socket
"$TOUR" info                # show saved socket/block_id
```

Fallback if no `--listen`: find socket via `lsof -U -a -p "$NVIM_PID"`.

## Navigation

Stops in **Quickfix** (`]q`/`[q`), points in **Location list** (`]l`/`[l`). No custom keymaps needed.

| Scope | Keys | Action |
|-------|------|--------|
| Stops | `]q`/`[q` | Next/prev stop |
| Stops | `:copen` | Stop list |
| Points | `]l`/`[l` | Next/prev `①②③` (opens popover) |

## Decoration Palette

- **One accent color** for all marks (`TourSign`/`TourSpan`)
- **Winbar** pins `title` + `summary` at top
- **Gutter rail** (`range`) frames focal block with `┃`
- **Badges** place `①②③` signs, populate loclist, show popovers on `]l`/`CursorHold`
- **Spans** underline expressions (prefer `"match": "substring"`)
- **EOL hints** (`badges.text`) optional, short lines only

**Avoid:** background slabs, banners, `vim.diagnostic`, `overlay`/`right_align`, multi-color

## Commands

### `stop` — navigate + mark

```json
{
  "qf_index": 2,
  "file": "path/to/file.rb",
  "line": 46,
  "scroll": "center",
  "title": "[2/5] Symbol",
  "summary": "One-line takeaway",
  "range": {"start": 38, "end": 56},
  "spans": [{"line": 42, "match": "expression"}],
  "badges": [
    {"line": 42, "sign": "①", "summary": "Popover text", "detail": "Extended markdown"},
    {"line": 49, "sign": "②", "text": "eol hint", "summary": "..."}
  ]
}
```

Returns: `{file, cursor, topline, botline, skipped_eol_badges, ...}`

### Other commands

| Command | Effect |
|---------|--------|
| `ping` | Verify RPC, return state |
| `state` | Current file, cursor, viewport, mode |
| `qflist` | `{"title":"...", "items":[{"file":"...", "line":N, "text":"..."}]}` |
| `annotate` | Add marks without clearing/jumping |
| `compare` | Side-by-side vsplit (≥120 cols) |
| `unsplit` | Close compare split |
| `diagram` | ASCII diagram in scratch split |
| `clear` | Remove all tour marks |
| `close` | Quit (refuses unsaved; `--force` overrides) |
