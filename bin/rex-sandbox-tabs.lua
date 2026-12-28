-- rex-sandbox-tabs.lua: every terminal opened in a sandbox's Rex session runs in that sandbox.
--
-- With Rex 1.1 a sandbox's session lives on the Rex server of your computer, and each of its tabs runs on a
-- host of its own. A tab made without a host, such as one from the app's New Tab or + button, runs on your
-- computer. This script hears every new block (rex do --all), and when a terminal on your computer joins a
-- session that is a sandbox's (labelled with the name of a rex-sandbox host), it puts a terminal on the
-- sandbox in the same place and closes the one on your computer. When the sandbox is asleep, the terminal
-- put there instead runs "rex-sandbox wake <name> --here", which wakes it and then gives way to a terminal in
-- the sandbox.
--
-- When a sandbox falls asleep, the Rex app shows its tabs as failed: their host cannot be reached. This script
-- then covers each of them with a pane on your computer, in the same tab, which says that the sandbox is asleep
-- and wakes it when you press Enter ("rex-sandbox asleep <name>"). The pane closes once the sandbox is back.
-- Nothing here wakes a sandbox by itself. "rex-sandbox tabs" runs this script, with these arguments:
--
--   state=<rex-sandbox's folder>  self=<the rex-sandbox command>  env=<its REX_SANDBOX_* variables, as JSON>
--   icon=<the mark before a sandbox's session name, or nothing>
--
-- It ends by itself once the server has had no sandbox's session at two looks in a row, a minute apart (one
-- to two minutes after the last one), and New Session, wake and the plugin start it again.

local SHELL = "com.superlogical.terminal.shell"
local STATE = rex.args.state or ""
local SELF = rex.args.self or "rex-sandbox"
local ICON = rex.args.icon or ""
local ENV = {}
if rex.args.env and rex.args.env ~= "" then
  local ok, t = pcall(rex.json.decode, rex.args.env)
  if ok and type(t) == "table" then ENV = t end
end

-- The sandbox hosts of this server, by label: hosts whose address rex-sandbox made, ssh://<name>.rex-sandbox/.
local function sandbox_hosts()
  local found = {}
  local hosts = rex.call("hosts.list", {})
  for _, h in ipairs(hosts and hosts.hosts or {}) do
    for _, e in ipairs(h.endpoints or {}) do
      if type(e) == "string" and e:find("^ssh://[^/]*%.rex%-sandbox/") then found[h.label] = h.id end
    end
  end
  return found
end

-- A session's label without the mark rex-sandbox puts before a sandbox's name. The mark set now (icon=,
-- which is REX_SANDBOX_ICON or the provider's own) is taken off as it is, whatever its characters.
-- Otherwise a run of bytes that are not plain ASCII, then spaces, is taken off: the provider's mark, or one
-- a session was made with before the setting changed. What is left is the sandbox's name.
local function plain(label)
  label = tostring(label or "")
  if ICON ~= "" and label:sub(1, #ICON + 1) == ICON .. " " then
    return (label:sub(#ICON + 2):gsub("^%s+", ""))
  end
  return (label:gsub("^[\128-\255]+%s+", ""))
end

local function session_label(session_id)
  local list = rex.call("session.list", {})
  for _, s in ipairs(list and list.sessions or {}) do
    if s.session_id == session_id then return plain(s.label) end
  end
end

-- Whether rex-sandbox's connect turned a connection to the sandbox away in the last minute, because it was
-- asleep or not ready. Rex tries again by itself, so the note stays fresh while the sandbox sleeps.
local function refused_lately(name)
  local f = io.open(STATE .. "/sessions/" .. name .. ".refused", "r")
  if not f then return false end
  local at = tonumber(f:read("*l") or "")
  f:close()
  return at ~= nil and os.time() - at < 60
end

-- The size the Rex app gave the terminal it opened on this computer, once it has one (a second at most).
-- The terminal put on the sandbox is made at that size: the Rex app 1.0.2 draws a tab on another host at
-- the size the terminal was made with, so one made at the default 80 by 24 wraps every longer line.
local function size_of(session_id, block_id)
  for _ = 1, 10 do
    local s = rex.call("block.method", { session_id = session_id, block_id = block_id, method = "size" })
    if type(s) == "table" and s.owner and s.columns and s.rows then return { columns = s.columns, rows = s.rows } end
    rex.sleep(0.1)
  end
end

-- Put <layout> beside the block, then close the block, so the new one takes its place and is focused. The
-- block may not be in a window yet when the event arrives, and the server reaches a host on first use, so
-- both are waited for: 4 seconds at most, and no longer once rex-sandbox's connect has turned the sandbox
-- away (<name>, for a terminal on the sandbox). A sandbox that is asleep answers "not been reached" too, each
-- time after about 2 seconds.
local function replace(session_id, block_id, layout, name)
  local res, err
  local t0 = os.time()
  while true do
    res, err = rex.call("session.new_split", {
      session_id = session_id, anchor_id = block_id, direction = "horizontal", side = "after",
      focus = true, layout = layout,
    })
    if res then break end
    local e = tostring(err)
    if not (e:find("not been reached") or e:find("not placed") or e:find("not in a window")) then break end
    if os.time() - t0 >= 4 or (name and refused_lately(name)) then break end
    rex.sleep(0.1)
  end
  if not res then return false, err end
  local _, cerr = rex.call("block.close", { session_id = session_id, block_id = block_id })
  if cerr then rex.log("warn", ("rex-sandbox: the terminal on this computer did not close: %s"):format(tostring(cerr))) end
  local new = res.block_ids and res.block_ids[1]
  if new then rex.call("session.focus_block", { session_id = session_id, block_id = new }) end
  return true
end

local function waking_tab(name)
  return { block = { flavor = SHELL, label = "Waking " .. name,
    options = { shell = "none", command = { SELF, "wake", name, "--here" }, env = ENV } } }
end

-- Whether the sandbox is awake, as its provider says (rex-sandbox state, about 300 ms). Asked before a
-- terminal is opened on it: a call to a host that cannot be reached holds the whole session up, and the
-- server makes the terminal anyway when the host comes back, which would be one tab too many.
local function awake(name)
  if refused_lately(name) then return false end
  local r = rex.exec({ SELF, "state", name }, { env = ENV, timeout = 10 })
  return r ~= nil and r.ok and r.stdout:match("^awake") ~= nil
end

rex.on("block_created", function(ctx, ev)
  if ev.host or ev.flavor ~= SHELL then return end
  -- The tabs rex-sandbox opens on this computer itself: New Session's, which shows the steps while the
  -- sandbox is made, the one that wakes a sandbox and the one that says it is asleep.
  if ev.label and (ev.label:find("^Starting ") or ev.label:find("^Waking ") or ev.label:find("^Asleep ")) then return end
  local name = session_label(ctx.session_id)
  local host_id = name and sandbox_hosts()[name]
  if not host_id then return end
  if awake(name) then
    local size = size_of(ctx.session_id, ev.block_id)
    local ok, err = replace(ctx.session_id, ev.block_id,
      { block = { flavor = SHELL, host = host_id, options = size and { size = size } or nil } }, name)
    if ok then return end
    rex.log("info", ("rex-sandbox: %s did not answer (%s), so it is woken"):format(name, tostring(err)))
  end
  local ok, err = replace(ctx.session_id, ev.block_id, waking_tab(name))
  if not ok then rex.log("warn", ("rex-sandbox: a tab in %s stays on this computer: %s"):format(name, tostring(err))) end
end)

-- The blocks of a session, and the name and host of the sandbox it belongs to, or nothing.
local function sandbox_of(session_id)
  local name = session_label(session_id)
  local host_id = name and sandbox_hosts()[name]
  if not host_id then return end
  local list = rex.call("session.list_blocks", { session_id = session_id })
  return name, host_id, list and list.blocks or {}
end

-- Tabs (windows) that were covered since their sandbox fell asleep, each with the pane that had the focus and
-- the enlarged one. Covered once per sleep: a cover you closed stays closed.
local covered = {}

-- Cover the dead tabs of this session. The pane goes into the tab itself, enlarged over the terminal that lost
-- its host, so the tab stays the one you know and the terminal under it can come back. Only when the provider
-- says that the sandbox is asleep, and not just out of reach, as when your own network is down.
local function cover(session_id)
  local name, host_id, blocks = sandbox_of(session_id)
  if not name then return end
  local dead, has = {}, {}
  for _, b in ipairs(blocks) do
    if b.window_id then
      if b.label == "Asleep " .. name then has[b.window_id] = true end
      if b.host == host_id and b.availability and b.availability.state == "unavailable" and not covered[b.window_id] then
        dead[b.window_id] = b.block_id
      end
    end
  end
  for w in pairs(has) do dead[w] = nil end
  if not next(dead) then return end
  local r = rex.exec({ SELF, "state", name }, { env = ENV, timeout = 10 })
  if not (r and r.ok and r.stdout:match("^asleep")) then return end
  local view = rex.call("session.view", { session_id = session_id }) or {}
  for _, w in ipairs(view.windows or {}) do
    local under = dead[w.window_id]
    if under then
      local res, err = rex.call("session.new_split", {
        session_id = session_id, anchor_id = under, direction = "horizontal", side = "after", focus = false,
        layout = { block = { flavor = SHELL, label = "Asleep " .. name,
          options = { shell = "none", command = { SELF, "asleep", name }, env = ENV } } },
      })
      if res and res.block_ids then
        covered[w.window_id] = { focus = w.focused_block_id, zoom = w.zoomed_block_id }
        rex.call("session.zoom_block", { session_id = session_id, block_id = res.block_ids[1], zoom = true })
      else
        rex.log("warn", ("rex-sandbox: could not say that %s is asleep: %s"):format(name, tostring(err)))
      end
    end
  end
  -- Enlarging a pane brings its tab forward. You stay on the tab you were on.
  if view.active_window_id then
    rex.call("session.focus_window", { session_id = session_id, window_id = view.active_window_id })
  end
end

-- One at a time per session: its tabs lose their host together, and each says so.
local busy, again = {}, {}
local function fell_asleep(session_id)
  if busy[session_id] then again[session_id] = true return end
  busy[session_id] = true
  repeat
    again[session_id] = nil
    local ok, err = pcall(cover, session_id)
    if not ok then rex.log("warn", "rex-sandbox: " .. tostring(err)) end
  until not again[session_id]
  busy[session_id] = nil
end

-- A terminal has its host again: the cover of its tab closes, and the tab is as it was.
local function came_back(session_id, block_id)
  local name, host_id, blocks = sandbox_of(session_id)
  if not name then return end
  local window
  for _, b in ipairs(blocks) do
    if b.block_id == block_id and b.host == host_id then window = b.window_id end
  end
  if not window then return end
  local before = covered[window] or {}
  covered[window] = nil
  for _, b in ipairs(blocks) do
    if b.window_id == window and b.label == "Asleep " .. name then
      local view = rex.call("session.view", { session_id = session_id }) or {}
      rex.call("block.close", { session_id = session_id, block_id = b.block_id })
      -- Only in the tab you are on: giving a pane the focus brings its tab forward.
      if view.active_window_id == window then
        if before.zoom then rex.call("session.zoom_block", { session_id = session_id, block_id = before.zoom, zoom = true })
        else rex.call("session.focus_block", { session_id = session_id, block_id = before.focus or block_id }) end
      end
    end
  end
end

rex.on("block_availability_changed", function(ctx, ev)
  if ev.availability and ev.availability.state == "unavailable" then fell_asleep(ctx.session_id)
  else came_back(ctx.session_id, ev.block_id) end
end)

-- No sandbox's session on this server at two looks in a row, a minute apart: stop. The server's sessions may
-- still be coming back when this starts, so the first look is a minute in.
local empty = 0
rex.every(60, function()
  local hosts = sandbox_hosts()
  local list = rex.call("session.list", {})
  local any = false
  for _, s in ipairs(list and list.sessions or {}) do
    if hosts[plain(s.label)] then
      any = true
      -- One that was asleep before this script started, or whose provider did not answer the first time.
      fell_asleep(s.session_id)
    end
  end
  if any then empty = 0 return end
  empty = empty + 1
  if empty >= 2 then rex.stop(0) end
end)
