-- Smoke test: loads rex_sandbox.lua in a `rex do` script, answers every palette prompt from the arguments
-- instead of a person, and runs one action. It shows what the action asked, what it would tell the Rex app
-- to do, and what it answered.
--
--   rex do test/smoke.lua plugin=$PWD/rex_sandbox.lua action=sessions    -- the picker, cancelled at once
--   rex do test/smoke.lua plugin=... action=new name=demo
--   rex do test/smoke.lua plugin=... action=new input=demo            -- the name typed into the prompt
--   rex do test/smoke.lua plugin=... action=sessions name=demo        -- open demo, as a script would
--   rex do test/smoke.lua plugin=... action=sessions picks=demo,open  -- pick a session, then what to do
--   rex do test/smoke.lua plugin=... action=sessions picks=demo,delete,delete
--
-- action=sessions with no picks and no name changes nothing. The others really make, wake, stop or delete
-- sandboxes.
local a = rex.args
assert(a.plugin, "pass plugin=/path/to/rex_sandbox.lua")

local actions = {}
local real_action = rex.action
rex.action = function(def) actions[def.name] = def end

local picks = {}
for p in tostring(a.picks or ""):gmatch("[^,]+") do picks[#picks + 1] = p end
local asked = {}
rex.ui = rex.ui or {}
rex.ui.pick = function(o)
  local ids = {}
  for _, it in ipairs(o.items or {}) do ids[#ids + 1] = it.id .. (it.subtitle and (" [" .. it.subtitle .. "]") or "") end
  asked[#asked + 1] = { pick = o.title, items = ids }
  local answer = table.remove(picks, 1)
  if answer then return answer end
  return nil, "cancelled"
end
rex.ui.input = function(o)
  asked[#asked + 1] = { input = o.title }
  if a.input ~= nil then return a.input end
  return nil, "cancelled"
end

local queued = {}
rex.client = rex.client or {}
rex.client.queue = function(method, params) queued[#queued + 1] = { method = method, params = params } end

local M = dofile(a.plugin)
M.setup{ cli = a.cli or "rex-sandbox", vault = a.vault, idle_minutes = a.idle }
rex.action = real_action

for _, n in ipairs({ "sandbox_new", "sandbox_sessions", "sandbox_paste" }) do
  assert(actions[n], "missing action " .. n)
end
local count = 0
for _ in pairs(actions) do count = count + 1 end
assert(count == 3, "expected 3 actions, got " .. count)
if not a.action then
  print("ok: 3 actions defined")
  return
end
-- action=paste block=<a terminal's ID> client=<the app's ID> is Cmd+V in that terminal.
local ok, res = pcall(actions["sandbox_" .. a.action].run, { session_id = rex.session_id, block_id = a.block, client_id = a.client }, { name = a.name })
print(rex.json.encode({ ok = ok, answer = res, asked = asked, told_the_app = queued }))
