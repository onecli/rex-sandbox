#!/bin/sh
# A session that opens in a project (new --repo, --agent, --task): what the options are taken for, what
# travels to the sandbox, how its tab is asked for, what sandbox/project.sh does there, and which questions
# the plugin asks. The sandbox's git, jcode, claude and rex are pretend ones, and its home is a folder here.
# Makes no sandbox, reaches nothing outside and changes nothing in your own config.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
rex=${REX:-rex}
command -v "$rex" >/dev/null 2>&1 || rex="/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
c=.config/rex-sandbox

fail() {
  echo "FAIL ($1): $2" >&2
  exit 1
}
is() { # case, got, expected
  [ "$2" = "$3" ] || fail "$1" "got '$2', not '$3'"
  echo "ok ($1)"
}

# ---- the options

# in_script <bash code>: run the code with bin/rex-sandbox loaded and two repositories in the settings.
in_script() {
  mkdir -p "$tmp/state"
  HERE="$here" REX_SANDBOX_HOME="$tmp/state" REX_SANDBOX_REPOS="acme/web, acme/api,other/api" REX_SANDBOX_AGENT="${agent:-}" \
    bash -c '. "$HERE/bin/rex-sandbox" || exit 1; '"$1" 2>&1
}
agent=jcode
is "a name from REPOS" "$(in_script 'full_repo web')" acme/web
is "owner/name" "$(in_script 'full_repo some-one/x.y')" some-one/x.y
is "an address" "$(in_script 'full_repo https://github.com/some/thing.git')" some/thing
for bad in api nope 'a/b;id' 'a/b/c' '../..' 'a/-b c' "a/\$(id)"; do
  if out=$(BAD=$bad in_script 'full_repo "$BAD"'); then fail "refused" "'$bad' was taken as '$out'"; fi
done
echo "ok (two of one name, an unknown one and odd ones are refused)"

# project_of <repo> <agent> <task>
project_of() { R=$1 A=$2 T=$3 in_script 'project_json fix "$R" "$A" "$T"; printf "%s" "$PROJECT"'; }
is "nothing asked" "$(project_of '' '' '')" ''
is "AGENT with a repository" "$(project_of web '' '')" '{"repo":"acme/web","branch":"fix","agent":"jcode","task":"","trusted":true}'
is "not in REPOS: not trusted" "$(project_of some/one claude '')" '{"repo":"some/one","branch":"fix","agent":"claude","task":"","trusted":false}'
is "an agent and no repository" "$(project_of '' claude hi | jq -r '.agent + .task + (.trusted | tostring)')" claudehifalse
task="it's \"quoted\" \$(touch $tmp/ran) \`id\`
second line"
is "a task is kept as it is" "$(project_of web claude "$task" | jq -r .task)" "$task"
if project_of web shell do-it >/dev/null; then fail "a task for a shell" "was taken"; fi
if project_of web vim '' >/dev/null; then fail "an unknown agent" "was taken"; fi
if project_of web claude "$(head -c 8001 /dev/zero | tr '\0' x)" >/dev/null; then fail "a long task" "was taken"; fi
agent=
is "no AGENT: a shell" "$(project_of web '' '' | jq -r .agent)" shell
if project_of web '' do-it >/dev/null; then fail "a task with no agent" "was taken"; fi
echo "ok (what cannot work is refused)"
is "projects --json" "$(in_script 'cmd_projects --json')" '{"repos":["acme/web","acme/api","other/api"],"agent":"shell"}'

# The options go on to the tab that makes the session. Every jq on this computer has to keep the last one.
for jq in $(which -a jq); do
  is "options for the tab, $("$jq" --version)" "$(JQDIR=$(dirname "$jq") in_script 'PATH=$JQDIR:$PATH; json_args --vault work --task "a b
c"')" '["--vault","work","--task","a b\nc"]'
done

# ---- what travels, and the tab that is asked for

pack() { # <label> <repo>
  mkdir -p "$tmp/$1.work" "$tmp/$1"
  W="$tmp/$1.work" R=$2 in_script 'ensure_key; project_json fix "$R" "" ""; pack_files "$W"' || fail "$1" "could not be packed"
  openssl base64 -d -A <"$tmp/$1.work/pack" | tar -xzf - -C "$tmp/$1"
}
pack with web
bash -n "$tmp/with/$c/project.sh" || fail "pack" "the copy of project.sh that is sent does not parse"
is "the project travels" "$(jq -r .repo "$tmp/with/$c/project.json")" acme/web
pack without ''
[ ! -e "$tmp/without/$c/project.sh" ] && [ ! -e "$tmp/without/$c/project.json" ] || fail "pack" "a plain session carries a project"
echo "ok (a plain session carries none)"

# tab <repo>: the layout Rex is asked for, taken by a pretend rex.
tab() {
  R=$1 in_script 'fake() { case "$3" in session.create) printf "%s" "$4" >"$REX_SANDBOX_HOME/asked"; echo "{\"session_id\":\"s\"}" ;; *) echo "{}" ;; esac; }
    REX=fake; rex_tab_size() { :; }; rex_sessions_by_host() { :; }; project_json fix "$R" "" ""; rex_open_tab fix host1 >/dev/null'
  jq -c '.initial_windows[0].layout.block.options' "$tmp/state/asked"
}
is "a plain session's tab" "$(tab '')" null
is "a project's tab" "$(tab web)" '{"shell":"none","command":["/bin/bash","-lc","exec bash \"$HOME/.config/rex-sandbox/project.sh\""]}'

# ---- in the sandbox

git=$(command -v git)
mkdir -p "$tmp/remote/acme" "$tmp/bin"
"$git" init -q -b main "$tmp/remote/acme/web"
"$git" -C "$tmp/remote/acme/web" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m first
# git takes the pretend GitHub for the real one. An agent notes where it runs and what it was given.
for a in claude jcode; do
  cat >"$tmp/bin/$a" <<'EOF'
#!/bin/sh
{ basename "$0"; pwd; git branch --show-current; for x; do printf '<%s>\n' "$x"; done; } >"$HOME/agent"
echo "${JCODE_MERMAID_PICKER_PROBE:-}" >"$HOME/images"
echo "${SSH_TTY:-} ${JCODE_PERF_TIER:-}" >"$HOME/remote"
[ "$(basename "$0")" = claude ] || { i=0; while [ ! -e "$HOME/typed" ] && [ $i -lt 100 ]; do sleep 0.1; i=$((i + 1)); done; }
EOF
done
# The pretend rex shows jcode's prompt for a moment, then its question until that is answered, then the prompt
# again. Like the Rex 1.0 of a sandbox it knows no --submit. What is pasted counts once Enter was pressed.
cat >"$tmp/bin/rex" <<'EOF'
#!/bin/sh
case "$1 $2" in
  "capture -b")
    if [ -e "$HOME/answered" ] || [ ! -e "$HOME/drawn" ]; then echo ' 1> '; else echo '   How would you like to begin?'; fi
    touch "$HOME/drawn" ;;
  "send-key -b")
    [ "$4" = enter ] || exit 0
    if [ -e "$HOME/pasted" ]; then mv "$HOME/pasted" "$HOME/typed"; else touch "$HOME/answered"; fi ;;
  "send -b") shift 4; printf '%s' "$1" >"$HOME/pasted" ;;
  *) echo "unknown: $*" >&2; exit 2 ;;
esac
EOF
# project.sh ends in a login shell. Here that is a note that it came to it, and where.
printf '#!/bin/sh\necho /dev/pts/7\n' >"$tmp/bin/tty"
cat >"$tmp/bin/bash" <<'EOF'
#!/bin/sh
pwd >"$HOME/shell"
EOF
chmod +x "$tmp/bin/"*
real_bash=$(command -v bash)

# inside <case> <project.json>: run project.sh in a new home. Its output lands in $home/out.
inside() {
  home=$tmp/home-$1
  mkdir -p "$home/$c"
  home=$(cd "$home" && pwd -P)
  printf '%s\n' "$2" >"$home/$c/project.json"
  # Without what the terminal this test runs in has: over ssh that is an SSH_TTY of its own.
  env -u SSH_TTY -u JCODE_PERF_TIER -u JCODE_MERMAID_PICKER_PROBE \
    HOME="$home" PATH="$tmp/bin:$PATH" REX_BLOCK=block:1 GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_COUNT=1 \
    GIT_CONFIG_KEY_0="url.file://$tmp/remote/.insteadOf" GIT_CONFIG_VALUE_0=https://github.com/ \
    "$real_bash" "$here/sandbox/project.sh" >"$home/out" 2>&1 </dev/null || fail "$1" "$(cat "$home/out")"
}
json() { jq -cn --arg r "$1" --arg a "$2" --arg t "$3" --argjson k "$4" '{repo: $r, branch: "fix", agent: $a, task: $t, trusted: $k}'; }

inside claude "$(json acme/web claude "$task" true)"
is "Claude Code, on the branch, with the task" "$(cat "$home/agent")" "claude
$home/web
fix
<-->
<$task>"
is "its folder is trusted" "$(jq -r --arg d "$home/web" '.projects[$d].hasTrustDialogAccepted' "$home/.claude.json")" true
is "then a shell in the project" "$(cat "$home/shell")" "$home/web"
[ ! -e "$tmp/ran" ] || fail "task" "a command inside the task was run"
echo "ok (nothing in a task is run)"

# A second tab that runs the same project is a plain shell.
rm "$home/agent" "$home/shell"
env HOME="$home" PATH="$tmp/bin:$PATH" "$real_bash" "$here/sandbox/project.sh" >"$home/out" 2>&1 </dev/null
[ ! -e "$home/agent" ] && [ -e "$home/shell" ] || fail "a second tab" "the task was started twice"
echo "ok (a second tab does not start the task again)"

inside stranger "$(json acme/web claude '' false)"
[ ! -e "$home/.claude.json" ] || fail "trust" "a repository that is not in REPOS was trusted"
is "no task: no arguments" "$(sed -n '4,$p' "$home/agent")" ''

inside jcode "$(json acme/web jcode "$task" true)"
is "jcode is asked in the project" "$(sed -n 2,3p "$home/agent")" "$home/web
fix"
is "jcode is given the task, as a paste" "$(cat "$home/typed")" "$(printf '\033[200~%s\033[201~' "$task")"
is "jcode is told to ask the terminal for images" "$(cat "$home/images")" 1
is "and that its terminal is on another computer, for what you copy" "$(cat "$home/remote")" "/dev/pts/7 reduced"

inside missing "$(json acme/gone claude 'do it' true)"
[ ! -e "$home/agent" ] || fail "a failed clone" "the agent was started"
grep -q 'acme/gone could not be cloned' "$home/out" && grep -q 'do it' "$home/out" || fail "a failed clone" "$(cat "$home/out")"
[ -e "$home/shell" ] || fail "a failed clone" "left no shell"
echo "ok (a failed clone says so, shows the task and leaves a shell)"

inside noagent "$(json '' shell '' false)"
is "a shell only" "$(cat "$home/shell")" "$(pwd)"

# A repository that came with a saved image starts the branch from what the repository is now.
mkdir -p "$tmp/home-image/$c"
"$git" clone -q "file://$tmp/remote/acme/web" "$tmp/home-image/web"
"$git" -C "$tmp/home-image/web" remote set-url origin https://github.com/acme/web.git
"$git" -C "$tmp/remote/acme/web" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m second
ln -s web "$tmp/remote/acme/web.git"
inside image "$(json Acme/web shell '' true)"
is "an image's clone is brought up to date" "$("$git" -C "$home/web" log -1 --format=%s)" second

# Another repository of the same name in the image is neither used nor trusted.
mkdir -p "$tmp/home-other/$c"
"$git" init -q -b main "$tmp/home-other/web"
"$git" -C "$tmp/home-other/web" remote add origin https://github.com/other/web
inside other "$(json acme/web claude '' true)"
is "another repository's folder is left alone" "$(sed -n 2p "$home/agent")" "$home/acme-web"
is "and is not trusted" "$(jq -c '.projects | keys' "$home/.claude.json")" "[\"$home/acme-web\"]"

# jcode is quit before it was ready: the task must not reach what runs in the tab next.
mv "$tmp/bin/jcode" "$tmp/jcode.kept"
printf '#!/bin/sh\nexit 0\n' >"$tmp/bin/jcode"
chmod +x "$tmp/bin/jcode"
inside quit "$(json acme/web jcode 'do it' true)"
sleep 4
[ ! -e "$home/typed" ] && [ ! -e "$home/pasted" ] || fail "jcode was quit" "the task was typed all the same"
echo "ok (jcode was quit: the task is not typed later)"
mv "$tmp/jcode.kept" "$tmp/bin/jcode"

# Your own setup never finishes. (The wait is cut short here: sleep does nothing.)
printf '#!/bin/sh\n' >"$tmp/bin/sleep"
chmod +x "$tmp/bin/sleep"
mkdir -p "$tmp/home-slow/$c"
touch "$tmp/home-slow/$c/custom.sh"
inside slow "$(json acme/web claude 'do it' true)"
rm "$tmp/bin/sleep"
[ ! -e "$home/agent" ] && grep -q 'still running after three minutes' "$home/out" || fail "a slow setup" "$(cat "$home/out")"
echo "ok (a setup that does not finish is said, and starts no agent)"

# ---- the plugin's questions

# menu <case> <projects answer> <answers, a Lua list> <the arguments expected after --in-tab, or "nothing">
menu() {
  mkdir -p "$tmp/lua"
  cp "$here/rex_sandbox.lua" "$tmp/lua/rex_sandbox.lua"
  touch "$tmp/lua/cli"
  cat >"$tmp/lua/init.lua" <<EOF
local answers, new, made = { $3 }, nil, "nothing"
local n = 0
local function answer() n = n + 1; if answers[n] == false then return nil end; return answers[n] end
rex.ui = { pick = answer, input = answer }
rex.client = { queue = function() end }
local exec = rex.exec
rex.exec = setmetatable({ start = function() end }, { __call = function(_, argv)
  if argv[2] == "projects" then return { ok = true, stdout = [[$2]], stderr = "" } end
  local rest, on = {}, false
  for i, a in ipairs(argv) do
    if on then rest[#rest + 1] = a end
    if a == "--in-tab" then on = true end
  end
  made = (argv[3] == "--json" and "" or argv[3]) .. "|" .. table.concat(rest, " ")
  return { ok = true, stdout = '{"name":"x","session_id":"s"}', stderr = "" }
end })
local real = rex.action
rex.action = function(def) if def.name == "sandbox_new" then new = def end return real(def) end
require("rex_sandbox").setup{ cli = "$tmp/lua/cli" }
new.run({}, {})
assert(made == "$4", "made: " .. made)
assert(n == #answers, "asked " .. n .. " questions, not " .. #answers)
rex.exec, rex.action = exec, real
EOF
  out=$("$rex" config check "$tmp/lua/init.lua" 2>&1) || fail "$1" "$out"
  echo "ok ($1)"
}
two='{"repos":["acme/web","acme/api"],"agent":"claude"}'
menu "menu: no REPOS asks the name alone" '{"repos":[],"agent":"shell"}' '"api-fix"' 'api-fix|'
menu "menu: project, name, agent, task" "$two" '"acme/web", "api-fix", "jcode", " do it "' 'api-fix|--repo acme/web --agent jcode --task do it'
menu "menu: a shell is given no task" "$two" '"acme/web", "", "shell"' '|--repo acme/web --agent shell'
menu "menu: another repository" "$two" '"__other__", " some/one ", "x", "claude", ""' 'x|--repo some/one --agent claude'
menu "menu: no project" "$two" '"__none__", "x"' 'x|'
menu "menu: left at the project" "$two" 'false' nothing
menu "menu: left at the task" "$two" '"acme/web", "x", "claude", false' nothing
