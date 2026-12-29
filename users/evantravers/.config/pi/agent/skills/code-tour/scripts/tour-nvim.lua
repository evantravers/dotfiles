-- Neovim RPC controller for guided code tours.
-- Designed to stay minimal, monochrome-accented, and native to Vim/Neovim:
--   - Quickfix list (]q / [q) navigates between tour stops.
--   - Location list (]l / [l) navigates between marked points inside a stop.
--   - Native WinBar pins the stop title & 1-line summary at the top while scrolling.
--   - Native preview popovers (vim.lsp.util.open_floating_preview) show badge notes
--     on ]l/[l selection and CursorHold.
--
-- Usage:
--   nvim --clean -u NONE -l scripts/tour-nvim.lua <socket> <command> [json | -]
--
-- Commands:
--   ping                  Check RPC connectivity and return editor/viewport state.
--   state                 Return current file, cursor, viewport, mode, qf/loc, and windows.
--   stop <json|->         Navigate to a tour stop and apply single-color non-obscuring marks.
--   annotate <json|->     Add marks without clearing previous ones or navigating.
--   compare <json|->      Open a side-by-side vsplit for a second file with marks.
--   unsplit               Close extra tour splits, keeping the main code window.
--   diagram <json|->      Show an ASCII diagram in a bottom scratch split (q to close).
--   close-diagram         Close the diagram scratch split if open.
--   qflist <json|->       Populate the quickfix list with tour stops.
--   clear                 Remove all tour extmarks, loclist, and restore winbar.
--   quit                  Clear tour state and quit Neovim if no buffers are modified.

local sock = arg[1]
local cmd = arg[2]
local payload_arg = arg[3]

local function fail(msg)
  io.stderr:write(vim.json.encode({ ok = false, error = msg }) .. "\n")
  os.exit(1)
end

if not sock or sock == "" or not cmd or cmd == "" then
  fail("usage: nvim --clean -u NONE -l tour-nvim.lua <socket> <command> [json|-]")
end

local payload = {}
if payload_arg == "-" then
  local raw = io.read("*a") or ""
  if raw:match("%S") then
    local ok, decoded = pcall(vim.json.decode, raw)
    if not ok then fail("invalid JSON on stdin: " .. tostring(decoded)) end
    payload = decoded
  end
elseif payload_arg and payload_arg ~= "" then
  local ok, decoded = pcall(vim.json.decode, payload_arg)
  if not ok then fail("invalid JSON argument: " .. tostring(decoded)) end
  payload = decoded
end

local ok_conn, ch = pcall(vim.fn.sockconnect, "pipe", sock, { rpc = true })
if not ok_conn or not ch or ch == 0 then
  fail("failed to connect to Neovim socket: " .. sock .. " (" .. tostring(ch) .. ")")
end

local remote_lua = [[
local cmd, opts = ...
opts = opts or {}

local NS = vim.api.nvim_create_namespace("code_tour")
local AUGROUP_NAME = "code_tour"

local STATE = rawget(_G, "__code_tour_state")
if not STATE then
  STATE = {
    orig_winbar = {},
    diagram_win = nil,
    diagram_buf = nil,
    compare_win = nil,
    last_qf_idx = nil,
    last_loc_idx = nil,
    badge_notes = {},
    popover_win = nil,
  }
  _G.__code_tour_state = STATE
end
STATE.badge_notes = STATE.badge_notes or {}

local function get_hl(name)
  local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = name, link = false })
  return (ok and type(hl) == "table") and hl or {}
end

-- Single unified accent color derived from the active colorscheme.
-- Override anytime in Neovim with `vim.g.code_tour_accent_group = "Title"` (etc.).
local function setup_highlights()
  local comment = get_hl("Comment")
  local nontext = get_hl("NonText")
  local accent_group = vim.g.code_tour_accent_group or "DiagnosticInfo"
  local accent = get_hl(accent_group).fg or get_hl("Title").fg

  -- Opt-in subtle line tint: uses the theme's own CursorLine (no synthetic slabs)
  vim.api.nvim_set_hl(0, "TourBlockLine", { link = "CursorLine" })

  -- Quiet gutter rail & line numbers
  vim.api.nvim_set_hl(0, "TourRangeSign", { fg = nontext.fg or comment.fg })
  vim.api.nvim_set_hl(0, "TourLineNr", { link = "CursorLineNr" })

  -- Single guide accent for all signs & underlined spans
  vim.api.nvim_set_hl(0, "TourSign", { fg = accent, bold = true })
  vim.api.nvim_set_hl(0, "TourSpan", { underline = true, sp = accent })

  -- Muted italic for optional EOL hints & unfilled ghost-comment banners
  vim.api.nvim_set_hl(0, "TourBadge", { fg = comment.fg, italic = true })
  vim.api.nvim_set_hl(0, "TourBanner", { fg = comment.fg, italic = true })
end

setup_highlights()

local function clamp_line(buf, lnum)
  local count = vim.api.nvim_buf_line_count(buf)
  if count < 1 then return 0 end
  local l = (tonumber(lnum) or 1) - 1
  if l < 0 then l = 0 end
  if l >= count then l = count - 1 end
  return l
end

local function is_insert_mode()
  local m = vim.api.nvim_get_mode().mode
  return m:sub(1, 1) == "i" or m:sub(1, 1) == "R"
end

local function get_main_win()
  local cur = vim.api.nvim_get_current_win()
  if cur ~= STATE.diagram_win and vim.api.nvim_win_get_config(cur).relative == "" then
    return cur
  end
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    if w ~= STATE.diagram_win and vim.api.nvim_win_get_config(w).relative == "" then
      return w
    end
  end
  return cur
end

local function close_popover()
  if STATE.popover_win and vim.api.nvim_win_is_valid(STATE.popover_win) then
    pcall(vim.api.nvim_win_close, STATE.popover_win, true)
  end
  STATE.popover_win = nil
end

local function clear_buf_marks(buf)
  if buf and vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_is_loaded(buf) then
    vim.api.nvim_buf_clear_namespace(buf, NS, 0, -1)
  end
  STATE.badge_notes[buf] = nil
end

local function clear_all_marks()
  close_popover()
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) then
      vim.api.nvim_buf_clear_namespace(b, NS, 0, -1)
    end
  end
  STATE.badge_notes = {}
end

local function esc_stl(s)
  return tostring(s):gsub("%%", "%%%%")
end

-- Sticky full-width native WinBar:
--   Left:  stop title + sticky 1-line summary (truncates gracefully with %<)
--   Right: relative file path (via %=)
local function set_winbar(win, title, summary, buf)
  if not title and not summary then return end
  if STATE.orig_winbar[win] == nil then
    STATE.orig_winbar[win] = vim.wo[win].winbar
  end
  local short_file = ""
  if buf and vim.api.nvim_buf_is_valid(buf) then
    local name = vim.api.nvim_buf_get_name(buf)
    if name ~= "" then
      short_file = vim.fn.fnamemodify(name, ":.")
    end
  end

  local left
  if title and summary and summary ~= "" then
    left = esc_stl(title) .. " — %<" .. esc_stl(summary)
  elseif summary and summary ~= "" then
    left = "%<" .. esc_stl(summary)
  else
    left = "%<" .. esc_stl(title)
  end

  if short_file ~= "" then
    vim.wo[win].winbar = "  " .. left .. "  %=  " .. esc_stl(short_file) .. "  "
  else
    vim.wo[win].winbar = "  " .. left .. "  "
  end
end

local function restore_winbars()
  for w, orig in pairs(STATE.orig_winbar) do
    if vim.api.nvim_win_is_valid(w) then
      vim.wo[w].winbar = orig
    end
  end
  STATE.orig_winbar = {}
end

local function format_badge_lines(bg)
  local head = (bg.summary and bg.summary ~= "" and tostring(bg.summary))
    or (bg.text and bg.text ~= "" and tostring(bg.text))
    or nil
  if not head and not bg.detail then return nil end

  local lines = {}
  if head then
    local prefix = (bg.sign and bg.sign ~= "") and (tostring(bg.sign) .. " ") or ""
    table.insert(lines, "**" .. prefix .. head .. "**")
  end
  if type(bg.detail) == "table" and #bg.detail > 0 then
    if #lines > 0 then table.insert(lines, "") end
    for _, l in ipairs(bg.detail) do
      table.insert(lines, tostring(l))
    end
  elseif type(bg.detail) == "string" and bg.detail:match("%S") then
    if #lines > 0 then table.insert(lines, "") end
    for _, l in ipairs(vim.split(bg.detail, "\n", { plain = true })) do
      table.insert(lines, l)
    end
  end
  return #lines > 0 and lines or nil
end

local function show_badge_popover(win)
  win = win or vim.api.nvim_get_current_win()
  if not vim.api.nvim_win_is_valid(win) then return end
  if vim.api.nvim_get_mode().mode ~= "n" then return end
  if vim.api.nvim_win_get_config(win).relative ~= "" then return end

  local buf = vim.api.nvim_win_get_buf(win)
  local notes = STATE.badge_notes[buf]
  if not notes then return end

  local row = vim.api.nvim_win_get_cursor(win)[1] - 1
  local lines = notes[row]
  if not lines then return end

  local border = (vim.fn.exists("+winborder") == 1 and vim.o.winborder ~= "") and vim.o.winborder or "rounded"
  local _, fwin = vim.lsp.util.open_floating_preview(lines, "markdown", {
    border = border,
    focus_id = "code_tour",
    focus = false,
    max_width = math.min(72, math.max(30, vim.api.nvim_win_get_width(win) - 6)),
    wrap = true,
  })
  if fwin and vim.api.nvim_win_is_valid(fwin) then
    STATE.popover_win = fwin
  end
end

local function ensure_autocmds()
  local group = vim.api.nvim_create_augroup(AUGROUP_NAME, { clear = true })
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = setup_highlights,
  })
  -- Sync sticky WinBar on ]q / [q and open badge popover on ]l / [l
  vim.api.nvim_create_autocmd({ "BufEnter", "CursorMoved" }, {
    group = group,
    callback = function()
      local qf = vim.fn.getqflist({ idx = 0, size = 0, title = 0 })
      if qf and qf.size > 0 and tostring(qf.title or ""):match("^Code Tour") and qf.idx ~= STATE.last_qf_idx then
        local items = vim.fn.getqflist()
        local item = items and items[qf.idx]
        if item then
          STATE.last_qf_idx = qf.idx
          local win = get_main_win()
          local buf = vim.api.nvim_win_get_buf(win)
          set_winbar(win, string.format("[%d/%d]", qf.idx, qf.size), item.text, buf)
        end
      end

      local win = vim.api.nvim_get_current_win()
      local loc = vim.fn.getloclist(win, { idx = 0, size = 0, title = 0 })
      if loc and loc.size > 0 and tostring(loc.title or "") == "Tour Points" then
        if STATE.last_loc_idx ~= nil and loc.idx ~= STATE.last_loc_idx then
          local items = vim.fn.getloclist(win)
          local item = items and items[loc.idx]
          local cur_buf = vim.api.nvim_win_get_buf(win)
          local cur_line = vim.api.nvim_win_get_cursor(win)[1]
          if item and item.bufnr == cur_buf and item.lnum == cur_line then
            vim.schedule(function() show_badge_popover(win) end)
          end
        end
        STATE.last_loc_idx = loc.idx
      end
    end,
  })
  vim.api.nvim_create_autocmd("CursorHold", {
    group = group,
    callback = function()
      show_badge_popover(vim.api.nvim_get_current_win())
    end,
  })
end

local function clear_autocmds()
  pcall(vim.api.nvim_del_augroup_by_name, AUGROUP_NAME)
end

local function open_file_in_win(win, file)
  if not file or file == "" then
    return vim.api.nvim_win_get_buf(win)
  end
  local abs = vim.fn.fnamemodify(file, ":p")
  local cur_buf = vim.api.nvim_win_get_buf(win)
  local cur_name = vim.api.nvim_buf_get_name(cur_buf)
  if cur_name ~= abs then
    vim.api.nvim_win_call(win, function()
      vim.cmd("silent keepalt hide edit " .. vim.fn.fnameescape(abs))
    end)
  end
  return vim.api.nvim_win_get_buf(win)
end

local function get_text_width(win)
  local info = vim.fn.getwininfo(win)[1]
  if info then
    return math.max(20, (info.width or 80) - (info.textoff or 0))
  end
  return math.max(20, vim.api.nvim_win_get_width(win) - 6)
end

local function populate_loclist(win, buf, badges)
  if type(badges) ~= "table" or #badges == 0 then
    STATE.last_loc_idx = nil
    pcall(vim.fn.setloclist, win, {}, "r", { title = "Tour Points", items = {} })
    return 0
  end
  local items = {}
  for _, bg in ipairs(badges) do
    local lnum = clamp_line(buf, bg.line or 1) + 1
    local label = ""
    if bg.sign and bg.sign ~= "" then
      label = tostring(bg.sign) .. " "
    end
    if bg.summary and bg.summary ~= "" then
      label = label .. tostring(bg.summary)
    elseif bg.text and bg.text ~= "" then
      label = label .. tostring(bg.text)
    else
      label = label .. "Tour point"
    end
    table.insert(items, {
      bufnr = buf,
      lnum = lnum,
      col = 1,
      text = label,
    })
  end
  table.sort(items, function(a, b) return a.lnum < b.lnum end)
  pcall(vim.fn.setloclist, win, {}, " ", { title = "Tour Points", items = items })
  STATE.last_loc_idx = vim.fn.getloclist(win, { idx = 0 }).idx
  return #items
end

local function apply_decorations(win, buf, spec)
  local count = 0
  local skipped_badges = {}
  local text_width = get_text_width(win)

  -- Pre-scan rows that have an explicit badge sign so range rail never doubles up (e.g. "②┃")
  local signed_rows = {}
  if type(spec.badges) == "table" then
    for _, bg in ipairs(spec.badges) do
      if bg.sign and bg.sign ~= "" then
        signed_rows[clamp_line(buf, bg.line or spec.line or 1)] = true
      end
    end
  end

  -- 1. Focal range: quiet single-column gutter rail by default; NO background slab
  if type(spec.range) == "table" then
    local s = clamp_line(buf, spec.range.start or spec.range[1])
    local e = clamp_line(buf, spec.range["end"] or spec.range[2] or (s + 1))
    if e < s then s, e = e, s end
    local range_sign = spec.range.sign
    local use_shade = (spec.range.shade == true)
    for row = s, e do
      local em = {
        number_hl_group = "TourLineNr",
        priority = 110,
      }
      if use_shade then
        em.line_hl_group = "TourBlockLine"
      end
      if range_sign ~= false and not signed_rows[row] then
        em.sign_text = type(range_sign) == "string" and range_sign or "┃"
        em.sign_hl_group = "TourRangeSign"
      end
      vim.api.nvim_buf_set_extmark(buf, NS, row, 0, em)
      count = count + 1
    end
  end

  -- 2. Optional unfilled ghost-comment banner (indented to match target line; no solid bar)
  if type(spec.banner) == "table" and type(spec.banner.lines) == "table" and #spec.banner.lines > 0 then
    local row = clamp_line(buf, spec.banner.line or spec.line or 1)
    local target_str = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
    local indent = target_str:match("^(%s*)") or ""
    local vlines = {}
    for _, line_text in ipairs(spec.banner.lines) do
      table.insert(vlines, { { indent .. tostring(line_text), "TourBanner" } })
    end
    vim.api.nvim_buf_set_extmark(buf, NS, row, 0, {
      virt_lines = vlines,
      virt_lines_above = (spec.banner.below ~= true),
      virt_lines_overflow = "wrap",
      priority = 220,
    })
    count = count + 1
  end

  -- 3. Exact expression/span underlines (single accent color; preserves syntax colors)
  if type(spec.spans) == "table" then
    for _, sp in ipairs(spec.spans) do
      local row = clamp_line(buf, sp.line or spec.line or 1)
      local line_str = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
      local col = sp.col
      local end_col = sp.end_col
      if sp.match and sp.match ~= "" then
        local ms, me = line_str:find(sp.match, 1, true)
        if ms then
          col = ms - 1
          end_col = me
        end
      end
      if col ~= nil then
        col = math.max(0, math.min(col, #line_str))
        end_col = math.max(col, math.min(end_col or #line_str, #line_str))
        if end_col > col then
          vim.api.nvim_buf_set_extmark(buf, NS, row, col, {
            end_row = row,
            end_col = end_col,
            hl_group = "TourSpan",
            priority = 210,
            strict = false,
          })
          count = count + 1
        end
      end
    end
  end

  -- 4. Single-color gutter signs & quiet EOL badges (hl_mode="combine", width-guarded)
  if type(spec.badges) == "table" then
    for _, bg in ipairs(spec.badges) do
      local row = clamp_line(buf, bg.line or spec.line or 1)
      local pos = (bg.pos == "eol_right_align") and "eol_right_align" or "eol"
      local em = { priority = 200, strict = false }

      if bg.sign and bg.sign ~= "" then
        em.sign_text = tostring(bg.sign)
        em.sign_hl_group = "TourSign"
      end

      if bg.text and bg.text ~= "" then
        local line_str = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
        local line_w = vim.fn.strdisplaywidth(line_str)
        local raw_text = tostring(bg.text)
        local formatted = raw_text:match("^%s") and raw_text or ("  · " .. raw_text)
        local avail = text_width - line_w
        if avail >= 12 or bg.force_eol == true then
          em.virt_text = { { formatted, "TourBadge" } }
          em.virt_text_pos = pos
          em.hl_mode = "combine"
        else
          table.insert(skipped_badges, { line = row + 1, text = raw_text, avail_cols = avail })
        end
      end

      if em.sign_text or em.virt_text then
        vim.api.nvim_buf_set_extmark(buf, NS, row, 0, em)
        count = count + 1
      end

      local note = format_badge_lines(bg)
      if note then
        STATE.badge_notes[buf] = STATE.badge_notes[buf] or {}
        STATE.badge_notes[buf][row] = note
      end
    end
  end

  -- 5. Inline virtual text (sparingly; shifts text right, never overwrites characters)
  if type(spec.inlines) == "table" then
    for _, inl in ipairs(spec.inlines) do
      local row = clamp_line(buf, inl.line or spec.line or 1)
      local line_str = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
      local col = inl.col
      if inl.before and inl.before ~= "" then
        local ms = line_str:find(inl.before, 1, true)
        if ms then col = ms - 1 end
      elseif inl.after and inl.after ~= "" then
        local _, me = line_str:find(inl.after, 1, true)
        if me then col = me end
      end
      col = math.max(0, math.min(col or 0, #line_str))
      if inl.text and inl.text ~= "" then
        vim.api.nvim_buf_set_extmark(buf, NS, row, col, {
          virt_text = { { tostring(inl.text), "TourBadge" } },
          virt_text_pos = "inline",
          hl_mode = "combine",
          priority = 205,
          strict = false,
        })
        count = count + 1
      end
    end
  end

  return count, skipped_badges
end

local function position_viewport(win, line, scroll_mode)
  if is_insert_mode() then
    return false
  end
  close_popover()
  local buf = vim.api.nvim_win_get_buf(win)
  local target = clamp_line(buf, line) + 1
  vim.api.nvim_win_set_cursor(win, { target, 0 })
  vim.api.nvim_win_call(win, function()
    pcall(vim.cmd, "normal! zv")
    if scroll_mode == "top" then
      pcall(vim.cmd, "normal! zt")
    elseif scroll_mode == "bottom" then
      pcall(vim.cmd, "normal! zb")
    else
      pcall(vim.cmd, "normal! zz")
    end
  end)
  return true
end

local function sync_qflist(qf_index)
  if not qf_index then return end
  STATE.last_qf_idx = tonumber(qf_index)
  pcall(vim.fn.setqflist, {}, "a", { idx = STATE.last_qf_idx })
end

local function collect_state(win)
  win = win or get_main_win()
  local buf = vim.api.nvim_win_get_buf(win)
  local cur = vim.api.nvim_win_get_cursor(win)
  local top, bot = 1, 1
  vim.api.nvim_win_call(win, function()
    top = vim.fn.line("w0")
    bot = vim.fn.line("w$")
  end)
  local qf = vim.fn.getqflist({ idx = 0, size = 0, title = 0 })
  local loc = vim.fn.getloclist(win, { idx = 0, size = 0, title = 0 })
  local wins = {}
  for _, w in ipairs(vim.api.nvim_list_wins()) do
    local wb = vim.api.nvim_win_get_buf(w)
    table.insert(wins, {
      win = w,
      file = vim.api.nvim_buf_get_name(wb),
      width = vim.api.nvim_win_get_width(w),
      height = vim.api.nvim_win_get_height(w),
    })
  end
  return {
    ok = true,
    version = string.format("%d.%d.%d", vim.version().major, vim.version().minor, vim.version().patch),
    mode = vim.api.nvim_get_mode().mode,
    columns = vim.o.columns,
    lines = vim.o.lines,
    win = win,
    win_width = vim.api.nvim_win_get_width(win),
    win_height = vim.api.nvim_win_get_height(win),
    buf = buf,
    file = vim.api.nvim_buf_get_name(buf),
    cursor = { line = cur[1], col = cur[2] },
    topline = top,
    botline = bot,
    qflist = { idx = qf.idx, size = qf.size, title = qf.title },
    loclist = { idx = loc.idx, size = loc.size, title = loc.title },
    windows = wins,
  }
end

if cmd == "ping" or cmd == "state" then
  return vim.json.encode(collect_state())

elseif cmd == "stop" then
  ensure_autocmds()
  local win = get_main_win()
  if opts.clear_all ~= false then
    clear_all_marks()
  end

  local file = opts.file
  local line = opts.line
  local qf_text = nil
  if opts.qf_index then
    sync_qflist(opts.qf_index)
    local qf_items = vim.fn.getqflist()
    local item = qf_items[tonumber(opts.qf_index)]
    if item then
      qf_text = item.text
      if not file then
        file = item.bufnr > 0 and vim.api.nvim_buf_get_name(item.bufnr) or item.filename
        line = line or item.lnum
      end
    end
  end

  local buf = open_file_in_win(win, file)
  if opts.clear_all == false then
    clear_buf_marks(buf)
  end
  local marks, skipped = apply_decorations(win, buf, opts)
  local loc_count = populate_loclist(win, buf, opts.badges)

  local title = opts.title
  local summary = opts.summary
  if not title and opts.qf_index then
    local qf = vim.fn.getqflist({ size = 0 })
    title = string.format("[%d/%d]", tonumber(opts.qf_index), qf.size or 0)
  end
  if not summary and qf_text and not opts.title then
    summary = qf_text
  end
  set_winbar(win, title, summary, buf)

  local scrolled = true
  if line then
    scrolled = position_viewport(win, line, opts.scroll or "center")
  end
  vim.cmd("redraw")
  local st = collect_state(win)
  st.marks_placed = marks
  st.loc_points = loc_count
  st.scrolled = scrolled
  if #skipped > 0 then st.skipped_eol_badges = skipped end
  return vim.json.encode(st)

elseif cmd == "annotate" then
  ensure_autocmds()
  local win = get_main_win()
  local buf = opts.file and open_file_in_win(win, opts.file) or vim.api.nvim_win_get_buf(win)
  local marks, skipped = apply_decorations(win, buf, opts)
  if opts.title or opts.summary then
    set_winbar(win, opts.title, opts.summary, buf)
  end
  if opts.line then
    position_viewport(win, opts.line, opts.scroll or "center")
  end
  vim.cmd("redraw")
  local st = collect_state(win)
  st.marks_placed = marks
  if #skipped > 0 then st.skipped_eol_badges = skipped end
  return vim.json.encode(st)

elseif cmd == "compare" then
  ensure_autocmds()
  local main_win = get_main_win()
  local cmp_win = STATE.compare_win
  if not (cmp_win and vim.api.nvim_win_is_valid(cmp_win)) then
    vim.api.nvim_win_call(main_win, function()
      vim.cmd("rightbelow vsplit")
      cmp_win = vim.api.nvim_get_current_win()
    end)
    STATE.compare_win = cmp_win
  end
  local buf = open_file_in_win(cmp_win, opts.file)
  clear_buf_marks(buf)
  local marks, skipped = apply_decorations(cmp_win, buf, opts)
  set_winbar(cmp_win, opts.title, opts.summary, buf)
  if opts.line then
    position_viewport(cmp_win, opts.line, opts.scroll or "center")
  end
  vim.api.nvim_set_current_win(main_win)
  vim.cmd("redraw")
  local st = collect_state(cmp_win)
  st.marks_placed = marks
  if #skipped > 0 then st.skipped_eol_badges = skipped end
  return vim.json.encode(st)

elseif cmd == "unsplit" then
  if STATE.compare_win and vim.api.nvim_win_is_valid(STATE.compare_win) then
    pcall(vim.api.nvim_win_close, STATE.compare_win, false)
  end
  STATE.compare_win = nil
  vim.cmd("redraw")
  return vim.json.encode(collect_state())

elseif cmd == "diagram" then
  local lines = opts.lines or {}
  local title = opts.title or "Tour Diagram (press q to close)"
  local height = math.max(5, math.min(opts.height or (#lines + 2), math.floor(vim.o.lines * 0.4)))
  local main_win = get_main_win()

  if not (STATE.diagram_buf and vim.api.nvim_buf_is_valid(STATE.diagram_buf)) then
    STATE.diagram_buf = vim.api.nvim_create_buf(false, true)
    vim.bo[STATE.diagram_buf].buftype = "nofile"
    vim.bo[STATE.diagram_buf].bufhidden = "wipe"
    vim.bo[STATE.diagram_buf].swapfile = false
    vim.bo[STATE.diagram_buf].filetype = "markdown"
    vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = STATE.diagram_buf, silent = true })
  end

  vim.bo[STATE.diagram_buf].modifiable = true
  vim.api.nvim_buf_set_lines(STATE.diagram_buf, 0, -1, false, lines)
  vim.bo[STATE.diagram_buf].modifiable = false

  if not (STATE.diagram_win and vim.api.nvim_win_is_valid(STATE.diagram_win)) then
    vim.cmd("botright " .. height .. "split")
    STATE.diagram_win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(STATE.diagram_win, STATE.diagram_buf)
    vim.wo[STATE.diagram_win].number = false
    vim.wo[STATE.diagram_win].relativenumber = false
    vim.wo[STATE.diagram_win].signcolumn = "no"
    vim.wo[STATE.diagram_win].wrap = false
  else
    vim.api.nvim_win_set_height(STATE.diagram_win, height)
  end

  set_winbar(STATE.diagram_win, title, nil, nil)
  if vim.api.nvim_win_is_valid(main_win) then
    vim.api.nvim_set_current_win(main_win)
  end
  vim.cmd("redraw")
  return vim.json.encode({ ok = true, diagram_win = STATE.diagram_win, height = height })

elseif cmd == "close-diagram" then
  if STATE.diagram_win and vim.api.nvim_win_is_valid(STATE.diagram_win) then
    pcall(vim.api.nvim_win_close, STATE.diagram_win, true)
  end
  STATE.diagram_win = nil
  vim.cmd("redraw")
  return vim.json.encode({ ok = true })

elseif cmd == "qflist" then
  ensure_autocmds()
  local items = {}
  for _, item in ipairs(opts.items or opts) do
    table.insert(items, {
      filename = vim.fn.fnamemodify(item.file, ":p"),
      lnum = tonumber(item.line) or 1,
      col = tonumber(item.col) or 1,
      text = tostring(item.text or ""),
    })
  end
  local title = opts.title or "Code Tour"
  if not tostring(title):match("^Code Tour") then
    title = "Code Tour: " .. tostring(title)
  end
  vim.fn.setqflist({}, " ", { title = title, items = items })
  return vim.json.encode({ ok = true, count = #items })

elseif cmd == "clear" then
  clear_all_marks()
  restore_winbars()
  clear_autocmds()
  STATE.last_qf_idx = nil
  STATE.last_loc_idx = nil
  local win = get_main_win()
  pcall(vim.fn.setloclist, win, {}, "r", { title = "", items = {} })
  if STATE.diagram_win and vim.api.nvim_win_is_valid(STATE.diagram_win) then
    pcall(vim.api.nvim_win_close, STATE.diagram_win, true)
  end
  STATE.diagram_win = nil
  vim.cmd("redraw")
  return vim.json.encode({ ok = true })

elseif cmd == "quit" then
  clear_all_marks()
  restore_winbars()
  clear_autocmds()
  STATE.last_qf_idx = nil
  STATE.last_loc_idx = nil
  local modified = {}
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and vim.bo[b].modified then
      table.insert(modified, vim.api.nvim_buf_get_name(b))
    end
  end
  if #modified > 0 then
    return vim.json.encode({ ok = false, reason = "modified_buffers", buffers = modified })
  end
  vim.schedule(function() vim.cmd("silent! qa") end)
  return vim.json.encode({ ok = true, quitting = true })

else
  error("unknown command: " .. tostring(cmd))
end
]]

local ok_rpc, res = pcall(vim.rpcrequest, ch, "nvim_exec_lua", remote_lua, { cmd, payload })
vim.fn.chanclose(ch)

if not ok_rpc then
  fail("RPC error: " .. tostring(res))
end

io.stdout:write(tostring(res) .. "\n")
