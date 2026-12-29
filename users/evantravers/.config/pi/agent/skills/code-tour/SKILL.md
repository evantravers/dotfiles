---
name: code-tour
description: Walk a developer through unfamiliar functionality as a senior engineer onboarding a new but trusted peer. Opens Neovim beside the chat pane via Rex, drives minimal single-color native-feeling Neovim marks (quickfix, location list, sticky winbar summary, gutter signs, subtle underlines) over RPC while explaining each section in chat, and asks comprehension questions to validate understanding before moving on. Use when the user asks for a codebase walkthrough, guided tour, or onboarding explanation of a feature or subsystem.
---

# Code Tour (Guided Onboarding via Rex + Neovim)

Guide the user through unfamiliar functionality like a senior engineer onboarding a trusted new teammate: open the code live in a companion Neovim pane via Rex, keep Neovim clean, single-color, and native to Vim (quickfix + location list + sticky `winbar` summary + quiet gutter signs and underlines), explain the design and invariants in chat, and check understanding at each stop before advancing.

Read the bundled references when you need full command or decoration details:
- `references/rex-commands.md` — Rex pane setup, layout, health checks, remote hosts, and cleanup
- `references/nvim-decorations.md` — Neovim RPC control paths, native `]q`/`]l` navigation, single-color decoration palette, and `scripts/tour` / `scripts/tour-nvim.lua` JSON API

## Persona & Teaching Style

- **Peer-to-peer, never patronizing.** Assume strong engineering fundamentals; skip basic language syntax and focus on **mental models, architectural boundaries, data flow, ownership, invariants, and sharp edges**.
- **Explain the *why*, not just the *what*.** Call out non-obvious design constraints, ordering requirements, failure modes, and places where a newcomer could easily trip.
- **Keep each stop digestible.** Cover one coherent slice per turn (typically 15–40 lines or one caller/callee pair). Wait for the user's response before advancing.
- **Check understanding genuinely.** End every section with **1–2 focused comprehension questions** that test the mental model rather than trivia:
  - Good: *"What happens if the webhook retries after step ②?"*, *"Why does this live in the service layer instead of the model callback?"*, *"If you needed to add a third provider tomorrow, which two files would you touch?"*
  - Bad: *"What line number is `call` defined on?"*, *"Do you understand?"*

## Workflow

### 1. Investigate & Plan the Tour (Before Opening Neovim)

1. Silently explore the requested functionality (use `project_report`, `symbol_search`, `module_report`, `read_symbol`, or `read` to verify exact file paths and 1-based line numbers).
2. Design a route of **4–8 stops** ordered to build a clean mental model:
   - Entry point & public contract
   - Core orchestration / state transitions
   - Persistence, side effects, or external boundaries
   - Error handling, retries, edge cases, or tests that lock in key invariants
3. Check the Rex environment before splitting:
   - Confirm `$REX_BLOCK` (or `rex whoami --json`).
   - Check `<rex-client .../>` in context: if the user is on `ios` (small screen), ask before opening a split pane.

### 2. Launch Neovim Beside the Chat Pane & Load Native Quickfix

Use `<skill-dir>/scripts/tour` (resolve `<skill-dir>` to the directory containing this `SKILL.md`). `tour open` splits a right-hand Neovim pane anchored to `$REX_BLOCK` with `--focus=false`, waits until RPC responds to `ping`, and persists `socket` and `block_id` for the current chat pane so subsequent commands don't need them repeated:

```sh
TOUR="<skill-dir>/scripts/tour"
"$TOUR" open "<first-file>"
```

Immediately populate Neovim's native quickfix list with every planned stop:

```sh
"$TOUR" qflist - <<'JSON'
{
  "title": "Code Tour: <Topic>",
  "items": [
    { "file": "path/to/entry.rb", "line": 12, "text": "1. Entry point: routes request into pipeline" },
    { "file": "path/to/core.rb",  "line": 42, "text": "2. Core orchestration: locks row before I/O" }
  ]
}
JSON
```

(Pass `--sock PATH` or `--block ID` to override the saved state, e.g. for remote-forwarded sockets, or run `"$TOUR" info` anytime to inspect the active `socket` and `block_id`.)

### 3. Present the Route & Walk One Stop at a Time

On the first message:
1. Share a concise numbered tour map (stop titles + 1-line purpose each) and mention the native Vim navigation keys once (`]q`/`[q` between stops, `]l`/`[l` between `①`/`②`/`③` points inside a stop, `:copen` for the stop list).
2. Immediately position and mark **Stop 1** in Neovim before explaining it.

For every stop:
1. **Update Neovim first** with `"$TOUR" stop - <<'JSON' ... JSON`:
   - Pass `"qf_index": k` so native quickfix (`]q`/`[q`) stays synced with the current stop.
   - Pass `"title"` (`[k/N] Symbol`) and a crisp 1-line `"summary"` — `tour-nvim.lua` pins them in the native `winbar` at the top of the window (`  [k/N] Symbol — 1-line summary  %=  relative/path  `) so the takeaway stays sticky while scrolling.
   - Frame the focal block quietly with `"range": { "start": ..., "end": ... }` (single-column gutter rail `┃`, **no** background wash).
   - Underline 1–3 key expressions with `"spans"` (prefer `"match": "exact_substring"`). All marks use one unified theme accent color.
   - Place 2–4 numbered gutter signs (`"badges"` with `"sign": "①"`, `"②"`, `"③"`). Give each badge a concise `"summary"` (and optional Markdown `"detail"` string or line array) — `tour-nvim.lua` populates the location list and shows it in a native preview popover on `]l`/`[l` selection and `CursorHold`. Keep `"text"` (EOL hint) optional and ultra-short (2–4 words on short lines only). **Never repeat `①` in both `sign` and `text`.**
   - **Omit `"banner"` by default** — the sticky `winbar` already anchors the summary without splitting the code buffer.
2. **Verify visibility** from the JSON returned by `stop`:
   - Confirm the focal `range` lies inside `topline`..`botline` and check `skipped_eol_badges` if any line was too wide for an EOL hint.
   - Adjust `line` / `scroll` (`center` vs `top`) if the block is clipped.
3. **Explain the stop in chat**:
   - Tie prose directly to the gutter numbers (`①`, `②`, `③`) and underlined expressions visible in Neovim.
   - Cover: what this piece owns, how data enters/exits, key invariants, and gotchas.
4. **Ask 1–2 validation questions and stop.** Wait for the user to respond before moving to Stop `k+1`.

### 4. Visual Restraint (Single Color, Native to Vim)

- **One guide color, zero rainbow noise.** All tour signs and underlines share a single calm theme accent (`TourSign` / `TourSpan`); rails and optional EOL hints stay neutral `NonText`/`Comment`.
- **Sticky summary in `winbar`, prose in chat, ephemeral popovers on `]l`/`CursorHold`.** Never shade big ranges with `line_hl_group`, never insert solid-fill banners into code, and never open persistent/unsolicited popups over code.
- **Never hijack `vim.diagnostic`.** Keeping stops in Quickfix (`]q`/`[q`) and points in the Location list (`]l`/`[l`) gives native bracket navigation without colliding with real LSP errors on `]d`/`[d`.
- **Never use `overlay`, `right_align`, or `conceal`.** `scripts/tour-nvim.lua` uses `hl_mode = "combine"`, defaults EOL badges to `"eol"` with an automatic width guard, and deduplicates `┃` against numbered signs so the gutter stays 1 column wide.
- **Use `compare` only on wide panes** (`columns >= 120`) for caller ↔ callee side-by-side views; call `unsplit` when done. Use `diagram` sparingly for a brief ASCII flow map in a bottom scratch split (`q` closes).
- **Check pane liveness if RPC fails:** Run `"$TOUR" info` to inspect the saved `block_id` and `rex block call -b "$NVIM_BLOCK" process` — if the user closed Neovim, offer to reopen the Tour split or continue in chat.

### 5. Respond, Clarify, and Adapt

When the user answers your validation question:
- **If they nailed it:** Acknowledge concisely, add any subtle nuance worth knowing, and advance to the next stop.
- **If something was partially off or fuzzy:** Clarify respectfully without being pedantic. Use `"$TOUR" annotate ...` (or hop briefly to the relevant file/line) to underline/mark the exact line that makes it click, then confirm before moving on.
- **If they ask a tangent question:** Follow their curiosity! Use `compare` or a quick `stop` to show the answer live in Neovim, then return cleanly to the planned stop.

### 6. Wrap Up & Clean Up

After the final stop:
1. Give a brief **mental-model recap** (3–5 bullets: entry point → flow → key invariants → where to make common changes).
2. Ask the user how they want to finish:
   - Keep Neovim open as-is (with `qflist` loaded so `]q`/`[q` keep working) to poke around
   - Clear tour decorations (`"$TOUR" clear`) and keep Neovim open
   - Close the Tour pane (`"$TOUR" close` — quits via RPC if no unsaved edits, closes the Rex pane if still open, and removes the socket/state; pass `--force` only if the user explicitly wants to discard modified buffers)
