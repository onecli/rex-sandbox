# stages.jq: where the work of each sandbox stands, for "rex-sandbox stages". Rules only: it is given what was seen and
# answers what to show, so test/stages.sh can ask it anything without a Rex, a GitHub or a sandbox.
#
# In, for one sandbox:
#   {name, awake, me, now, blocks, status, seen, prs}
#     blocks   its session's blocks on the Rex server here, in the order of the tabs
#     status   {<block>: what the program in it told Rex itself (program_status)}
#     seen     what sandbox/agents.sh said, now or when it was last awake: {terms, agents, repos}
#     prs      its pull requests, as "pulls" makes them
# Out: {stage, tabs: [{window, tty, stage, say, state, kind}], links}, the most urgent tab first. "say" has its mark.

def stages: ["needs", "working", "waiting", "done", "unknown"];
def cut($n): if length > $n then .[:$n - 1] + "…" else . end;

# ---- what an answer leaves to you

def lines: [split("\n")[] | gsub("[*_`#>]"; "") | sub("^\\s+"; "") | sub("\\s+$"; "") | select(. != "")];
# Options, and words that hand them over: a choice with no question mark.
def choice:
  .[-14:] as $l
  | [$l[] | capture("^([-•]\\s*)?(?<o>[a-e]|[1-9])[.)]\\s+\\S") | .o] as $o
  | if ($o | unique | length) >= 2 and
      ($l | join("\n") | test("\\b(your (choice|call|decision)|my pick|if you say|pick one|tell me which|reply with|say (yes|which))\\b"; "i"))
    then "pick " + ($o[:-1] | join(", ")) + " or " + $o[-1] else null end;
# The question that an answer ends with. In its last lines only: earlier ones were often answered there.
def question:
  lines as $l
  | [$l[-6:][] | select(endswith("?"))] | last // null
  | if . then (. as $q | [$q | match("[.!:]\\s+"; "g") | .offset + .length] | last // 0) as $i | .[$i:] else ($l | choice) end;

# ---- pull requests

# From what gh answers for a branch: {number, url, state, draft, asked, review, ci, by, with}. "by" is who pushed last, when it
# was not you. "with" is who has your pull request in hand though nobody was asked: a teammate who pushed last, or who
# reviewed after the last push. A bot has nothing in hand, and what somebody else opened waits for you.
def pulls($me; $repo; $branch; $dir):
  [.[] | {number, url, state, draft: .isDraft, asked: ((.reviewRequests // []) | length), review: (.reviewDecision // ""),
    ci: ([(.statusCheckRollup // [])[] | (.conclusion // "") as $c | if $c != "" then $c else (.state // "") end]
      | if any(.[]; . == "FAILURE" or . == "ERROR" or . == "TIMED_OUT") then "red"
        elif any(.[]; . == "" or . == "PENDING" or . == "IN_PROGRESS" or . == "QUEUED" or . == "EXPECTED") then "running" else "green" end),
    by: (((.commits // []) | last | .authors // [] | first | .login // "") | if . == "" or . == $me then null else . end),
    with: (((.commits // []) | last // {}) as $c | ($c.authors // [] | first | .login // "") as $by
      | if $me == "" or (.author.login // "") != $me then null
        elif $by != "" and $by != $me and ($by | endswith("[bot]") | not) then $by
        else [(.latestReviews // [])[]
            | select((.authorAssociation // "") as $a | ["OWNER", "MEMBER", "COLLABORATOR"] | index($a))
            | select((.author.login // "") != $me and .state != "DISMISSED" and (.submittedAt // "") > ($c.committedDate // ""))
            | .author.login] | last end),
    of: [$repo, $branch], dir: $dir}];

def pr: "#\(.number)";
def held: .asked > 0 or (.with != null and (.draft | not));
def review: "in review" + (if .with and .by == null then " by " + .with else "" end);
def why: if .ci == "running" then "CI running" elif held then review else "draft" end;
def pushed: [.[] | select(.by) | .by] | unique | if length > 0 then " (" + join(", ") + " pushed)" else "" end;

# ---- one tab: its agent (or none), its pull requests, how many helpers of that agent are at work

def tab($agent; $prs; $helpers):
  ([$prs[] | select(.state == "OPEN")]) as $open
  | ("\($helpers) helper\(if $helpers == 1 then "" else "s" end)") as $helped
  | ([$open[] | select(.ci == "red")] | first) as $red
  | ([$open[] | select(.review == "CHANGES_REQUESTED")] | first) as $changes
  | ([$open[] | select(.review == "APPROVED" and .ci == "green" and (.draft | not))] | first) as $approved
  # Green, not a draft, and nobody else has it in hand: it waits for you, not for a review.
  | [$open[] | select(.ci == "green" and (.draft | not) and (held | not))] as $ready
  | ([$open[] | select(. as $p | any($ready[]; .number == $p.number) | not)] | map("\(pr) \(why)") | join(", ")) as $rest
  | (if $agent and ($agent.busy | not) then $agent.asks // ($agent.last | question) else null end) as $asks
  | if $asks then {stage: "needs", rank: 0, say: "❓ \($asks)", state: "blocked:kind=question"}
    elif $agent.busy then {stage: "working", rank: 0, say: "⏳ at work\(if $helpers > 0 then ", " + $helped else "" end)", state: "working"}
    elif $helpers > 0 then {stage: "working", rank: 0, say: "⏳ \($helped) at work", state: "working"}
    elif $red then {stage: "needs", rank: 1, say: "⚠️ \($red | pr) CI is red\([$red] | pushed)", state: "blocked"}
    elif $changes then {stage: "needs", rank: 1, say: "⚠️ \($changes | pr) changes asked", state: "blocked"}
    elif $approved then {stage: "needs", rank: 2, say: "✅ \($approved | pr) approved, merge?", state: "idle"}
    elif $ready != [] then {stage: "needs", rank: 2, state: "idle",
      say: "✅ \($ready | map(pr) | join(" ")) ready\(if $rest != "" then ", " + $rest else "" end)\($open | pushed)"}
    elif $open != [] then {stage: "waiting", rank: 0, say: "🕐 \($rest)\($open | pushed)", state: "idle"}
    # What was merged says more than what was closed beside it.
    elif $prs != [] then ([$prs[] | select(.state == "MERGED")] + $prs | first) as $p
      | {stage: "done", rank: 0, say: "🏁 \($p | pr) \($p.state | ascii_downcase)", state: "idle"}
    elif $agent and ($agent.last // "") != "" then {stage: "needs", rank: 2, say: "👀 finished, have a look", state: "idle"}
    else {stage: "unknown", rank: 0, say: "nothing started yet", state: "idle"} end;

# The open pull requests, for the board's line under a tab whose own words do not name them all.
def under($prs):
  . as $say | [$prs[] | select(.state == "OPEN")] as $open
  | if all($open[]; pr as $n | $say | test($n + "\\b")) then "" else
      [$open[] | pr + " " + (if .ci == "red" then "CI is red" elif .ci == "running" then "CI running"
        elif .review == "CHANGES_REQUESTED" then "changes asked" elif .review == "APPROVED" then "approved"
        elif .draft then "draft" elif held then review else "ready" end)] | join("  ") + ($open | pushed) end;

# ---- which tab is which

# When Rex made a terminal, in milliseconds: its name begins with that.
def hex: explode | reduce .[] as $c (0; . * 16 + (if $c > 96 then $c - 87 else $c - 48 end));
def born: sub("^.*:"; "") | gsub("-"; "") | ascii_downcase | .[:12] | if test("^[0-9a-f]{12}$") then hex else 0 end;
# A tab here is the terminal in the sandbox that was made right after it: Rex makes both names by one clock. A terminal
# of an older session has no tab, and is left out.
def match_tabs($blocks; $terms):
  [$blocks | to_entries[] | .key as $i | .value as $b | $terms | to_entries[]
    | {i: $i, j: .key, d: ((.value.block | born) - ($b.block_id | born))} | select(.d >= 0 and .d < 30000)]
  | sort_by(.d, .i)
  | reduce .[] as $p ({here: {}, there: {}};
      if .here[$p.i | tostring] != null or .there[$p.j | tostring] then . else .here[$p.i | tostring] = $p.j | .there[$p.j | tostring] = true end)
  | .here as $here
  | [range($blocks | length) | . as $i | $here[tostring] | select(. != null) | $terms[.] + {window: $blocks[$i].window_id, here: $blocks[$i].block_id}];

# What an agent told Rex itself, as an agent. What this wrote for jcode is not the agent's own word.
def told:
  [(.records // [])[] | select((.id // "") == "")] | first
  | if . == null or .app == "jcode" then null
    elif .state == "blocked" then {busy: false, last: "",
      asks: ((.msg // "" | sub("^answer: "; "")) as $m | if $m != "" then $m
        elif .kind == "permission" then "may it go on?" elif .kind == "auth" then "it needs a login" else "it waits for you" end)}
    else {busy: (.state == "working"), last: (if .state == "done" or .state == "idle" then "finished" else "" end), asks: null} end;

# ---- a sandbox

def box:
  . as $in
  | [.blocks[] | select(.host and .window_id)] as $here
  | ([.blocks[] | select(.window_id)] | first | .window_id // null) as $first
  # Asleep, its terminals are out of their tabs and notes have their places: what was seen last still names the tabs.
  | (if .awake then match_tabs($here; .seen.terms // []) else .seen.tabs // [] end) as $tabs
  | [$tabs[] | select(.kind != "" and .kind != "run")
      | if .kind == "jcode" then . else .sid = .here end] as $mine
  | (.status // {}) as $status
  # The agent of a sandbox that sleeps is not at work, whatever it was when it was last seen.
  | [(.seen.agents // [])[] | if $in.awake then . else .busy = false end] as $agents
  | ([$mine[] | . as $t | {key: .sid, value: (if .kind == "jcode" then ([$agents[] | select(.id == $t.sid)] | first)
      elif $in.awake then ($status[.here] // {} | told) else (.told // null | if . then .busy = false else . end) end)}] | from_entries) as $who
  | [$mine[].sid] as $shown
  | (if $mine == [] then {} else
      reduce ($agents[] | select(.busy and (.id as $i | $shown | index($i) | not))) as $h ({};
        (if $h.parent and ($shown | index($h.parent)) then $h.parent else $shown[0] end) as $boss | .[$boss] += 1) end) as $helpers
  # A pull request is of the agent in whose folder it is checked out. What is in nobody's goes to the first.
  | (reduce (.prs // [])[] as $p ({};
      ([$mine | to_entries[] | select($p.dir != "" and ((.value.dir + "/") | startswith($p.dir + "/"))) | .key] | first // 0) as $k
      | .[$k | tostring] += [$p])) as $share
  | (if .seen == null and (.prs // []) == [] then
      [{window: $first, tty: null, kind: null, stage: "unknown", rank: 0, say: "not looked at yet", state: null}]
    elif $mine == [] then
      [{window: $first, tty: null, kind: null} + (tab(null; $in.prs // []; ([$agents[] | select(.busy)] | length)) | .under = (.say | under($in.prs // [])))]
    else [$mine | to_entries[] | .key as $k | .value
      | {window, block: (.here // null), tty: (if $in.awake and .kind == "jcode" then .tty else null end), kind}
        + (($share[$k | tostring] // []) as $own | tab($who[.sid]; $own; $helpers[.sid] // 0) | .under = (.say | under($own)))] end)
  | map(if $first == null then .window = null | .say += " (no tab open)" else . end
      | if $in.awake then . else .state = null | .say += " (asleep)" end)
  | sort_by((.stage as $s | stages | index($s)), .rank)
  | {name: $in.name, stage: .[0].stage, rank: .[0].rank, tabs: .,
     links: ([($in.prs // [])[] | {key: (.number | tostring), value: .url}] | from_entries),
     # For when it sleeps: which tab is whose, and what an agent had told Rex.
     seen: (if $in.seen then $in.seen + {tabs: (if $in.awake then [$mine[] | . + {told: (if .kind == "jcode" then null else $who[.sid] end)}] else $in.seen.tabs // [] end)} else null end)};

# ---- the board

# The table, from all sandboxes: {text, urls}. A pull request's number is a link, and the key before it opens it too.
# $told is what the manager last told the agent of each sandbox, by its name: {at, text}.
def board($now; $width; $told):
  def numbers: [match("#([0-9]+)"; "g") | .captures[0].string];
  def head: {needs: "\u001b[1;33m  🟠 NEEDS YOU", working: "\u001b[1;36m  🔵 WORKING", waiting: "\u001b[1;34m  ⚪ WAITING",
    done: "\u001b[1;32m  🟢 DONE", unknown: "\u001b[2m  ⚫ NOT KNOWN"}[.] + "\u001b[0m";
  . as $all
  | (reduce ($all[] | .links as $l | .tabs[] | .say, (.under // "") | numbers[] | $l[.] // empty) as $u ([];
      if index($u) then . else . + [$u] end) | .[:9]) as $urls
  # Cut before the keys are put in, with room left for them.
  | def linked($l; $room): (numbers | length) as $n | cut([$room - 4 * $n, 20] | max)
      | gsub("#(?<n>[0-9]+)"; .n as $n | $l[$n] as $u | if $u == null then "#" + $n else
          ($urls | index($u)) as $i | (if $i == null then "" else "\u001b[2m[\($i + 1)]\u001b[22m " end)
          + "\u001b]8;;\($u)\u001b\\\u001b[4m#\($n)\u001b[24m\u001b]8;;\u001b\\" end);
  [stages[] as $s | [$all[] | select(.stage == $s)] | select(. != []) | "", ($s | head), (.[] | . as $x | (.tabs | to_entries[]
      # (The boat is one character and two columns wide.)
      | (if .key == 0 then "⛵ " + $x.name else "" end) as $n
      | "    " + $n + (" " * ([(if .key == 0 then 27 else 28 end) - ($n | length), 1] | max))
          + (.value.say + (if .key == 0 and $x.stage == "working" then ", \((($now - $x.since) / 60) | floor) min" else "" end) | linked($x.links; $width - 34)),
        (.value.under // "" | select(. != "") | "    " + (" " * 31) + linked($x.links; $width - 37))),
      ($told[$x.name] // empty | (($now - .at) / 60 | floor) as $m
        | "    " + (" " * 31) + "\u001b[2m↳ manager: " + (.text | gsub("\\s+"; " ") | cut([$width - 62, 20] | max))
          + (if $m < 1 then ", just now" else ", \($m) min ago" end) + "\u001b[0m"))]
  | {text: join("\n"), urls: $urls};
def board($now; $width): board($now; $width; {});
