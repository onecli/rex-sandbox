# manager.jq: what the manager is told, for "rex-sandbox manager". Rules only, read after stages.jq: it is given the
# board (stages.sh writes it) and what the manager was last told of, and answers what is news. test/manager.sh asks it
# anything without a Rex or a sandbox.

def clean: sub(" \\(asleep\\)$"; "");
# A tab's short name: the end of its window's, which Rex never gives twice.
def short: .[-4:];

# One line of the board per tab with an agent, or the one line of a sandbox that has none.
def facts:
  [.[] | .name as $n | (.tabs | map(select(.kind)) | length) as $k | .tabs[] | select(.window)
    | {key: "\($n) \(.window)", name: $n, tab: (.window | short), alone: ($k < 2), stage,
       asleep: (.say | test(" \\(asleep\\)$")),
       text: ((.say | clean) + (if (.under // "") != "" then " · " + .under else "" end)),
       # What makes it news: what the tab says, and of the line under it only what is someone's to act on. CI that runs
       # and then is green again, under a question that stands, is the same question.
       mark: ((.say | clean) + " " + ([(.under // "") | match("[A-Za-z0-9_.-]*#[0-9]+ (CI is red|has conflicts|changes asked|approved)"; "g") | .string] | join(" ")))}];
def seen: [facts[] | {key, value: {text: .mark, stage}}] | from_entries;

# What changed since $seen and is the manager's to know: all that needs someone, all that is done, and an agent that
# stopped with its work still open. One that goes to sleep or wakes says nothing new, also one that was at work when
# it went. One at work is left alone.
def news($seen):
  [facts[] | . as $f | $seen[$f.key] as $o
    | select(($o.text // "") != $f.mark)
    | select($f.stage == "needs" or $f.stage == "done" or ($f.stage == "waiting" and $o.stage == "working" and ($f.asleep | not)))
    | if $f.stage == "waiting" then .text = "stopped with its work open: " + .text else . end];

def who: .name + (if .alone then "" else " " + .tab end);
# The message that wakes the manager. $rules is the owner's instructions, given in full when they changed, and $role
# what the manager is, given once.
def message($news; $rules; $changed; $role):
  [ (if $role != "" then $role, "" else empty end),
    (if $news == [] then "[Board] nothing new on the board" else $news[] | "[Board] \(who): \(.text)\(if .asleep then " (asleep)" else "" end)" end),
    "",
    (if ($rules | test("\\S") | not) then "Your owner gave no instructions yet (instructions.md is empty). Do nothing but say what you see."
     elif $changed then "Your owner's instructions, changed since you last read them:", "", ($rules | sub("\\s+$"; ""))
     else "Your owner's instructions are as you last read them (instructions.md). Act by them." end)
  ] | join("\n");

# The tab that "tell" and "look" mean: {session, window, stage, say, asleep}, or {no: why not}.
def tab_of($n; $t):
  ([.[] | select(.name == $n)] | first) as $b
  | if $b == null then {no: "no sandbox named \($n) is on the board"}
    elif $b.session == null then {no: "\($n) has no session open in Rex"}
    else [$b.tabs[] | select(.window and .kind) | select($t == "" or (.window | endswith($t)))] as $m
      | if ($m | length) == 1 then $m[0] + {session: $b.session, asleep: ($m[0].say | test(" \\(asleep\\)$"))}
        elif $m == [] then {no: (if $t == "" then "\($n) has no agent in a tab" else "\($n) has no agent in a tab named \($t)" end)}
        else {no: ("\($n) has several agents, name one: " + ([$m[] | (.window | short) + " (" + (.say | clean | cut(40)) + ")"] | join(", ")))} end end;

# What is not an agent's to be asked by the manager: it stays with the owner.
def owners: test("\\b(gh\\s+pr\\s+merge|merge\\s+(it|this|that|the\\s+(pr|pull\\s+request|branch)|#[0-9]+|pr\\b)|(cut|make|publish|create)\\s+a\\s+release|gh\\s+release|npm\\s+publish|push\\s+(-f\\b|--force)|force[- ]push|delete\\s+the\\s+(repo|repository|branch|sandbox|database)|rm\\s+-rf\\s+[/~])"; "i");
