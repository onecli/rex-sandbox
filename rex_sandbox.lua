-- rex-sandbox: each Rex session in its own cloud sandbox, with one OneCLI session and no keys inside.
--
--   require("rex_sandbox").setup()                                   -- defaults below
--   require("rex_sandbox").setup{ vault = "work", idle_minutes = 30 }
--   require("rex_sandbox").setup{ keys = { new = "cmd+shift+n", sessions = "cmd+shift+b" } }
--   require("rex_sandbox").setup{ keys = { paste = false } }         -- leave Cmd+V to Rex alone
--
-- Every action runs the rex-sandbox command on the machine that runs your Rex server (your Mac, or an
-- always-on machine). The plugin holds no token and makes no network calls of its own.

local M = {}

M.defaults = {
  cli = "rex-sandbox",   -- the command's name or full path
  category = "Sandbox",  -- the command palette group
  label = nil,           -- a name for this machine, shown in titles and used in action names. nil: none
  vault = nil,           -- the OneCLI vault a new session uses. nil: your default vault
  services = nil,        -- which of the vault's services a session may use. nil: all
  size = nil,            -- the sandbox size. nil: small
  idle_minutes = nil,    -- stop a sandbox after this long with no activity. nil: 15
  image = nil,           -- a saved image to start from. nil: a plain sandbox
  custom = nil,          -- your own setup script. nil: ~/.config/rex-sandbox/custom.sh when it exists
  keys = {               -- false leaves an action unbound
    new = false,
    sessions = false,
    away = false,        -- put the session in front away, into "Done"
    paste = "cmd+v",     -- on a Mac, and only when your config has not given the key to something else
  },
}

local HOME = os.getenv("HOME") or ""
-- The Rex server's PATH is short on macOS, so look where installers put the command.
local DIRS = { HOME .. "/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin" }

local function is_file(path)
  local f = io.open(path, "r")
  if f then f:close() return true end
  return false
end

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

local function slug(s) return (tostring(s):lower():gsub("[^%a%d]+", "_"):gsub("^_+", ""):gsub("_+$", "")) end

-- The helper prints its steps on standard error. Its last line says what went wrong.
local function last_line(s)
  local last = ""
  for line in tostring(s or ""):gmatch("[^\r\n]+") do
    if trim(line) ~= "" then last = trim(line) end
  end
  return (last:gsub("^rex%-sandbox:%s*", ""))
end

function M.setup(opts)
  opts = opts or {}
  local cfg = {}
  for k, v in pairs(M.defaults) do cfg[k] = v end
  for k, v in pairs(opts) do if k ~= "keys" then cfg[k] = v end end
  local keys = {}
  for name, key in pairs(M.defaults.keys) do
    keys[name] = key
    if opts.keys and opts.keys[name] ~= nil then keys[name] = opts.keys[name] end
  end
  local PREFIX = cfg.label and ("sandbox_" .. slug(cfg.label) .. "_") or "sandbox_"
  local TITLE = cfg.label and ("Sandbox (" .. cfg.label .. "): ") or "Sandbox: "

  local bin_cache
  local function bin()
    if bin_cache and is_file(bin_cache) then return bin_cache end
    local cli = cfg.cli
    if cli:find("/") then
      if is_file(cli) then bin_cache = cli return cli end
      error(("rex-sandbox: no command at %s. Fix setup{ cli = ... } in your Rex config."):format(cli), 0)
    end
    for _, dir in ipairs(DIRS) do
      if is_file(dir .. "/" .. cli) then bin_cache = dir .. "/" .. cli return bin_cache end
    end
    error(("rex-sandbox: can't find the %s command. Run the installer again, "
      .. "or set setup{ cli = \"/full/path/to/%s\" }."):format(cli, cli), 0)
  end

  -- Run the helper and return its JSON answer, or raise one clear sentence. Rex stops a command that runs
  -- past its time, and the helper then removes what it had made, so nothing half-made is left.
  local function run(args, timeout, when_slow)
    local argv = { bin() }
    for _, a in ipairs(args) do argv[#argv + 1] = a end
    local r, err = rex.exec(argv, { timeout = timeout or 28 })
    if not r then error("rex-sandbox: the command didn't start: " .. tostring(err), 0) end
    if r.timed_out then
      error("rex-sandbox: that took too long and was stopped. " .. (when_slow or "Try again in a moment."), 0)
    end
    if not r.ok then
      local why = last_line(r.stderr ~= "" and r.stderr or r.stdout)
      error("rex-sandbox: " .. (why ~= "" and why or "the command failed"), 0)
    end
    local out = trim(r.stdout)
    if out == "" then return {} end
    local j = rex.json.decode(out)
    return type(j) == "table" and j or {}
  end

  -- The flags a new session gets from setup{}.
  local function new_flags()
    local f = {}
    local function add(flag, value)
      if value ~= nil and value ~= "" then
        f[#f + 1] = flag
        f[#f + 1] = tostring(value)
      end
    end
    add("--vault", cfg.vault)
    add("--services", cfg.services)
    add("--size", cfg.size)
    add("--idle", cfg.idle_minutes)
    add("--image", cfg.image)
    add("--custom", cfg.custom)
    return f
  end

  local function connect(host)
    if host and host ~= "" then rex.client.queue("client.host.connect", { host = host }) end
  end

  local function disconnect(host)
    if host and host ~= "" then rex.client.queue("client.host.disconnect", { host = host }) end
  end

  -- Shows the session in the app. With Rex 1.1 and later the helper answers with the session of this server
  -- whose tab runs on the sandbox (session_id), and the app goes to it. With an older Rex there is none:
  -- the session is on the sandbox's own server, and the app is asked to connect to it as a host, which it
  -- does only for a host you added in the app (README, The Rex app).
  local function show(name, res)
    if res and res.session_id and res.session_id ~= "" then
      rex.client.queue("session.select", { session_id = res.session_id })
    else
      connect(name)
    end
  end

  local function new_session(name, project)
    -- --in-tab: with Rex 1.1 the helper makes the session at once, with a tab that shows the steps, and answers
    -- with it, so the app goes there while the sandbox is made. With an older Rex it is the same as without.
    local args = { "new" }
    if name and name ~= "" then args[#args + 1] = name end
    args[#args + 1] = "--json"
    args[#args + 1] = "--in-tab"
    for _, f in ipairs(new_flags()) do args[#args + 1] = f end
    for _, key in ipairs({ "repo", "agent", "task" }) do
      local value = project and project[key]
      if value and value ~= "" then
        args[#args + 1] = "--" .. key
        args[#args + 1] = value
      end
    end
    local res = run(args, 28, "Nothing was left behind. Try again.")
    show(res.name, res)
    return res
  end

  -- New Session's questions. With no repositories in the settings (REPOS) it is the name alone. Otherwise the
  -- project, the name, the agent and the task. Leaving any of them makes nothing.
  local AGENTS = {
    { id = "jcode", title = "jcode", icon = "sparkles" },
    { id = "claude", title = "Claude Code", icon = "sparkles" },
    { id = "shell", title = "No agent", subtitle = "A shell in the project", icon = "terminal" },
  }
  local function ask_new()
    local projects = run({ "projects", "--json" }, 10)
    local project = {}
    if #(projects.repos or {}) > 0 then
      local items = {}
      for _, r in ipairs(projects.repos) do
        items[#items + 1] = { id = r, title = r:match("/(.+)$") or r, subtitle = r, icon = "folder" }
      end
      items[#items + 1] = { id = "__other__", title = "Another repository…", subtitle = "Type owner/name", icon = "plus" }
      items[#items + 1] = { id = "__none__", title = "No project", subtitle = "A plain sandbox", icon = "terminal" }
      local choice = rex.ui.pick{ title = "Project", placeholder = "Filter projects", items = items }
      if not choice then return end
      if choice == "__other__" then
        choice = rex.ui.input{ title = "Repository", placeholder = "owner/name" }
        if not choice or trim(choice) == "" then return end
        choice = trim(choice)
      end
      if choice ~= "__none__" then project.repo = choice end
    end

    local name = rex.ui.input{ title = "Session name", placeholder = project.repo
      and "Also the branch's name. For example: api-fix. Leave blank for a random name"
      or "For example: api-fix. Leave blank for a random name" }
    if name == nil then return end
    if not project.repo then return new_session(name) end

    -- The agent of the settings (AGENT) comes first.
    local agents = {}
    for _, a in ipairs(AGENTS) do
      if a.id == projects.agent then table.insert(agents, 1, a) else agents[#agents + 1] = a end
    end
    project.agent = rex.ui.pick{ title = "Agent", placeholder = "Who works on it", items = agents }
    if not project.agent then return end
    if project.agent ~= "shell" then
      project.task = rex.ui.input{ title = "Task", placeholder = "What to do. Leave blank to tell it yourself" }
      if project.task == nil then return end
      project.task = trim(project.task)
    end
    return new_session(name, project)
  end

  -- Opening always goes through wake, also for a session that is awake: wake is what notices a vault session
  -- that ended in the OneCLI account or an address that changed, and mends it, and it opens the session's
  -- tab again when its last one was closed. It costs about a second.
  -- One that was put away is not waited for: "back" answers at once with its session, open again with a tab that
  -- wakes the sandbox and shows the steps. Rex stops an action's command after 30 seconds, and a wake with
  -- every tab to open again can take longer.
  local function open(name)
    local res = run({ "back", name, "--json" }, 20)
    if not res.away then
      res = run({ "wake", name, "--json" }, 28, "The sandbox may still be waking. Open it again in a moment.")
    end
    show(name, res)
    return res
  end

  -- Its sandbox sleeps, its session is closed, and a tab in the session "Done" stands for it: Rex folds a session
  -- into one row, so that is the folder. Open, or Enter in that tab, brings it back with its tabs.
  local function put_away(args)
    return run(args, 28, "Look in Sandbox: Sessions… whether it is put away.")
  end

  local function state_icon(state, away)
    if away then return "archivebox" end
    if state == "awake" then return "bolt" end
    if state == "asleep" then return "moon" end
    return "cloud"
  end

  rex.action{
    name = PREFIX .. "new",
    title = TITLE .. "New Session",
    category = cfg.category,
    keywords = "sandbox cloud boat onecli vault create box project repo agent task",
    -- Optional (the ?): Rex marks a plain "string" required, and the app leaves an action with a required
    -- argument out of its command palette. With any of them given it asks nothing.
    args = { name = "string?", repo = "string?", agent = "string?", task = "string?" },
    run = function(ctx, args)
      args = args or {}
      if args.name == nil and args.repo == nil and args.agent == nil and args.task == nil then return ask_new() end
      return new_session(args.name, args)
    end,
  }

  -- From a script: `rex do sandbox_sessions name=work` opens that session, waking it first, with no picker
  -- (`rex do -C <client> …` names the app to open it in when none is in front). `rex-sandbox list --json`
  -- lists them. Rex shows every action in the app's palette, so there are no actions for scripts only.
  rex.action{
    name = PREFIX .. "sessions",
    title = TITLE .. "Sessions…",
    category = cfg.category,
    keywords = "sandbox cloud boat onecli open wake sleep delete box put away done",
    args = { name = "string?" },
    run = function(ctx, args)
      if args and args.name and args.name ~= "" then return open(args.name) end
      local list = run({ "list", "--json" }, 20)
      local items = {
        { id = "__new__", title = "+ New session…", subtitle = "A fresh sandbox with vault access", icon = "plus" },
      }
      local by_name = {}
      for _, s in ipairs(list) do
        by_name[s.name] = s
        items[#items + 1] = {
          id = s.name,
          title = s.name,
          subtitle = ("%s · %s"):format(s.away and "put away" or s.state or "unknown", s.id or ""),
          icon = state_icon(s.state, s.away),
        }
      end
      local choice = rex.ui.pick{ title = "Sandbox sessions", placeholder = "Filter sessions", items = items }
      if not choice then return end

      if choice == "__new__" then return ask_new() end

      local s = by_name[choice] or {}
      local what = {
        { id = "open", title = "Open", subtitle = s.away and "Bring it back with its tabs, then connect"
          or s.state == "awake" and "Connect to it" or "Wake it, then connect", icon = "terminal" },
      }
      if not s.away then
        what[#what + 1] = { id = "away", title = "Put away", subtitle = "The sandbox sleeps, and its row moves into Done. Open brings it back with its tabs", icon = "archivebox" }
      end
      what[#what + 1] = { id = "sleep", title = "Sleep", subtitle = "Stop the sandbox. Its disk is kept and it costs nothing while stopped", icon = "moon" }
      what[#what + 1] = { id = "delete", title = "Delete…", subtitle = "End its vault access and delete the sandbox for good", icon = "trash" }
      local action = rex.ui.pick{ title = choice, placeholder = "Choose what to do", items = what }
      if not action then return end

      if action == "open" then
        open(choice)
      elseif action == "away" then
        put_away({ "away", choice, "--json" })
      elseif action == "sleep" then
        disconnect(choice)
        run({ "sleep", choice }, 28)
      elseif action == "delete" then
        local sure = rex.ui.pick{
          title = "Delete " .. choice .. " for good?",
          placeholder = "Confirm",
          items = {
            { id = "cancel", title = "Cancel", subtitle = "Keep the sandbox and its files", icon = "xmark" },
            { id = "delete", title = "Delete for good", subtitle = "Its vault access ends, the sandbox and every file in it are removed", icon = "trash" },
          },
        }
        if sure == "delete" then
          disconnect(choice)
          run({ "delete", choice, "--yes" }, 28)
        end
      end
    end,
  }

  -- The session in front, when it is a sandbox's (the command knows by its terminals, else by its name). From a
  -- script: `rex do sandbox_away name=work`.
  rex.action{
    name = PREFIX .. "away",
    title = TITLE .. "Put Away",
    description = "The sandbox sleeps, and its session moves into Done as a tab. Open brings it back with its tabs.",
    category = cfg.category,
    keywords = "sandbox done put away archive fold hide tidy sleep finished",
    args = { name = "string?" },
    run = function(ctx, args)
      if args and args.name and args.name ~= "" then return put_away({ "away", args.name, "--json" }) end
      if not ctx.session_id then error("rex-sandbox: no session is in front. Say which: name=<session>", 0) end
      return put_away({ "away", "--session", ctx.session_id, "--json" })
    end,
  }

  -- Cmd+V. Rex pastes, as it always does, except for a picture or files in a sandbox's terminal: Rex cannot send
  -- those to another computer than its server's. The helper does, and their paths there are pasted, which is what
  -- Rex does on this computer. An agent takes the path of a picture as the picture.
  local TERMINAL = "com.superlogical.terminal"
  local STATE = os.getenv("REX_SANDBOX_HOME") or (HOME .. "/.config/rex-sandbox")

  -- The sandbox a terminal runs in, or nil.
  local function sandbox_of(block_id)
    local list = block_id and rex.session.list_blocks{}
    for _, b in ipairs(list and list.blocks or {}) do
      if b.block_id == block_id and b.host and b.creator_name == TERMINAL then
        local hosts = rex.call("hosts.list", {})
        for _, h in ipairs(hosts and hosts.hosts or {}) do
          if h.id == b.host and h.label and is_file(STATE .. "/sessions/" .. h.label .. ".json") then return h.label end
        end
      end
    end
  end

  rex.action{
    name = PREFIX .. "paste",
    title = TITLE .. "Paste",
    description = "Pastes the clipboard. A picture or files go to the sandbox first.",
    category = cfg.category,
    keywords = "paste clipboard picture image screenshot file upload",
    run = function(ctx)
      -- Whatever goes wrong in looking, Rex still pastes. Only a picture that could not be sent is an error.
      local res = {}
      if not ctx.server and ctx.client_id then
        local ok, answer = pcall(function()
          local name = sandbox_of(ctx.block_id)
          return name and run({ "paste", name, ctx.client_id }, 28)
        end)
        if ok and answer then res = answer end
      end
      if res.failed then error("rex-sandbox: " .. res.failed, 0) end
      if res.paste then
        -- Not the terminal's own "input": the Rex of a sandbox can be 1.0, which does not have it.
        local _, err = rex.call("block.event", {
          session_id = ctx.session_id, block_id = ctx.block_id, event = { type = "paste", payload = { text = res.paste } },
        })
        if err ~= nil then error("rex-sandbox: " .. tostring(err), 0) end
        return
      end
      rex.client.queue("pane.paste")
    end,
  }

  -- Cmd+V is taken by default, so not where it could do nothing more than Rex, nor from a binding of yours.
  if keys.paste and not (opts.keys and opts.keys.paste) then
    local ok, yours = pcall(function() return #rex.bindings{ key = keys.paste } > 0 end)
    if not is_file("/usr/bin/osascript") or not ok or yours then keys.paste = false end
  end

  for name, key in pairs(keys) do
    if key then rex.bind(key, PREFIX .. name) end
  end

  -- Every terminal opened in a sandbox's session runs in the sandbox, also one from the app's New Tab, which
  -- would run on this computer (rex-sandbox tabs). It is started as Rex loads this config, and outlives the
  -- load. Only in a config (a rex do script has rex.args), and the command starts nothing before Rex 1.1.
  if rex.args == nil and rex.exec and rex.exec.start then
    pcall(function() rex.exec.start({ bin(), "tabs", "--start" }, { detach = true }) end)
  end
end

return M
