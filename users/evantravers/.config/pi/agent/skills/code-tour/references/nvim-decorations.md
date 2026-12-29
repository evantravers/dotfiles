# Controlling & Decorating Neovim Without Obscuring Code

This reference covers (1) how to drive Neovim cleanly when launched through Rex, and (2) the ranked, native-feeling Neovim decoration paths that guide the eye **without visual noise or obscuring code**.

## 1. Control Paths (Best to Fallback)

### Path A (Recommended): Dedicated RPC Socket via `scripts/tour` (`nvim -l`)

Launch Neovim with `scripts/tour open` (which passes `--listen "$TOUR_SOCK"` and saves the socket/block state) and drive it through `scripts/tour`, which wraps `nvim --clean -u NONE -l scripts/tour-nvim.lua`:

```sh
<skill-dir>/scripts/tour <command> [json|-]

# Or target an explicit socket directly:
<skill-dir>/scripts/tour --sock "$TOUR_SOCK" <command> [json|-]
```

**Why RPC beats terminal keystrokes:**
- **Zero visual artifacts:** Does not flash the command line (essential when `cmdheight=0` or `vim._core.ui2` is active).
- **Mode-safe:** Inspects `vim.api.nvim_get_mode()` before scrolling so it never yanks the user out of Insert mode or triggers mappings.
- **Atomic transitions:** Syncs quickfix, opens the file, unfolds (`zv`), centers (`zz`), clears old tour marks, populates the stop's location list, updates the sticky `winbar`, and applies new marks in one `nvim_exec_lua` call.
- **Structured feedback:** Returns JSON with `{file, cursor, topline, botline, win_width, win_height, mode, qflist, loclist, marks_placed, skipped_eol_badges}`.
- **Zero extra dependencies:** Only `nvim` itself is required.

### Path B: Quick One-Liner RPC (`--remote-expr`)

For one-off probes against `--listen "$TOUR_SOCK"`:

```sh
nvim --server "$TOUR_SOCK" --remote-expr 'line(".")'
```

### Path C: Attaching to an Existing Neovim Pane (No `--listen` Passed)

Neovim creates a default RPC socket even without `--listen`:
1. Get the Neovim PID via `rex block call -b "$NVIM_BLOCK" process` (`.foreground.pid`).
2. Find its socket via `lsof -U -a -p "$NVIM_PID"` (`nvim.<pid>.0`).
3. Pass that socket via `<skill-dir>/scripts/tour --sock "$SOCK" ...` (or directly to `scripts/tour-nvim.lua`).

### Path D (Last Resort): `rex send` / `rex send-key`

Use terminal keystrokes only if no RPC socket can be reached. Expect cmdline flashes, mapping collisions, and no structured return value.

---

## 2. Native Vim Navigation Binds (Zero Custom Keymaps Needed)

Because tour stops live in the **Quickfix list** and the current stop's marked points (`①`, `②`, `③`) live in the window-local **Location list**, Neovim's built-in bracket keymaps (and `mini.bracketed`) work out of the box—just like stepping through errors, without colliding with real LSP diagnostics (`]d` / `[d`):

| Scope | Keys | Action |
| --- | --- | --- |
| **Tour stops (Quickfix)** | `]q` / `[q` | Next / previous tour stop (also auto-updates the sticky `winbar`) |
| **Tour stops (Quickfix)** | `]Q` / `[Q` | Last / first tour stop |
| **Tour stops (Quickfix)** | `]<C-q>` / `[<C-q>` | Next / previous file in the tour |
| **Tour stops (Quickfix)** | `:copen` / `:cclose` | Open / close the full stop list |
| **Stop points (Location list)** | `]l` / `[l` | Next / previous annotated point (`①` → `②` → `③`) in the current stop (opens its popover) |
| **Stop points (Location list)** | `]L` / `[L` | Last / first annotated point in the current stop |
| **Stop points (Location list)** | `:lopen` / `:lclose` | Open / close the current stop's points drawer |

---

## 3. Minimal, Single-Color Decoration Palette

**Core principles:**
1. **Single accent color for readability.** All guide marks (gutter signs and underlined spans) use ONE calm theme accent (`DiagnosticInfo.fg`, overridable via `vim.g.code_tour_accent_group`), while structural rails and optional EOL hints stay neutral (`NonText` / `Comment`). No multi-color rainbow noise.
2. **Sticky summary in `winbar`.** Pin the stop heading and 1-line summary at row 0 of the window using Neovim's native `WinBar` highlight (`  [1/7] Title — 1-line summary  %=  relative/path  `). It stays visible while scrolling and never obscures code.
3. **Isolate everything in one namespace** (`vim.api.nvim_create_namespace("code_tour")`) and **never modify buffer text**.
4. **Divide labor cleanly:** Put numbered signposts (`①`, `②`), underlines, and the sticky 1-line `winbar` summary in Neovim; put deeper explanations and comprehension questions in the Rex chat pane.

### Tier 1 — Primary Quiet Decorations (Default Toolkit)

| Mechanism | Neovim API | Visual Effect | Design Rules |
| --- | --- | --- | --- |
| **Quickfix + Location Lists** | `setqflist` / `setloclist` | Native `]q`/`[q` (stops) and `]l`/`[l` (points in stop) | Always load `qflist` at tour start and pass `qf_index` on every `stop`. `badges` automatically populate the location list. |
| **Sticky Summary `winbar`** | `vim.wo[win].winbar` | Full-width native top bar: `[2/6] Charge — locks row before calling Stripe    app/services/billing/charge.rb` | Always pass `title` + a crisp 1-line `summary` on `stop`. Truncates gracefully (`%<`) and updates automatically on `]q`/`[q`. |
| **Gutter Rail (`range`)** | `extmark`: `sign_text = "┃"` + `number_hl_group` | Single-column neutral rail framing the focal block | **No background slab.** Automatically skips rows that have a numbered badge sign so you never get `②┃`. |
| **Numbered Gutter Signs (`badges`)** | `extmark`: `sign_text = "①"`, `sign_hl_group = "TourSign"` | Single-color `①`, `②`, `③` in the sign column | Sits completely left of code, populates the location list (`]l`/`[l`), and attaches a native preview popover from `summary` (+ optional `detail`). |
| **Underlined Spans (`spans`)** | `extmark`: `underline = true`, `sp = accent` | Crisp single-color underline under an exact token/expression | Preserves 100% of Treesitter syntax colors without background blocks. Prefer `"match": "substring"` over column offsets. |
| **Badge Popovers** | `vim.lsp.util.open_floating_preview` | Native Markdown preview float (inherits `winborder`, auto-dismisses on move) | Opens on `]l`/`[l` selection and native `CursorHold` when the cursor rests on a `①`/`②`/`③` line. |
| **Quiet EOL Hints (`badges.text`)** | `extmark`: `virt_text_pos = "eol"`, `hl_mode = "combine"` | Neutral muted italic `  · 2–4 words` (like LSP inlay hints) | Optional and **short lines only**. Never repeat `①` in both `sign` and `text`. Auto-skipped if `< 12` columns remain so nothing clips or crowds code. |

### Tier 2 — Occasional / Structural Views

- **Side-by-Side Comparison (`compare` / `unsplit`):** `rightbelow vsplit` when `columns >= 120` to compare caller ↔ callee together. Call `unsplit` when done.
- **Scratch Split Diagram (`diagram` / `close-diagram`):** Brief ASCII architecture/sequence diagram in a `botright` scratch split (`buftype=nofile`, `q` closes) rather than a floating popup over code.
- **Unfilled Ghost-Comment Banner (`banner`):** **Omit by default** (`winbar` carries the sticky summary). Only use when an in-buffer divider is genuinely needed.
- **Tiny Line Tint (`range.shade = true`):** Opt-in `CursorLine` link for 1–3 lines only — never across a whole function.

### Tier 3 — What to Avoid

| Feature | Why to Avoid |
| --- | --- |
| **Multi-color guide tones** | Competes with syntax highlighting and creates visual clutter. Stick to one calm accent color. |
| **Full-block `line_hl_group` slabs** | Washes out contrast and clashes with minimal themes (e.g. Zenbones). |
| **Solid-background `virt_lines` banners** | Cuts the code block in half and duplicates the sticky `winbar`. |
| **Persistent / unsolicited floating popups over code** | Obscures code lines while reading chat. Badge popovers are ephemeral (`]l`/`[l` and `CursorHold`, auto-dismissing on movement); keep deeper prose in chat and the 1-line summary in `winbar`. |
| **`virt_text_pos = "overlay"` or `"right_align"`** | Overwrites real characters on long lines. Default to `"eol"` with `hl_mode = "combine"`. |
| **Writing tour marks as `vim.diagnostic`** | Collides with real LSP errors/warnings on `]d`/`[d` and triggers diagnostic virtual-line/sign configs. Use Quickfix + Location lists instead. |
| **Duplicating `①` in gutter + EOL text** | Redundant noise. Keep the number in the gutter only. |
| **`conceal` / closing folds** | Hides actual code. Always unfold with `normal! zv`. |

---

## 4. `scripts/tour` & `scripts/tour-nvim.lua` Command Reference

Run via `<skill-dir>/scripts/tour` (uses the saved state for `$REX_BLOCK`, or pass `--sock PATH` / set `TOUR_SOCK`):

```sh
TOUR="<skill-dir>/scripts/tour"
```

### `stop` — Navigate + set sticky summary + apply single-color marks

All line numbers are **1-based**. Pass `qf_index` to keep Quickfix synced, `title` + `summary` for the sticky `winbar`, and `badges` (with `summary` and optional multi-line Markdown `detail` for `]l`/`[l` + native preview popovers, plus optional short `text` for EOL hints).

```sh
"$TOUR" stop - <<'JSON'
{
  "qf_index": 2,
  "file": "app/services/billing/charge.rb",
  "line": 46,
  "scroll": "center",
  "title": "[2/5] Charge#call",
  "summary": "Locks the record before hitting Stripe so retries stay idempotent",
  "range": { "start": 38, "end": 56 },
  "spans": [
    { "line": 42, "match": "with_lock" },
    { "line": 49, "match": "idempotency_key" }
  ],
  "badges": [
    { "line": 42, "sign": "①", "text": "row lock", "summary": "Acquires DB row lock before external I/O", "detail": "Held until the transaction commits so concurrent retries wait instead of double-charging." },
    { "line": 49, "sign": "②", "text": "retry guard", "summary": "Keyed on invoice_id so retries don't double-charge" },
    { "line": 53, "sign": "③", "summary": "External Stripe gateway call (side effect)" }
  ]
}
JSON
```

Notice how clean that is:
- **Sticky `winbar`**: `[2/5] Charge#call — Locks the record before hitting Stripe so retries stay idempotent    app/services/billing/charge.rb` stays pinned at the top even as the user scrolls.
- **Single color**: `①`, `②`, `③` and the underlines on `with_lock` / `idempotency_key` all share one calm theme accent; the `┃` rail and EOL hints stay neutral muted grey.
- **Native navigation & popovers**: `]q` / `[q` jumps between stops 1..5 (updating the sticky `winbar`); `]l` / `[l` steps between `①`, `②`, `③` inside the stop and opens each point's native preview popover (also shown on `CursorHold`, inheriting Neovim's `winborder` and `updatetime`).

### Lifecycle commands (`scripts/tour`)

| Command | Arguments | Effect |
| --- | --- | --- |
| `open` | `[--split=right] [--ratio=60] [--label=Tour] [--cwd=DIR] [--focus] [--timeout=5] [file]` | Split Neovim beside `$REX_BLOCK`, wait for RPC `ping`, save state, and print JSON (`socket`, `block_id`, `nvim`). |
| `info` | none | Return resolved `socket`, `block_id`, `anchor_block`, `state_file`, and liveness flags. |
| `close` | `[--force]` | Run RPC `quit` (refuses on unsaved changes without `--force`), close Rex pane if still alive, and remove socket/state. |

### RPC commands (`scripts/tour` → `scripts/tour-nvim.lua`)

| Command | Payload | Effect |
| --- | --- | --- |
| `ping` | none | Verify RPC connection and return editor/viewport state. |
| `state` | none | Inspect current file, cursor, visible lines (`topline`..`botline`), mode, quickfix/loclist state, and open windows. |
| `annotate` | same shape as `stop` | Add extra marks during Q&A without clearing existing marks or jumping away. |
| `compare` | same shape as `stop` | Open/update a right-hand `vsplit` to compare a second file side-by-side. |
| `unsplit` | none | Close the `compare` split. |
| `diagram` | `{"title":"...","lines":[...],"height":8}` | Show an ASCII diagram in a bottom scratch split (`q` closes). |
| `close-diagram` | none | Close the diagram split. |
| `qflist` | `{"title":"...","items":[{"file":"...","line":1,"text":"..."}]}` | Populate Neovim's quickfix list with all tour stops. |
| `clear` | none | Remove all tour extmarks, clear location list, close diagram split, and restore original `winbar`. |
| `quit` | none | Clear tour state and `:qa` (refuses if any buffer has unsaved changes). |
