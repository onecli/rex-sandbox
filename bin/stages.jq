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
# What a sandbox says is shown in a terminal here. Without control characters it is words, and cannot move the cursor,
# hide a line or make a link.
def clean: [explode[] | select(. >= 32 and (. < 127 or . > 159))] | implode;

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

# From what gh answers for a branch: {number, url, state, draft, asked, review, ci, conflict, by, with}. "by" is who pushed last, when it
# was not you. "with" is who has your pull request in hand though nobody was asked: a teammate who pushed last, or who
# reviewed the last commit (by the commit, not the time: one made before a review can be pushed after it). A bot has
# nothing in hand, and what somebody else opened waits for you.
def pulls($me; $repo; $branch; $dir):
  [.[] | {number, url, state, draft: .isDraft, asked: ((.reviewRequests // []) | length), review: (.reviewDecision // ""),
    ci: ([(.statusCheckRollup // [])[] | (.conclusion // "") as $c | if $c != "" then $c else (.state // "") end]
      | if any(.[]; . == "" or . == "PENDING" or . == "IN_PROGRESS" or . == "QUEUED" or . == "EXPECTED" or . == "WAITING" or . == "REQUESTED") and
          (any(.[]; . == "FAILURE" or . == "ERROR" or . == "TIMED_OUT") | not) then "running"
        # Only what is known to be good is green: a check that was cancelled, or an answer not known here, is not.
        elif all(.[]; . == "SUCCESS" or . == "NEUTRAL" or . == "SKIPPED") then "green" else "red" end),
    # GitHub works this out when it is asked, and until then it says that it does not know: null.
    conflict: (if .mergeable == "CONFLICTING" then true elif .mergeable == "MERGEABLE" then false else null end),
    by: (((.commits // []) | last | .authors // [] | first | .login // "") | if . == "" or . == $me then null else . end),
    with: (((.commits // []) | last // {}) as $c | ($c.authors // [] | first | .login // "") as $by
      | if $me == "" or (.author.login // "") != $me then null
        elif $by != "" and $by != $me and ($by | endswith("[bot]") | not) then $by
        else [(.reviews // [])[]
            | select((.authorAssociation // "") as $a | ["OWNER", "MEMBER", "COLLABORATOR"] | index($a))
            | select((.author.login // "") != $me and .state != "DISMISSED" and (.commit.oid // "") != "" and .commit.oid == $c.oid)
            | .author.login] | last end),
    head: ((.commits // []) | last | .oid // null), of: [$repo, $branch], dir: $dir}];

# What GitHub does not know at the moment is as it was, for as long as nothing was pushed. Else the board would go back and
# forth each time that main moves.
def kept($known): map(if .conflict == null then . as $p
  | .conflict = ([$known[] | select(.url == $p.url and .head == $p.head) | .conflict] | first) else . end);
# The pull request that a sandbox is named after: "pr-2033-actions-bump" is about #2033. {repo, branch, dir, number}, of the
# repository in which the sandbox has the branch of its own name, or else its first.
def named($name): .repos // [] | ($name | capture("^pr-(?<n>[0-9]+)(-|$)") | .n | tonumber) as $n
  | (([.[] | select(.[1] == $name)] + .) | first) // empty | {repo: .[0], branch: .[1], dir: .[2], number: $n};

# You sent it to review where GitHub does not see it, as in a chat, and said so ("rex-sandbox sent"). $sent has the commit
# it was sent at, by address: {<url>: {head, at}}. A push after that takes it back.
def sent($sent): map(if .head != null and $sent[.url].head == .head then .sent = true else . end);
# The notes that still stand, from all of them: one that was answered, or whose CI failed, is over, also when the same
# commit is green later. $prs is every pull request that is known.
def still_sent($prs): . as $sent
  | reduce ($prs[] | select(.state != "OPEN" or .ci == "red" or .review == "CHANGES_REQUESTED" or .review == "APPROVED")) as $p ($sent; del(.[$p.url]));

# How one is named: by its number, and by its repository too when the sandbox has another of that number ("tagged").
def pr: .tag // "#\(.number)";
def tagged: . as $all | map(. as $p | if any($all[]; .number == $p.number and .url != $p.url)
  then .tag = ((.of[0] // "" | split("/") | last // "") + "#\(.number)") else . end);
def held: .asked > 0 or ((.with != null or .sent) and (.draft | not));
def review: if .sent and .with == null and .asked == 0 then "sent to review"
  else "in review" + (if .with and .by == null then " by " + .with else "" end) end;
# The button that the board has for each: it was sent to review, or that was a mistake.
def acts: [.[] | select(.state == "OPEN" and .ci == "green" and (.draft | not) and .head != null
    and .conflict != true and .review != "APPROVED" and .review != "CHANGES_REQUESTED" and .with == null and .asked == 0)
  | {act: (if .sent then "unsent" else "sent" end), pr: pr, url}];
def why: if .conflict then "has conflicts" elif .ci == "running" then "CI running" elif held then review else "draft" end;
def pushed: [.[] | select(.by) | .by] | unique | if length > 0 then " (" + join(", ") + " pushed)" else "" end;

# ---- one tab: its agent (or none), its pull requests, how many helpers of that agent are at work

def tab($agent; $prs; $helpers):
  ([$prs[] | select(.state == "OPEN")]) as $open
  | ("\($helpers) helper\(if $helpers == 1 then "" else "s" end)") as $helped
  | ([$open[] | select(.ci == "red")] | first) as $red
  | ([$open[] | select(.conflict)] | first) as $conflict
  | ([$open[] | select(.review == "CHANGES_REQUESTED")] | first) as $changes
  | ([$open[] | select(.review == "APPROVED" and .ci == "green" and (.draft | not))] | first) as $approved
  # Green, not a draft, and nobody else has it in hand: it waits for you, not for a review.
  | [$open[] | select(.ci == "green" and (.conflict | not) and (.draft | not) and (held | not))] as $ready
  | ([$open[] | select(. as $p | any($ready[]; .url == $p.url) | not)] | map("\(pr) \(why)") | join(", ")) as $rest
  | (if $agent and ($agent.busy | not) then $agent.asks // ($agent.last | question) else null end) as $asks
  | if $asks then {stage: "needs", rank: 0, say: "❓ \($asks)", state: "blocked:kind=question"}
    elif $agent.busy then {stage: "working", rank: 0, say: "⏳ at work\(if $helpers > 0 then ", " + $helped else "" end)", state: "working"}
    elif $helpers > 0 then {stage: "working", rank: 0, say: "⏳ \($helped) at work", state: "working"}
    elif $red then {stage: "needs", rank: 1, say: "⚠️ \($red | pr) CI is red\([$red] | pushed)", state: "blocked"}
    elif $conflict then {stage: "needs", rank: 1, say: "⚠️ \($conflict | pr) has conflicts\([$conflict] | pushed)", state: "blocked"}
    elif $changes then {stage: "needs", rank: 1, say: "⚠️ \($changes | pr) changes asked", state: "blocked"}
    elif $approved then {stage: "needs", rank: 2, say: "✅ \($approved | pr) approved, merge?", state: "idle"}
    elif $ready != [] then {stage: "needs", rank: 2, state: "idle",
      say: "✅ \($ready | map(pr) | join(" ")) ready\(if $rest != "" then ", " + $rest else "" end)\($open | pushed)"}
    elif $open != [] then {stage: "waiting", rank: 0, say: "🕐 \($rest)\($open | pushed)", state: "idle"}
    # What was merged says more than what was closed beside it.
    elif $prs != [] then ([$prs[] | select(.state == "MERGED")] + $prs | first) as $p
      | {stage: "done", rank: 0, say: "🏁 \($p | pr) \($p.state | ascii_downcase)", state: "idle"}
    elif $agent and ($agent.last // "") != "" then {stage: "needs", rank: 2, say: "👀 finished, have a look", state: "idle"}
    else {stage: "unknown", rank: 0, say: "nothing started yet", state: "idle"} end | .say |= clean;

# The open pull requests, for the board's line under a tab whose own words do not name them all.
def under($prs):
  . as $say | [$prs[] | select(.state == "OPEN")] as $open
  | if all($open[]; pr as $n | $say | test($n + "\\b")) then "" else
      [$open[] | pr + " " + (if .ci == "red" then "CI is red" elif .conflict then "has conflicts" elif .ci == "running" then "CI running"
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
  .prs = ((.prs // []) | tagged)
  | . as $in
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
      [{window: $first, tty: null, kind: null} + (tab(null; $in.prs // []; ([$agents[] | select(.busy)] | length)) | .under = (.say | under($in.prs // [])) | .acts = ($in.prs // [] | acts))]
    else [$mine | to_entries[] | .key as $k | .value
      | {window, block: (.here // null), tty: (if $in.awake and .kind == "jcode" then .tty else null end), kind}
        + (($share[$k | tostring] // []) as $own | tab($who[.sid]; $own; $helpers[.sid] // 0) | .under = (.say | under($own)) | .acts = ($own | acts))] end)
  | map(if $first == null then .window = null | .say += " (no tab open)" else . end
      | if $in.awake then . else .state = null | .say += " (asleep)" end)
  | sort_by((.stage as $s | stages | index($s)), .rank)
  | {name: $in.name, stage: .[0].stage, rank: .[0].rank, tabs: .,
     links: ([($in.prs // [])[] | {key: pr, value: .url}] | from_entries),
     # For when it sleeps: which tab is whose, and what an agent had told Rex.
     seen: (if $in.seen then $in.seen + {tabs: (if $in.awake then [$mine[] | . + {told: (if .kind == "jcode" then null else $who[.sid] end)}] else $in.seen.tabs // [] end)} else null end)};

# ---- the board

# How many columns a text takes in a terminal: most marks take two, and what only changes the one before it takes none.
def cols: [explode[] | if . == 65039 or . == 8205 then 0
    elif (. >= 127744 and . <= 129791) or . == 9203 or . == 9898 or . == 9899 or . == 9925 or . == 9989 or . == 10067 or . == 9888
      or (. >= 4352 and . <= 4447) or (. >= 11904 and . <= 42191) or (. >= 44032 and . <= 55203) or (. >= 63744 and . <= 64255) or (. >= 65280 and . <= 65376) then 2
    else 1 end] | add // 0;
# Cut to <n> columns, not characters: "take" what fits, "fit" with a mark that something was cut.
def take($n): reduce (explode[] | [.] | implode) as $c ({w: 0, s: "", full: false};
    ($c | cols) as $k | if .full or .w + $k > $n then .full = true else .w += $k | .s += $c end) | .s;
def fit($n): if cols > $n then take($n - 1) + "…" else . end;
def blank($n): if $n > 0 then " " * $n else "" end;

# A line is a list of pieces, {s, style, to}: "to" is where a click on it goes, {url} or {session, window}, or what it
# does, {act, url}.
def width: [.[].s | cols] | add // 0;
# The pieces of a line that fit in <n> columns, each with where its click goes.
def taken($n): reduce .[] as $p ({w: 0, out: [], full: false};
    if .full then . else .w as $w | ($p.s | take($n - $w)) as $s | .full = ($s != $p.s) | .w += ($s | cols)
        | (if $s != "" then .out += [$p + {s: $s}] else . end) end) | .out;
# The words of a text in lines of <width> columns, <most> lines at most. A pull request's number is a piece of its own.
def wrap($room; $most; $words; $style; $to):
  reduce ($words[]) as $w ([[]];
    (.[-1] | width) as $have | ($w | width) as $need
    | if $have > 0 and $have + 1 + $need > $room then . + [$w] elif $have > 0 then .[-1] += [{s: " ", style: $style, to: $to}] + $w else .[-1] += $w end)
  # One word that is wider than the window is cut, and so is what comes after the last line.
  | map(if width > $room then taken($room - 2) + [{s: "…", style: $style, to: $to}] else . end)
  | if length > $most then .[:$most] | .[-1] |= ((if width + 1 >= $room then taken($room - 3) else . end) + [{s: "…", style: $style, to: $to}]) else . end;
# The name of a pull request in a text, as its link is kept under: "#5", or "shop#5" when there are two of that number.
def refs: [match("[A-Za-z0-9_.-]*#[0-9]+"; "g") | .string];
def linked($links): $links[.] // $links["#" + (split("#") | last)];
def words($links; $urls; $style; $to):
  def plain: if . == "" then [] else [{s: ., style: $style, to: $to}] end;
  # A word can name several, as "#5/#6". Its first key goes before the whole word, as in "[1] (#5)".
  [split(" ")[] | . as $w | reduce refs[] as $n ({rest: $w, out: []};
      (.rest | split($n)) as $around | ($n | linked($links)) as $u
      | (if $u then ($urls | index($u)) else null end) as $i
      | (if $i then [{s: "[\($i + 1)] ", style: "2", to: {url: $u}}] else [] end) as $key
      | .out += (if .out == [] then $key + ($around[0] | plain) else ($around[0] | plain) + $key end)
          + (if $u then [{s: $n, style: "4", to: {url: $u}}] else ($n | plain) end)
      | .rest = ($around[1:] | join($n)))
    | .out + (.rest | plain)];

# The table, from all sandboxes, for a window of <columns> by <rows>: {text, urls, hits}. "urls" are what the keys 1 to 9
# open, and "hits" where a click goes: {row, from, to, url}, with an "act" for a button, or
# {row, from, to, session, window}.
# A wide window has the names on the left and what they say on the right. A narrow one, as a phone, has it all in one
# column. Each sandbox has a line of air after it, for as long as there is room.
# (Not $cols and $width: a parameter of that name would hide the function above.)
# $told is what the manager last told the agent of each sandbox, by its name: {at, text}.
def board($now; $columns; $rows; $told):
  def head: {needs: ["1;33", "🟠 NEEDS YOU"], working: ["1;36", "🔵 WORKING"], waiting: ["1;34", "⚪ WAITING"], done: ["1;32", "🟢 DONE"], unknown: ["2", "⚫ NOT KNOWN"]}[.];
  . as $all
  | ($columns >= 90) as $wide
  | (if $wide then 2 else 1 end) as $edge
  | (([$all[].name | length] | max // 0) + 6 | if . < 24 then 24 elif . > 36 then 36 else . end) as $left
  | (if $wide then $edge + 2 + $left else $edge + 3 end) as $in
  | ([$columns - $in - 2, 100] | min | if . < 12 then 12 else . end) as $room
  | (reduce ($all[] | .links as $l | .tabs[] | .say, (.under // "") | refs[] | linked($l) // empty) as $u ([];
      if index($u) then . else . + [$u] end) | .[:9]) as $urls
  # What a tab says: its mark, then its words beside the mark, then its pull requests, each on its own when it is narrow.
  | def said($x; $first):
      . as $t | {session: $x.session, window: .window} as $go | (if $go.session then $go else null end) as $to
      | (.say + (if $first and $x.stage == "working" then ", \((($now - $x.since) / 60) | floor) min" else "" end)) as $say
      # (Not by index: jq 1.6 counts bytes there, and a mark has more than one.)
      | ($say | split(" ")) as $all | $all[0] as $mark
      | ($all[1:] | join(" ") | words($x.links; $urls; "0"; $to)) as $w
      | (wrap($room - 3; (if $wide then 2 else 4 end); $w; "0"; $to) | to_entries | map((if .key == 0 then [{s: $mark, style: "0", to: $to}, {s: blank(3 - ($mark | cols)), style: "0", to: null}] else [{s: "   ", style: "0", to: null}] end) + .value) | .[]),
        ((.under // "") | if . == "" then empty elif $wide then . else split("  ")[] end
          | words($x.links; $urls; "2"; null) as $w | wrap($room - 3; 2; $w; "2"; null) | map([{s: "   ", style: "0", to: null}] + .) | .[]),
        ((.acts // [])[] | {act, url} as $do | (.pr | fit([$room - 20, 4] | max)) as $pr | [{s: "   ", style: "0", to: null}]
          + (if .act == "sent" then [{s: " Sent to review ", style: "7", to: $do}, {s: " \($pr)", style: "2", to: null}]
             else [{s: "Undo", style: "2;4", to: $do}, {s: " sent \($pr)", style: "2", to: null}] end));
    def one:
      . as $x | {s: ("⛵ " + ($x.name | cut($left - 4))), style: (if $x.session then "1;4" else "1" end), to: (if $x.session then {session: $x.session, window: $x.tabs[0].window} else null end)} as $name
      | [.tabs | to_entries[] | .key as $k | .value | said($x; $k == 0)] as $tabs
      | ($told[$x.name] // null | if . == null then [] else (($now - .at) / 60 | floor) as $m
          | ("↳ manager: " + (.text | gsub("\\s+"; " ") | clean | cut(120))) as $t
          | (if $m < 1 then ", just now" elif $m < 120 then ", \($m) min ago" else ", \($m / 60 | floor) h ago" end) as $ago
          | [[{s: ("   " + ($t | fit($room - 3 - ($ago | length))) + $ago), style: "2", to: null}]] end) as $said
      | ($tabs + $said) as $lines
      | if $wide then [$lines | to_entries[] | [{s: blank($edge + 2), style: "0", to: null}]
            + (if .key == 0 then [$name, {s: blank($left - ($name.s | cols)), style: "0", to: null}] else [{s: blank($left), style: "0", to: null}] end) + .value]
        else [[{s: blank($edge), style: "0", to: null}, $name]] + [$lines[] | [{s: blank($edge + 3), style: "0", to: null}] + .] end;
    def table($air):
      [stages[] as $s | [$all[] | select(.stage == $s)] | select(. != []) | ($s | head) as $h
        | [[]] + [[{s: blank($edge), style: "0", to: null}, {s: $h[1], style: $h[0], to: null}, {s: "  \(length)", style: "2", to: null}]]
          + (if $air then [[]] else [] end) + ([.[] | one + (if $air then [[]] else [] end)] | add)] | add // [];
  # (The lines at the bottom are the board's own: three, and air.)
  table(true) as $airy | (if ($airy | length) + 3 <= $rows then $airy else table(false) end)
  | (if length + 3 > $rows then .[:([$rows - 4, 1] | max)] + [[{s: "\(blank($edge))… and more. Make the window taller to see it", style: "2", to: null}]] else . end)
  | {text: ([.[] | [.[] | if .to.url and (.to.act | not) then "\u001b]8;;\(.to.url)\u001b\\\u001b[\(.style)m\(.s)\u001b[0m\u001b]8;;\u001b\\" elif .style == "0" then .s else "\u001b[\(.style)m\(.s)\u001b[0m" end] | add // ""] | join("\n")),
     urls: $urls,
     hits: [to_entries[] | .key as $row | .value | reduce .[] as $p ({at: 1, out: []}; ($p.s | cols) as $n
       | (if $p.to and $n > 0 then .out += [$p.to + {row: ($row + 1), from: .at, to: (.at + $n - 1)}] else . end) | .at += $n) | .out[]]};
def board($now; $columns; $rows): board($now; $columns; $rows; {});
