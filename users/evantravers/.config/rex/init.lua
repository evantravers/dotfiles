local terminal = "com.superlogical.terminal"

-- The rex server's PATH is only /usr/bin:/bin, so use full paths.
local home = os.getenv("HOME")
local bin = "/etc/profiles/per-user/" .. os.getenv("USER") .. "/bin/"

-- The focused pane's working directory, if rex can read it
local function cwd_of(block_id)
  local info = block_id and rex.block.call(terminal, "process", { block_id = block_id })
  return info and ((info.foreground and info.foreground.cwd) or (info.child and info.child.cwd))
end

local function notify(msg)
  rex.exec.start({
    "/usr/bin/osascript",
    "-e", "on run argv",
    "-e", 'display notification (item 1 of argv) with title "workmux"',
    "-e", "end run",
    msg,
  }, { detach = true, stdout = false, stderr = false })
end

-- answer passes a rex.ui result through. A prompt that ended without an
-- answer gives nil; anything but the person cancelling is reported.
local function answer(value, why)
  if value == nil and why ~= "cancelled" then
    notify("no answer from the prompt (" .. tostring(why) .. ")")
  end
  return value
end

-- ------------------------------------------------------------- workmux ---
-- workmux does the repo and session work; these actions ask the
-- questions in the command palette with rex.ui.
--
-- workmux runs in a fish login shell: rex runs commands with its own
-- bare environment, which misses home.sessionVariables and the PATH that
-- finds rex, jj, devenv and the agent. The server's environment already
-- has REX_SERVER; REX_BLOCK tells workmux which session it was called
-- from, and picks its rex backend.
local function wm_env(ctx)
  return {
    REX_BLOCK = ctx.block_id,
    REX_SESSION = ctx.session_id,
    WORKMUX_BACKEND = "rex",
  }
end

-- Runs workmux in dir and decodes the JSON it prints, or returns nil and
-- why not
local function wm_json(ctx, dir, args)
  local argv = { bin .. "fish", "-l", "-c", "exec $argv", "workmux" }
  for _, a in ipairs(args) do argv[#argv + 1] = a end
  local r, err = rex.exec(argv, { cwd = dir, env = wm_env(ctx), timeout = 10 })
  if not r then return nil, err end
  if not r.ok then return nil, (r.stderr:gsub("%s+$", "")) end
  return rex.json.decode(r.stdout)
end

-- Starts workmux detached: it outlives the action, past the action's 30
-- second limit (agent branch naming and hooks take a while). Shows `ok`
-- as a notification when it succeeds (nothing when `ok` is ""), and
-- workmux's error when not. The full output of the last run is in
-- ~/.local/state/rex-workmux.log.
local wm_background = [[
set -l ok $argv[1]
set -e argv[1]
set -l out (workmux $argv 2>&1)
set -l code $status
set -l msg $ok
printf '%s\n' "workmux $argv" $out > ~/.local/state/rex-workmux.log
if test $code -ne 0
    set msg (string match -r '(?i)^error: .*' -- $out)[1]
    test -n "$msg"; or set msg "workmux $argv[1] failed"
end
test -n "$msg"; or exit 0
/usr/bin/osascript -e 'on run argv' -e 'display notification (item 1 of argv) with title "workmux"' -e 'end run' "$msg"
]]

local function wm_start(ctx, dir, ok, args)
  local argv = { bin .. "fish", "-l", "-c", wm_background, ok }
  for _, a in ipairs(args) do argv[#argv + 1] = a end
  local h, err = rex.exec.start(argv, {
    cwd = dir, env = wm_env(ctx), detach = true, stdout = false, stderr = false,
  })
  if not h then error("workmux: " .. err, 0) end
end

-- Runs `workmux add -e` in a floating pane over the current window, so
-- the prompt is written in $EDITOR. workmux names the branch from the
-- prompt and starts the agent in a new session once the editor closes.
-- The pane closes when workmux succeeds, and waits for Enter if it fails,
-- so the error stays readable.
--
-- The pane focuses itself first: new_layer's focus loses to the client,
-- which puts focus back on the old pane when the palette closes. The
-- short wait lets the palette close before this runs.
local wm_editor_script = [[
sleep 0.2
rex focus $REX_BLOCK >/dev/null 2>&1
workmux add --session -b -A -e
or read -P "workmux failed. Press Enter to close. "
]]

local function wm_editor(ctx, dir)
  local _, err = rex.session.new_layer{
    bounds = { 0.1, 0.1, 0.8, 0.8 },
    focus  = true,
    layout = rex.layout.block{
      flavor  = terminal .. ".shell",
      options = {
        cwd     = dir,
        -- Rex sets this pane's own REX_BLOCK and REX_SESSION
        env     = { WORKMUX_BACKEND = "rex" },
        shell   = "none",
        command = { bin .. "fish", "-l", "-c", wm_editor_script },
      },
    },
  }
  if err ~= nil then error(err, 0) end
end

-- The checkouts under ~/src/<forge>/<user>/<repo>, named user/repo
local function projects()
  local r = rex.exec({
    "/usr/bin/find", home .. "/src", "-mindepth", "4", "-maxdepth", "4",
    "(", "-name", ".git", "-o", "-name", ".jj", ")",
  }, { timeout = 10 })
  if not r then return {} end
  local list, seen = {}, {}
  for line in r.stdout:gmatch("[^\n]+") do
    local path = line:match("^(.*)/%.[gj][ij]t?$")
    if path and not seen[path] then
      seen[path] = true
      local user, repo = path:match("([^/]+)/([^/]+)$")
      list[#list + 1] = { path = path, name = user .. "/" .. repo }
    end
  end
  table.sort(list, function(a, b) return a.name < b.name end)
  return list
end

-- The project dir is in, from `workmux list`: its main checkout, a
-- user/repo name, its other worktrees, and the one dir is in, if any
local function project_of(ctx, dir)
  local entries, err = wm_json(ctx, dir, { "list", "--json" })
  if not entries then return nil, err end
  local here = { worktrees = {} }
  for _, e in ipairs(entries) do
    if e.is_main then
      here.root = e.path
    else
      here.worktrees[#here.worktrees + 1] = e
      if dir == e.path or dir:sub(1, #e.path + 1) == e.path .. "/" then
        here.current = e.handle
      end
    end
  end
  if not here.root then return nil, dir .. " has no main checkout" end
  local user, repo = here.root:match("([^/]+)/([^/]+)$")
  here.name = user .. "/" .. repo
  return here
end

local function slugify(s)
  return (s:lower():gsub("[^a-z0-9]+", "-"):gsub("^-+", ""):gsub("-+$", ""):sub(1, 50):gsub("-+$", ""))
end

-- New Agent: pick a project (the focused pane's first), describe a task,
-- and workmux adds a worktree with an agent working on it in a new
-- session, named from the task. With no task, asks for a worktree title
-- instead.
rex.action{
  name     = "agent",
  title    = "New Agent…",
  keywords = "workmux worktree workspace agent task",
  run      = function(ctx)
    local cwd = cwd_of(ctx.block_id)
    local here = cwd and project_of(ctx, cwd)

    local items = {}
    if here then
      items[1] = { id = here.root, title = "Current project: " .. here.name,
                   subtitle = here.root, icon = "star" }
    end
    for _, p in ipairs(projects()) do
      if #items >= 2000 then break end
      if not (here and p.path == here.root) then
        items[#items + 1] = { id = p.path, title = p.name, subtitle = p.path, icon = "folder" }
      end
    end
    if #items == 0 then
      notify("no projects under ~/src")
      return
    end

    local dir = answer(rex.ui.pick{
      title       = "Where should the agent work?",
      placeholder = "Filter projects",
      confirm     = "Choose project",
      items       = items,
    })
    if dir == nil then return end

    -- Type a task and press Enter to pass it straight through, or choose
    -- a row: the first opens $EDITOR for a longer prompt.
    local choice = answer(rex.ui.pick{
      title       = "Task for the agent",
      placeholder = "Describe the task, or choose an option",
      confirm     = "Start agent",
      allow_other = true,
      items       = {
        { id = "editor", title = "Write the task in $EDITOR", icon = "code" },
        { id = "plain",  title = "Plain worktree, no agent",  icon = "branch" },
      },
    })
    if choice == nil then return end

    if choice == "editor" then
      wm_editor(ctx, dir)
      return
    end

    local prompt = type(choice) == "table" and choice.text or ""
    if prompt:match("%S") then
      wm_start(ctx, dir, "agent started", { "add", "--session", "-b", "-A", "-p", prompt })
      return
    end

    local title = answer(rex.ui.input{
      title       = "Worktree title",
      placeholder = "Fix login bug",
      confirm     = "Create worktree",
    })
    local name = title and slugify(title)
    if name == nil or name == "" then return end
    wm_start(ctx, dir, "created '" .. name .. "'", { "add", "--session", "-b", name })
  end,
}

-- Remove Worktree: pick one of the focused project's worktrees (the one
-- the pane is in, first), confirm, and workmux removes it and closes its
-- session. The branch (or jj bookmark) stays, and workmux refuses a
-- worktree with uncommitted changes.
rex.action{
  name     = "agent_remove",
  title    = "Remove Worktree…",
  keywords = "workmux rm worktree workspace agent remove delete",
  run      = function(ctx)
    local cwd = cwd_of(ctx.block_id)
    if not cwd then
      notify("rm: can't read the focused pane's directory")
      return
    end
    local here, err = project_of(ctx, cwd)
    if not here then
      notify("rm: " .. tostring(err))
      return
    end
    if #here.worktrees == 0 then
      notify("rm: " .. here.name .. " has no worktrees")
      return
    end

    local items = {}
    for _, w in ipairs(here.worktrees) do
      local item = { id = w.handle, title = w.handle, icon = "branch",
                     subtitle = w.branch ~= w.handle and w.branch or nil }
      local notes = {}
      if w.handle == here.current then notes[#notes + 1] = "this pane" end
      if w.has_uncommitted_changes then notes[#notes + 1] = "uncommitted changes" end
      if #notes > 0 then item.detail = table.concat(notes, ", ") end
      if w.handle == here.current then
        table.insert(items, 1, item)
      else
        items[#items + 1] = item
      end
    end
    local name = answer(rex.ui.pick{
      title       = "Remove which worktree of " .. here.name .. "?",
      placeholder = "Filter worktrees",
      confirm     = "Choose worktree",
      items       = items,
    })
    if name == nil then return end

    local sure = answer(rex.ui.pick{
      title = "Remove worktree '" .. name .. "' and close its session? Its branch stays.",
      items = {
        { id = "yes", title = "Remove " .. name },
        { id = "no",  title = "Keep it" },
      },
    })
    if sure ~= "yes" then return end

    wm_start(ctx, here.root, "removed '" .. name .. "'", { "remove", "-k", name })
  end,
}

-- Open Project: open rex sessions, then the projects under ~/src.
-- Picking a project with no session opens one (a fish shell in its
-- directory).
local function session_labeled(label)
  local list, err = rex.call("session.list")
  if err ~= nil then error(err, 0) end
  for _, session in ipairs(list.sessions) do
    if session.label == label then return session.session_id end
  end
end

local function open_session(label, dir)
  local id = session_labeled(label)
  if not id then
    local created, err = rex.call("session.create", {
      label = label,
      initial_windows = {{
        window_label = "Terminal",
        layout = rex.layout.block{
          flavor  = terminal .. ".shell",
          options = { cwd = dir, shell = bin .. "fish" },
        },
      }},
    })
    if err ~= nil then error(err, 0) end
    id = created.session_id
  end
  rex.client.queue("session.select", { session_id = id })
end

rex.action{
  name     = "sesh",
  title    = "Open Project",
  keywords = "workmux sesh session project switch",
  run      = function(ctx)
    local list, err = rex.call("session.list")
    if err ~= nil then error(err, 0) end
    local all = projects()

    -- A project whose session is open is listed once, as the session
    local items, open = {}, {}
    for _, s in ipairs(list.sessions) do
      open[s.label] = true
      items[#items + 1] = { id = "session:" .. s.session_id, title = s.label, icon = "terminal",
                            detail = s.session_id == ctx.session_id and "current" or nil }
    end
    for _, p in ipairs(all) do
      if #items >= 2000 then break end
      if not open[p.name] then
        items[#items + 1] = { id = "dir:" .. p.path, title = p.name, subtitle = p.path, icon = "folder" }
      end
    end

    local pick = answer(rex.ui.pick{
      title       = "Open Project",
      placeholder = "Filter sessions and projects",
      items       = items,
    })
    if pick == nil then return end

    local session = pick:match("^session:(.*)")
    if session then
      rex.client.queue("session.select", { session_id = session })
      return
    end
    local dir = pick:match("^dir:(.*)")
    for _, p in ipairs(all) do
      if p.path == dir then return open_session(p.name, dir) end
    end
  end,
}
rex.bind("cmd+alt+p", "sesh")

-- Dashboard: workmux's agent dashboard in a floating pane over the
-- current window, like the tmux popup. It closes when the dashboard
-- quits.
rex.action{
  name     = "agent_dashboard",
  title    = "Agent Dashboard",
  keywords = "workmux agent dashboard status",
  run      = function(ctx)
    local _, err = rex.session.new_layer{
      bounds = { 0.1, 0.1, 0.8, 0.8 },
      focus  = true,
      layout = rex.layout.block{
        flavor  = terminal .. ".shell",
        options = { command = { "workmux", "dashboard" }, shell = bin .. "fish" },
      },
    }
    if err ~= nil then error(err, 0) end
  end,
}

-- Quick workmux commands: no notification unless they fail
local function wm_quick(name, title, args)
  rex.action{
    name     = name,
    title    = title,
    keywords = "workmux agent sidebar",
    run      = function(ctx) wm_start(ctx, nil, "", args) end,
  }
end
wm_quick("agent_sidebar", "Toggle Agent Sidebar", { "sidebar" })
wm_quick("agent_next", "Next Agent", { "sidebar", "next" })
wm_quick("agent_prev", "Previous Agent", { "sidebar", "prev" })
wm_quick("agent_last_done", "Last Finished Agent", { "last-done" })

-- workmux mode: cmd+shift+a, then one key. The same keys as the tmux
-- workmux table (workmux.nix), plus x to remove a worktree. The mode
-- ends after one key; Escape leaves it without doing anything.
rex.mode("workmux", { exclusive = true })
rex.bind("cmd+shift+a", "client.mode.enter", { name = "workmux", once = true })
rex.bind("workmux/a", "agent")
rex.bind("workmux/s", "agent_sidebar")
rex.bind("workmux/d", "agent_dashboard")
rex.bind("workmux/n", "agent_next")
rex.bind("workmux/p", "agent_prev")
rex.bind("workmux/l", "agent_last_done")
rex.bind("workmux/x", "agent_remove")

-- Vim-style hjkl mirrors of the default arrow bindings: cmd+alt focuses,
-- cmd+shift splits, cmd+alt+shift moves. (Not ctrl: ctrl+h is backspace
-- and alt alone trips readline word-motion in terminals.)
local directions = { h = "left", j = "down", k = "up", l = "right" }
for key, direction in pairs(directions) do
  rex.bind("cmd+alt+" .. key, "pane.focus." .. direction)
  rex.bind("cmd+shift+" .. key, "pane.split." .. direction)
  rex.bind("cmd+alt+shift+" .. key, "pane.move." .. direction)
end
