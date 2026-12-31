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
-- then puts a note in the place of each of them, a pane on your computer which says that the sandbox is asleep
-- and wakes it when you press Enter ("rex-sandbox asleep <name>"). The terminal is taken out of its tab, not
-- closed, and gets its place back once the sandbox is awake.
-- Nothing here wakes a sandbox by itself. "rex-sandbox tabs" runs this script, with these arguments:
--
--   state=<rex-sandbox's folder>  self=<the rex-sandbox command>  env=<its REX_SANDBOX_* variables, as JSON>
--   stages=<the folder of the stages of this Rex server (bin/stages.sh)>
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
local ASLEEP = " 💤"
local function awake_label(label)
  label = tostring(label or "")
  return label:sub(-#ASLEEP) == ASLEEP and label:sub(1, -#ASLEEP - 1) or label
end
local function plain(label)
  label = awake_label(label)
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
  -- No answer is not an empty session: nothing is done until there is one.
  if not (list and list.blocks) then return end
  return name, host_id, list.blocks
end

-- The terminals that gave their place to a note: <terminal's block> = <note's block>. On disk, one pair per
-- line, because a terminal that is out of its tab is found again only through this. A file for each session:
-- two Rex servers can both have one of the same sandbox.
local function pairs_file(name, session_id)
  return STATE .. "/sessions/" .. name .. "." .. session_id:gsub("[^%w-]", "-") .. ".asleep"
end
local function read_pairs(file)
  local t, f = {}, io.open(file, "r")
  if not f then return t end
  for line in f:lines() do
    local terminal, note = line:match("^(%S+) (%S+)$")
    if terminal then t[terminal] = note end
  end
  f:close()
  return t
end
local function write_pairs(file, t)
  if not next(t) then os.remove(file) return true end
  local f = io.open(file, "w")
  if not f then return false end
  for terminal, note in pairs(t) do f:write(terminal, " ", note, "\n") end
  return f:close() and true or false
end

-- After panes gave their place to others (<to>: old block = new block): the new one has the focus, or is
-- enlarged, where the old one was. Both bring a tab forward, so the tab that was in front is put back.
local function settle(session_id, view, to)
  local moved = false
  for _, w in ipairs(view.windows or {}) do
    local focus, zoom = to[w.focused_block_id or ""], to[w.zoomed_block_id or ""]
    if focus then rex.call("session.focus_block", { session_id = session_id, block_id = focus }) end
    if zoom then rex.call("session.zoom_block", { session_id = session_id, block_id = zoom, zoom = true }) end
    moved = moved or focus or zoom
  end
  if moved and view.active_window_id then
    rex.call("session.focus_window", { session_id = session_id, window_id = view.active_window_id })
  end
end

-- What is open in each terminal: <block> = "claude". Asked while its sandbox is awake, for the note's icon. On
-- disk too, because this script starts again now and then, and a sandbox that sleeps cannot be asked.
local known = {}
local function programs_of(name, session_id)
  local file = pairs_file(name, session_id):gsub("%.asleep$", ".programs")
  known[file] = known[file] or read_pairs(file)
  return known[file], file
end
local SHELLS = { bash = true, zsh = true, sh = true, fish = true, dash = true, login = true }
local function ask_programs(session_id)
  local name, host_id, blocks = sandbox_of(session_id)
  if not name then return end
  local programs, file = programs_of(name, session_id)
  local changed = false
  for _, b in ipairs(blocks) do
    if b.host == host_id and b.window_id and not b.availability then
      local p = rex.call("block.method", { session_id = session_id, block_id = b.block_id, method = "process" })
      local f = type(p) == "table" and p.foreground
      -- No answer changes nothing: it may be on its way to sleep.
      if f then
        local label = tostring(f.script or f.argv0 or f.name or ""):match("([%w._-]+)$")
        local now = label and not SHELLS[(label:gsub("^-", ""))] and label:sub(1, 1) ~= "-" and label or nil
        if programs[b.block_id] ~= now then programs[b.block_id], changed = now, true end
      end
    end
  end
  if changed then write_pairs(file, programs) end
end

local function note_block(name, program)
  return { block = { flavor = SHELL, label = "Asleep " .. name,
    options = { shell = "none", command = { SELF, "asleep", name, program }, env = ENV } } }
end

-- Put a note in the place of each terminal in <dead>. The pair is on disk before the terminal is taken out.
local function put_notes(session_id, name, dead, blocks, notes, file)
  local r = rex.exec({ SELF, "state", name }, { env = ENV, timeout = 10 })
  -- "busy" is a sandbox on its way to sleep: Enter waits for that to end and then wakes it.
  if not (r and r.ok and (r.stdout:match("^asleep") or r.stdout:match("^busy"))) then return end
  -- The steps of the last wake, which the note would show for a wake that is under way.
  os.remove(STATE .. "/sessions/" .. name .. ".waking")
  local view = rex.call("session.view", { session_id = session_id }) or {}
  local placed, taken, to = {}, {}, {}
  for _, b in ipairs(blocks) do
    if b.window_id and b.label == "Asleep " .. name then placed[b.block_id] = b.window_id end
  end
  for _, note in pairs(notes) do taken[note] = true end
  for _, b in ipairs(dead) do
    -- One that is there already: this was cut short, or an older version of this script put it beside.
    local note = placed[notes[b.block_id] or ""] and notes[b.block_id]
    for id, window in pairs(placed) do
      if not note and window == b.window_id and not taken[id] then note = id end
    end
    local err
    if not note then
      local res
      res, err = rex.call("session.new_split", {
        session_id = session_id, anchor_id = b.block_id, direction = "horizontal", side = "after", focus = false,
        layout = note_block(name, (programs_of(name, session_id))[b.block_id]),
      })
      note = res and res.block_ids and res.block_ids[1]
    end
    if note then
      taken[note], notes[b.block_id] = true, note
      if write_pairs(file, notes) then
        _, err = rex.call("session.detach_block", { session_id = session_id, block_id = b.block_id })
        if not err then to[b.block_id] = note end
      else
        err = "cannot write " .. file
      end
    end
    if err then rex.log("warn", ("rex-sandbox: could not say that %s is asleep: %s"):format(name, tostring(err))) end
  end
  settle(session_id, view, to)
end

-- Give the terminals in <back> their place again, and close their notes. One whose note you closed gets a tab
-- of its own: what runs in it is never lost.
local function put_back(session_id, name, back, blocks, notes, file)
  local view = rex.call("session.view", { session_id = session_id }) or {}
  local placed, to = {}, {}
  for _, b in ipairs(blocks) do if b.window_id then placed[b.block_id] = true end end
  for _, b in ipairs(back) do
    local note = notes[b.block_id]
    if not placed[note] then note = nil end
    local err
    if not b.window_id then
      if not note then
        local res
        res, err = rex.call("session.new_window", { session_id = session_id, focus = false,
          layout = { block = { flavor = SHELL, label = "Waking " .. name, options = { shell = "none", command = { "sleep", "60" } } } } })
        note = res and res.block_ids and res.block_ids[1]
      end
      if note then
        _, err = rex.call("session.move_block", { session_id = session_id, block_id = b.block_id,
          anchor_block_id = note, direction = "horizontal", side = "after" })
      end
    end
    if not err and note then
      to[note] = b.block_id
      _, err = rex.call("block.close", { session_id = session_id, block_id = note })
    end
    if err then
      -- The pair stays, so the next look tries again.
      rex.log("warn", ("rex-sandbox: a tab of %s is not as it was: %s"):format(name, tostring(err)))
    else
      notes[b.block_id] = nil
      write_pairs(file, notes)
    end
  end
  settle(session_id, view, to)
end

-- Look at a sandbox's session, and put right what is not: a note where a terminal lost its host, when the
-- provider says that the sandbox is asleep (and not just out of reach, as when your own network is down), and
-- the terminal where it has its host again.
local function look(session_id)
  local name, host_id, blocks = sandbox_of(session_id)
  if not name then return end
  local file = pairs_file(name, session_id)
  local notes = read_pairs(file)
  local dead, back, there = {}, {}, {}
  for _, b in ipairs(blocks) do
    there[b.block_id] = true
    if b.host == host_id then
      if not (b.availability and b.availability.state == "unavailable") then
        if notes[b.block_id] then back[#back + 1] = b end
      elseif b.window_id then
        dead[#dead + 1] = b
      end
    end
  end
  for terminal in pairs(notes) do if not there[terminal] then notes[terminal] = nil write_pairs(file, notes) end end
  if #back > 0 then put_back(session_id, name, back, blocks, notes, file) end
  if #dead > 0 then put_notes(session_id, name, dead, blocks, notes, file) end
  -- The session's name says it too, for as long as a terminal has a note in its place.
  local list = rex.call("session.list", {})
  for _, s in ipairs(list and list.sessions or {}) do
    if s.session_id == session_id then
      local want = awake_label(s.label) .. (next(notes) and ASLEEP or "")
      if want ~= s.label then rex.call("session.set_label", { session_id = session_id, label = want }) end
    end
  end
end

-- One at a time per session: its terminals lose their host together, and each says so.
local busy, again = {}, {}
local function look_at(session_id)
  if busy[session_id] then again[session_id] = true return end
  busy[session_id] = true
  repeat
    again[session_id] = nil
    local ok, err = pcall(look, session_id)
    if not ok then rex.log("warn", "rex-sandbox: " .. tostring(err)) end
  until not again[session_id]
  busy[session_id] = nil
end

rex.on("block_availability_changed", function(ctx) look_at(ctx.session_id) end)

-- The stages in the sidebar (bin/stages.sh), when they are on: a round every 20 seconds, one at a time.
local staging = false
rex.every(20, function()
  local f = io.open((rex.args.stages or "") .. "/on", "r")
  if not f then return end
  f:close()
  if staging then return end
  staging = true
  local ok, r = pcall(rex.exec, { SELF, "stages", "--round" }, { env = ENV, timeout = 60 })
  staging = false
  if not ok or not r or not r.ok then
    rex.log("warn", "rex-sandbox: a round of the stages failed: " .. tostring(ok and r and r.stderr or r))
  end
end)

-- The end of each sandbox's vault session: moved on while it is awake, near once it sleeps (rex-sandbox vault).
local keeping = false
rex.every(60, function()
  if keeping then return end
  keeping = true
  local ok, r = pcall(rex.exec, { SELF, "vault", "--round" }, { env = ENV, timeout = 50 })
  keeping = false
  if not ok or not r or not r.ok then
    rex.log("warn", "rex-sandbox: a look at the vault sessions failed: " .. tostring(ok and r and r.stderr or r))
  end
end)

-- No sandbox's session on this server at two looks in a row, a minute apart: stop. The server's sessions may
-- still be coming back when this starts, so the first look is a minute in.
local empty = 0
rex.every(20, function()
  local hosts = sandbox_hosts()
  local list = rex.call("session.list", {})
  for _, s in ipairs(list and list.sessions or {}) do
    if hosts[plain(s.label)] then pcall(ask_programs, s.session_id) end
  end
end)
rex.every(60, function()
  local hosts = sandbox_hosts()
  local list = rex.call("session.list", {})
  local any = false
  for _, s in ipairs(list and list.sessions or {}) do
    if hosts[plain(s.label)] then
      any = true
      -- One that fell asleep or woke before this script started, or whose provider did not answer.
      look_at(s.session_id)
    end
  end
  if any then empty = 0 return end
  empty = empty + 1
  if empty >= 2 then rex.stop(0) end
end)
