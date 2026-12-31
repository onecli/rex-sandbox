# rex-sandbox

Open each [Rex](https://www.superlogical.com/rex) session in its own cloud sandbox. Programs in the sandbox reach
your [OneCLI](https://onecli.sh) vault and hold none of your keys.

You pick **Sandbox: New Session** in Rex. A few seconds later you are in a terminal on a fresh machine, where
`gh`, `curl` and your coding agent can call the services in your vault. Leave it alone and the sandbox goes to
sleep. Come back and it wakes up with your files as you left them.

| | |
|---|---|
| A new session | 2 to 5 seconds over seven runs: about 4 with the sandbox in Tokyo, about 2 with it in Europe. With Rex 1.1, where your Rex also opens the session's tab, 4.6 to 11.4 seconds over five runs |
| Rex connecting to it | one ssh connection. 4 seconds from a Mac a third of a second away from the sandbox, 1 second when it is near. With Rex 1.1 it is part of the new session above |
| Waking a sleeping session | about 2 seconds within a few minutes of falling asleep. Later on 9 to 18 seconds, on another machine (see [Sleeping and waking](#sleeping-and-waking)) |
| A sleeping session costs | no machine time at Boat. Its disk is kept |
| Keys inside the sandbox | none of yours. One OneCLI session token, for this sandbox only |

Sandboxes come from [Boat](https://boat.dev) today. The provider is one small file, so another service can
be added (see [Another provider](#another-provider)).

> **Status: new.** Every command and every action below was run live against Boat and OneCLI: from a Linux
> machine in the role of your computer, set up from nothing by this README, and installed on a Mac, through
> that Mac's own Rex server with the Rex app running. **Known gap:** the Rex app shows a session in its
> sidebar only when your Rex server is 1.1 or later, which is a preview today. With Rex 1.0 it does not show
> it (see [The Rex app](#the-rex-app)). Seen once in the Rex app 1.0.2 with the 1.1 preview as the Mac's
> server. Not seen yet: a phone. See [What was tested](#what-was-tested).

## What you need

- [Rex](https://www.superlogical.com/rex), on the computer that runs your Rex server. On Linux:
  `curl -fsSL https://pkgs.superlogical.com/rex/install.sh | sh`. Tested with Rex 1.0.1 and the
  1.1.0-preview.4 server. The Rex app lists the sessions with 1.1 (see [The Rex app](#the-rex-app)).
- The `boat` command, signed in: `curl -fsSL https://boat.dev/install | sh`, then `boat login`.
- The `onecli` command, signed in, with a vault: `curl -fsSL https://onecli.sh/cli/install | sh`, then
  `onecli login`. Tested with OneCLI 3.27. Mind the `/cli/`: the line without it installs OneCLI's
  self-hosted server, not the command.
- `jq`. The rest is on a Mac and on most Linux machines already: `bash`, `ssh`, `nc`, `openssl`, `perl`,
  `tar`, `gzip`. With `curl` there too, a new session starts up to half a second sooner.

## Install

```sh
git clone https://github.com/onecli/rex-sandbox && sh rex-sandbox/install.sh
```

No `sudo`. The installer:

- copies the program to `~/.local/share/rex-sandbox` and links `~/.local/bin/rex-sandbox`,
- puts the plugin beside Rex's config file, `~/.config/rex/init.lua`, and adds one line to that file. If
  you moved Rex's config with `REX_CONFIG` or `XDG_CONFIG_HOME`, the installer follows,
- adds one line at the top of `~/.ssh/config`: `Include ~/.config/rex-sandbox/ssh.d/*.conf`.

It then runs `rex-sandbox doctor`, which says what is missing. Run it again any time. To update, run
`git -C rex-sandbox pull && sh rex-sandbox/install.sh`: nothing is added twice, and a line of your own that
loads the plugin with options stays as it is.

`sh install.sh --uninstall` takes the files and the two lines out again. Every other byte of your ssh config
and your Rex config is left as it was, and so are your sessions.

## Use

In Rex, open the command palette (Shift+Cmd+P on a Mac) and type `sandbox`:

| Action | What it does |
|---|---|
| **Sandbox: New Session** | Asks for a name, makes the sandbox, connects it to your vault, opens it. With [your projects](#open-it-in-a-project) set it also asks which one, which agent and what to do |
| **Sandbox: Sessions…** | Your sessions with their state. Pick one to open it, put it to sleep or delete it |

Or from a shell:

```sh
rex-sandbox new api-fix          # make a session
rex-sandbox new api-fix --repo acme/api --agent claude --task "Fix the login redirect"   # in a project
rex-sandbox list                 # your sessions: awake, asleep, busy or gone
rex-sandbox wake api-fix         # wake it. Also mends a session that stopped connecting or lost its vault
rex-sandbox sleep api-fix        # stop it now. Its disk is kept
rex-sandbox delete api-fix --yes # end its vault access and delete the sandbox for good
ssh api-fix.rex-sandbox          # plain ssh works too
rex-sandbox doctor               # check the setup, and list leftovers
```

`new`, `list`, `wake` and `projects` take `--json`.

With Rex 1.1 and later a session is a session of your own Rex server, with the sandbox's name, and its tab
runs in the sandbox, so the `rex` command reaches it like any session of yours. With Rex 1.0 the session is
on the sandbox's Rex server, which is a Rex host with the session's name:
`rex -S api-fix ls`, `rex -S api-fix send -s api-fix 'make test'`.

The actions can be run from a script: `rex do sandbox_new name=api-fix` (also with `repo=`, `agent=` and
`task=`), and `rex do sandbox_sessions
name=api-fix` opens that session, waking it first, with no picker. For a list: `rex-sandbox list --json`.

### Open it in a project

Name your repositories and your agent once, in `~/.config/rex-sandbox/config`:

```
REPOS=acme/web,acme/api
AGENT=jcode
```

**Sandbox: New Session** then asks for the project, a name, the agent and a task. The session's tab clones the
repository, makes a branch with the session's name and starts the agent in it with your task. Leave the task
blank to tell the agent yourself. From a shell it is `--repo`, `--agent` (`jcode`, `claude` or `shell`) and
`--task`. `--repo` takes `owner/name`, or the name alone of a repository in `REPOS`.

- **The clone runs in the tab, once the session is there,** so you see it. When it fails, the tab says so, shows
  your task again and leaves you in a shell. Quit the agent and you are in a shell in the project.
- **Private repositories** are reached through your vault, so it needs a GitHub service that can read them.
- **Nothing is pushed.** The branch is in the sandbox only, until you or the agent push it.
- **The agent has to be there.** A Boat sandbox has `claude`. Install `jcode` in your
  [own setup](#your-own-setup): the tab waits for that script before it starts the agent.
- **Claude Code asks whether you trust a new folder.** For a repository named in `REPOS` the answer is given for
  you. For any other one it asks.
- **jcode** has no option to start with a first message, and asks how to begin on a new machine. The tab answers
  that and types your task. That reads jcode's screen, so a new jcode could change it: the task is then not
  typed, and jcode waits for you.
- **Images in jcode** are shown as images. jcode does not know yet that Rex can do that
  ([its issue](https://github.com/1jehuang/jcode/issues/3259)), so a sandbox sets `JCODE_MERMAID_PICKER_PROBE=1`,
  with which it asks. Put `export JCODE_MERMAID_PICKER_PROBE=0` in `~/.profile` there to have the coarse blocks.
- **What you copy in an agent** goes to your computer. The sandbox has a desktop with a clipboard of its own, and a
  program that takes it for yours would leave the copy there. So a Rex terminal in a sandbox sets `SSH_TTY`, as a
  terminal over ssh has it. In jcode, drag over the text: it is copied when you let go.
- **A picture you paste** with Cmd+V goes to the sandbox, and the agent has it as a picture, about a second and a half
  later. So does a file copied in Finder, up to 50 MB in all. Rex by itself says "Couldn't upload" there: it sends
  files only to the computer its server runs on. The plugin takes Cmd+V for this, on a Mac, and leaves everything
  else to Rex's own paste: text, terminals on your computer, and Cmd+V on another device. What you paste is kept a
  week in the sandbox, in `~/.cache/rex-sandbox/pasted`. `keys = { paste = false }` in `setup{}` leaves the key alone.
- **A repository that is already in your image** (`~/name`) is fetched and not cloned again. When another repository
  has that folder, yours goes to `~/owner-name`.
- The task goes to the sandbox through Boat and may be 8000 characters. Do not put a key in it.

### Where the work stands

`rex-sandbox stages on` sorts your sandboxes in the Rex app's sidebar by what they need, and says on each agent's tab
what it is up to. It is off until you turn it on, and needs Rex 1.1.

```
Sandboxes
  Board
🟠 NEEDS YOU
⛵ api-fix
  ❓ Which database should I use?
  ⏳ at work, 1 helper
⛵ billing
  ✅ #41 ready (guy pushed)
⚪ WAITING
⛵ login
  🕐 #38 CI running
```

| Heading | What is under it |
| --- | --- |
| 🟠 NEEDS YOU | An agent asks something or leaves you a choice (❓), CI failed or changes were asked (⚠️), a pull request is green and waits for nobody else (✅), an agent finished and has no pull request (👀) |
| 🔵 WORKING | An agent, or a helper it started, is at work (⏳) |
| ⚪ WAITING | CI runs, somebody else has it in review, or it is a draft (🕐) |
| 🟢 DONE | Its pull requests are merged or closed (🏁) |
| ⚫ NOT KNOWN | Nothing was started, or it slept before it was ever looked at |

- **A sandbox is where its most urgent tab is.** Each tab with an agent says its own.
- **The board**, in a row of its own, has the same as a table, with the pull requests of each. A number opens one in your
  browser, `r` looks again at once, and its last line says how old it is.
- **A tab that you named yourself keeps your name.** The sandboxes' own names never change.
- **`rex-sandbox stages off`** puts the order and the names of the tabs back, and takes the headings and the board away.
  `rex-sandbox stages` alone prints it all and changes nothing.
- **It wakes nothing.** A sandbox that sleeps stays where it was, as it was last seen. Looking does not keep one awake
  either: only a change of an agent's state is written to its terminal.
- **Which agents:** jcode, whose sessions are read in the sandbox, and Claude Code, which tells Rex itself. Of another
  agent only its pull request shows, unless it tells Rex too
  ([Program Status Protocol](https://www.superlogical.com/rex/docs/build/program-status)).
- **In review** is your pull request when somebody was asked to review it, and also when nobody was: a teammate pushed
  last, or reviewed it after the last push. Your next push takes it back, and an approval or a red check shows under
  NEEDS YOU as ever. Bots do not count.
- **Sent to review** is for when you ask for a review in a chat, which GitHub does not see. The board has a button under
  each pull request that is ready: click it, or press `s` and its number, or run `rex-sandbox sent 5`. It is a note on
  your computer, nothing is sent. The pull request waits until it is answered, CI fails or somebody pushes. **Undo**, or
  `rex-sandbox sent 5 --undo`, takes the note back.
- **Pull requests** are those of the branches checked out in the sandbox, asked with the `gh` command on your computer.
  A sandbox whose name begins with `pr-` and a number, as `pr-2033-actions-bump`, also shows that pull request.
- **Has conflicts** is one that cannot be merged with its base as it is, also when its CI is green.
  Without `gh`, or for a repository it cannot read, there are none.
- A question is found by how an answer ends: a last line with a question mark, or options that are handed to you ("your
  choice", "if you say a"). One that is put another way is shown as finished.

The tabs helper looks every 20 seconds. The rules are in `bin/stages.jq`.

### The Rex app

**With a Rex server of 1.1 or later**, the session is one of the Rex server on your computer, named after
the sandbox, and the Rex app lists it in its sidebar with your other sessions. **New Session** and **Open**
take the app to it. Its tab runs in the sandbox, on the sandbox's own Rex server, so the programs in it go
on while your computer sleeps or is off, and the tab comes back when your Rex reaches the sandbox again.

**Every terminal in that session runs in the sandbox**, also one from the app's **+** or New Tab, a split,
or the `rex` command. Rex itself would run such a tab on your computer: a tab runs where its maker says,
and the Rex app 1.0.2 says nothing. A small helper (`rex-sandbox tabs`, which the plugin starts when Rex
loads its config) sees each new terminal of a sandbox's session and puts one on the sandbox in its place,
half a second later in our tests. When the sandbox is asleep, the tab says so, wakes it, and gives way to
a terminal in the sandbox, about 2 seconds after a short sleep. The helper runs only while your Rex server
has a sandbox's session, and ends a minute or two after the last one. A session is a sandbox's while it
carries the sandbox's name, with or without the mark before it: renamed, its new tabs stay on your computer.

**A sandbox's session has a mark before its name**, `⛵ api-fix` for one on Boat, so you tell it from a
session on your computer at a glance. Only the Rex session carries it: the sandbox, its host and every
`rex-sandbox` command use the plain name. `ICON=` in the config file, or `REX_SANDBOX_ICON=`, leaves it out.
Any other value is a mark of your own, such as `ICON=[boat]`. A session keeps the mark it was made with, and is
still found by its sandbox's name after you change the setting.

**New Session** takes the app to the new session at once, before the sandbox exists. Its first tab, titled
"Starting api-fix", draws a scene in small pixels: Rex's dinosaur under a dusk sky in Rex's colors, the OneCLI vault of
[onecli.sh](https://onecli.sh) and the sandbox on its cloud, with the steps and their times beside it. Each step moves one thing. The
sandbox is built row by row, Rex and OneCLI drop into it, the vault's door opens on its keys (they stay
inside) while a pipe carries sealed calls to the sandbox, and the dinosaur runs over to it. Then the
sandbox's screen grows into its prompt, and the tab gives way to the sandbox's own tab, which opened
behind it: 5 to 12 seconds in our tests. On a narrow screen, such as a phone, the scene stands above the
words, and in a very small tab only the words show. The scene takes about a quarter of one core while it draws, and needs `perl`, which a Mac has.
The scene is drawn with the sextant characters (six small pixels to a cell), which a terminal has to draw
itself: `REX_SANDBOX_LOADER=blocks` draws it coarser, with half blocks that every terminal has, and
`REX_SANDBOX_LOADER=plain` shows the steps as lines instead.

Ctrl-C in that tab, or closing it, stops the making and removes what was made so far. When something fails,
the bolts lock again, the tab is renamed "Failed: api-fix", and it says what failed and what was removed.
Enter then tries again with the same name and options, and Q or Ctrl-C closes the session. When Boat's reason
names its billing page, B opens it in your browser. Nothing is tried again by itself, and after ten minutes
with no key the session closes. The making runs in a process of its own, so closing the tab cannot
cut the removal short.

Rex 1.1 is a preview today (1.1.0-preview.4, 23 December 2026), and the Rex app 1.0.2 brings a 1.0.1
server. rex-sandbox finds out by itself which Rex it talks to, and needs a `rex` command of the same kind as
the server: a 1.0 `rex` drops the tab's host from the server's answers. `REX_SANDBOX_TABS=sandbox` keeps
the 1.0 way on any Rex.

**With Rex 1.0** the app does not show the session. It lives on the sandbox's Rex server, the app shows only
the remote hosts you added inside the app, and the plugin adds the sandbox to Rex's host list from the
command line, which the app does not read (Rex's docs: "`rex hosts` today is CLI-only"). The plugin's last
step, asking the app to connect, is skipped by the app, and its log says so:
`Skipped client.host.connect … it isn't available here`. Add the session in the app once: **Add Remote
Host…** in the palette, with the address `ssh://api-fix.rex-sandbox/run/user/1000/rex/server.sock` (your
session's name in place of `api-fix`).

Inside a session nothing is special. The vault is already connected:

```sh
curl https://api.github.com/user     # answered with the GitHub key in your vault, which the sandbox never sees
onecli status                        # the session this sandbox holds
```

### The board and the manager

With many sandboxes at work, two things keep you from walking through them one by one. Both are off until you turn
them on.

```sh
rex-sandbox stages on      # the board: every sandbox by where its work stands, the ones that need you first
rex-sandbox manager on     # the manager: an agent in a tab of yours that keeps the work moving
```

The manager's tab has your instructions above and the agent below. The instructions are one file of plain words,
`~/.config/rex-sandbox/manager/instructions.md`. Press `e` in the upper pane to change them, and the manager reads
them at once. It begins with an example:

```
Keep everything moving so I don't have to chase it.

- If CI fails on a pull request, tell the agent that works on it to look into it and fix it.
- If an agent stopped and its work is not finished, tell it to go on.
```

The manager is not asked anything on a timer. After each look at the sandboxes, plain code compares the board with
what the manager was last told, and it is told only what is news: an agent asks, CI turned red, an agent stopped with
its work open, a pull request was merged. No change costs nothing.

It acts with two commands, which you can use yourself:

```sh
rex-sandbox tell api "CI is red on #5: the test of names fails. Fix it."   # typed to that sandbox's agent, and sent
rex-sandbox look api                                                       # the last screen of that agent
```

- An agent at work is left alone, and a sandbox that sleeps is not woken.
- `tell` refuses to ask an agent to merge, release, delete or force-push, and refuses a fourth time about the same
  thing. This guards against mistakes. It is not a wall: the manager runs on this computer, as you.
- Every `tell` is written to `manager/log.jsonl`, and `rex-sandbox manager` shows the last ones.
- `rex-sandbox manager on --dry` opens nothing and sends nothing. What the manager would be told is written to
  `manager/outbox`, to see how often that is before you let it act.
- A tab of the manager that you closed is opened again within a minute, with a new agent that is told where things
  stand. `rex-sandbox manager off` is what stops it.
- After a restart of the computer or of Rex, the board, your instructions and the manager start again in their tabs,
  and the manager goes on in the conversation that it had (with jcode or Claude Code. Another agent begins anew).
- Its tab is beside the board, in the session **Sandboxes**. `stages off` closes the board alone, not the manager.

## Sleeping and waking

A small watcher runs inside each sandbox. It looks every 20 seconds.

- **Busy.** A terminal had input or output in the last 20 seconds, an agent is at work, or the programs in your Rex
  session used more than 5% of a CPU. The sandbox stays on.
- **Idle for 15 minutes.** The sandbox stops. Your files and your Rex session are kept, and the vault session for half an hour.
  Typing, output and a busy CPU count as work, in any of its terminals. An agent that waits for you, or a shell that is
  only open, does not. jcode is judged by its own records and not by its screen, which it redraws every few seconds
  whether it works or waits. It is at work while a turn runs (the model answers, or a tool runs), while it waits for a
  job of its own that wakes it at the end, such as a watch on a build, and in the half hour before a wake it has set
  itself. A turn and a job count for up to 30 minutes after the last sign of life. Two more things keep it awake
  (`sandbox/activity.sh`):
  - **A command that says nothing**, such as tests that wait for a server: up to 30 minutes after its last output.
  - **Somebody who uses a demo's link** (`boat host <port> --localhost`): 10 minutes after each visit. A page left open
    that only asks for news in the background counts for half an hour.
- **Closed for 10 minutes.** You closed the Rex session (its last tab). The watcher ends the vault session,
  then stops the sandbox. If you wake it later it gets a new vault session and a new Rex session. With Rex
  1.1 the 10 minutes start a minute after you close it in the app, because Rex keeps a closed session 60
  seconds for its undo.

Closing a session never deletes its sandbox. **Sandbox: Sessions…** lists your sandboxes, not your open
Rex sessions, so a closed one stays there with its files, awake until the watcher stops it and asleep after.
Pick it there to open it again, or to delete it for good.

**How a sandbox comes back depends on how long it slept.** That is Boat's doing, and these are the times
we saw, not a promise of Boat's. Woken within a few minutes (4, 6 and 8 minutes in our tests), it is the
same machine as before: `wake` takes about 2 seconds and programs carry on where they stopped. After half
an hour and more (31, 32, 37 and 70 minutes) Boat brought it back on another machine, one that was already
running, and gave it your disk: `wake` took 9 to 18 seconds, nearly all of it Boat's. Around 12 to 13
minutes we saw both: three times another machine, once the same one. On another machine your files, the
vault session and the Rex session with its name are there. Programs that were running are not, and `/tmp`
is empty. A sandbox that fell asleep by itself and that you come back to an hour later comes back this
second way.

A connection never wakes a sandbox by accident: ssh to a sleeping session is refused in a quarter of a second
with `api-fix is asleep`. Only `wake`, the palette's **Open** and Enter in a sleeping tab wake it.

**When it is asleep, the tab says so.** With Rex 1.1 a sleeping session stays in your sidebar. The Rex app shows its
tabs as failed, because their host cannot be reached. Within seconds of the stop, however it was stopped, a note that says `api-fix is asleep` takes the place of each terminal, in the same tab. Press Enter: the
note shows the steps while they happen (Boat starts the sandbox, the vault connects, Rex reconnects your
terminals), and then your terminal is there again. The steps show in every tab of the sandbox, also when you
wake it from the palette or a shell. The note keeps the icon of the agent that
was open, and the session's name has a 💤 for as long as it sleeps. It is a pane on your computer. Close it and the terminal gets a new
tab once the sandbox is awake. The helper `rex-sandbox tabs` opens it, after asking the provider, so it does not
show when only your own network is down. The app's **Retry** button does not wake a sandbox.

**Back to where you were.** After a short sleep every program is still open. After a long one the sandbox is on
another machine and its programs are gone, so each terminal is brought back by what was noted while it was awake
(`sandbox/remember.sh`, every 20 seconds, kept in the sandbox only):

- Every terminal is in the folder it was in.
- Coding agents open their conversation again, in whichever tab, also when you started them by hand: Claude Code,
  jcode and Codex the very one that was open, OpenCode, Pi and Cursor the newest one of that folder. They keep how
  they were started (the model, the permission or approval mode). They wait for you and do not go on by themselves.
  An agent you had quit stays quit.
- Another program, such as a development server, is named and not started again, unless you list it. In its folder:
  `bash ~/.config/rex-sandbox/remember.sh keep ./demo.sh`. The list belongs to the sandbox, each line has a folder and a
  command, and they start side by side with a log each. `kept` shows the list with the logs, and
  `drop` takes the lines of the folder off it. Give each its own port.
- What was on the screen of a plain shell, and `/tmp`, are gone.

A sandbox made with an older version gets this at its next wake, so it works from the sleep after that.

Clicking a tab of a sleeping sandbox does not wake it. In our tests
the tab was back and took typing 2.4 seconds after the wake started, with a program in it still counting.
`wake` also opens a new tab in the session when you closed its last one.

`wake` also mends the vault access. A vault session can end from the OneCLI side: it runs out, you end it in your
account, or the key that started it is revoked or runs out. The session's shells then lose the web
altogether, because their traffic goes through the vault. `rex-sandbox wake api-fix` (or **Open**) notices
and gives the sandbox a new vault session, in about 3 seconds. A new shell has it at once. A program that ran on has
the old one, so start it again.

**A vault session ends by itself**, so a sandbox that you forgot has no access to your services:

| The sandbox | Its vault session |
|---|---|
| awake | ends in 8 hours (`VAULT_HOURS`). Your computer moves that on while the sandbox is awake, so a job can take longer |
| asleep | ends in half an hour. A wake within it goes on with the same one, a later wake starts a new one |
| closed, or deleted | ended with it |

Only your computer can move the end, not the sandbox. When your computer is off or asleep for longer than `VAULT_HOURS`
while an agent works, the agent loses the web. Set more hours for such a job. The same holds when the session's tab does
not live on your computer's Rex (Rex before 1.1, or `TABS=sandbox`): nothing moves the end there but a `wake`.

If the watcher itself dies, Boat stops the sandbox 30 minutes later. While you work the watcher keeps
pushing that timer forward.

## Settings

Set them in the plugin, as flags, as `REX_SANDBOX_*` variables, or as `KEY=value` lines in
`~/.config/rex-sandbox/config`. A flag wins over a variable, a variable over the file. Variables given to
`new` also hold in New Session's tab, which the Rex server starts.

When your OneCLI account has more than one vault, set `vault` (a vault's name, slug or id). Without it `new`
stops after 1 to 3 seconds and lists your vaults.

The plugin's options reach the palette's actions only. A `rex-sandbox` command typed in a shell reads its
flags, the variables and the config file, so a vault you want everywhere belongs in the config file:
`VAULT=work`. After you change the plugin line, run `rex config reload`: Rex does not read its config again
by itself.

```lua
require("rex_sandbox").setup{
  vault = "work",              -- the OneCLI vault. Default: your default vault
  services = "github,linear",  -- which of its services a session may use. Default: all
  idle_minutes = 30,           -- sleep after this long with nothing happening. Default: 15
  size = "default",            -- the sandbox size at Boat: small, default or large. Default: small
  keys = { new = "cmd+shift+n", sessions = "cmd+shift+b" },
}
```

| Plugin option | Flag | Config file | Default |
|---|---|---|---|
| `vault` | `--vault` | `VAULT` | your default vault |
| `services` | `--services` | `SERVICES` | `all` |
| `idle_minutes` | `--idle` | `IDLE_MINUTES` | `15` |
| | | `CLOSE_MINUTES` | `10` |
| | | `VAULT_HOURS` | `8`: how long a vault session lives when your computer does not move its end (1 to 2160) |
| `size` | `--size` | `SIZE` | `small` |
| `image` | `--image` | `IMAGE` | a plain sandbox |
| `custom` | `--custom` | `CUSTOM` | `~/.config/rex-sandbox/custom.sh` when it exists |
| | `--repo` | `REPOS` (the ones to choose from) | none: a plain sandbox |
| | `--agent` | `AGENT` | `shell`. `AGENT` counts only with a repository or a task |
| | `--task` | | none |
| | | `BOAT_ENVIRONMENT` | `rex-sandbox`, made for you |
| | | `KIND` | `claude` (the agent OneCLI sets the session up for) |
| | | `TABS` | `auto`: the tab on your computer's Rex when it is 1.1 or later. `sandbox`: the 1.0 way |
| | | `ICON` | the mark before a session's name in the Rex app. Boat's is `⛵`. `ICON=` for none |
| | | `LOADER` | `door`: New Session's tab draws the scene. `blocks`: the scene in coarser pixels, for a terminal without sextant characters. `plain`: the steps as lines |
| `cli` | | | `rex-sandbox` |
| `label`, `category`, `keys` | | | how the actions are named, grouped and bound |

## Your own setup

Put a script at `~/.config/rex-sandbox/custom.sh` and it runs in every new sandbox, as the sandbox's user
(`sudo` works). It runs beside the rest of the setup, so the session does not wait for it.
[`examples/custom.sh`](examples/custom.sh) installs a coding agent: the session was ready after 4.5 seconds
and the agent 5 to 6 seconds after that.

Never put a key in that script. It travels through your sandbox provider. Keys belong in the vault. The
script may be 64 KB at the most, because it travels inside one command. Let it download what is larger.

A plain Boat sandbox already has `git`, `gh`, `node`, `pnpm`, `python3`, `uv`, `docker`, `claude`, `codex`
and `opencode`.

For a heavy setup (a large repository with its packages installed), save an image once and start from it:

```sh
boat new --environment rex-sandbox --name my-base   # a plain sandbox. Clone and install what you need in it
boat snapshot <its-id> my-base                      # save it
```

Then set `image = "my-base"`. Make the base in the `rex-sandbox` environment, as above (your first session
makes that environment). An image saved from a `boat new --no-env` sandbox does not work: sandboxes started
from it get no Boat sign-in and could never stop themselves, so `new` refuses and says so. And an image saved
from a sandbox of your default environment would carry your own logins into every session.

An image makes a session slower to start: 17 seconds in a test with an almost empty image, and 19 to 22
seconds in an earlier test with 1.1 GB of packages. That still beat the 25 to 42 seconds of cloning and
installing each time. For a light setup, use `custom.sh` and no image.

## How it works

```mermaid
sequenceDiagram
    participant You as Your computer
    participant Boat
    participant SB as The sandbox
    participant Vault as OneCLI
    You->>Boat: make a sandbox
    You->>Vault: start a session (beside the create, so it costs no time)
    You->>SB: the first command, sent the moment the sandbox has an id: your SSH key and the setup script
    SB->>You: its SSH host key and a one-time key
    SB->>SB: install Rex and OneCLI (about 1 second, side by side)
    You->>SB: the session token, encrypted to that one-time key
    SB->>Vault: connect
    You->>SB: Rex connects over ssh (with Rex 1.1: your Rex, for the session's tab)
```

- **One sandbox, one Rex session, one vault session.** They are made together and deleted together. When
  any step of `new` fails, or it is interrupted, what it made so far is removed again.
- **The token never passes through the provider in the clear.** Commands sent through Boat can be kept in
  Boat's history, so the sandbox makes a one-time RSA key, and only the token encrypted to it is sent. The
  key is deleted right after.
- **The sandbox holds none of your Boat account.** Sandboxes start from a Boat environment named
  `rex-sandbox`, which the first `new` makes (`boat env set rex-sandbox --safe-for-third-parties false
  --github false --secrets false --agents-credentials false --boat-credentials true`). It passes no GitHub
  access, no secrets and no agent logins. It passes one thing: Boat's own sign-in for that sandbox. We tried
  that sign-in from inside a session: it listed its own sandbox only, could extend and stop it, and was
  refused when it tried to read, run a command in, stop or delete another sandbox, make a sandbox, make an
  API key or make an environment. The watcher needs it to stop the sandbox. When Boat no longer knows the
  environment, as after a switch to another Boat account or organization, `new` makes it again there and says so. To use
  an environment of your own instead, set `BOAT_ENVIRONMENT`. That one is never made for you.
- **ssh checks the host key.** Each sandbox's host key is read through Boat's API, not on first connect, and
  ssh is strict about it. When a sandbox comes back at a new address after a long sleep, the address and key
  are looked up again.
- **Rex is told where the sandbox's Rex server listens.** The session is added to your Rex hosts as
  `ssh://api-fix.rex-sandbox/run/user/1000/rex/server.sock`, the path read from the sandbox. With the
  plain `ssh://api-fix.rex-sandbox`, Rex first asks the sandbox for that path over an ssh connection of its
  own and then opens a second one. From a Mac a third of a second away that first connection took 10.9
  seconds, and the `rex` command gives up after 10. With the path it is one connection: 4 seconds now.
- **With Rex 1.1 the session is yours and its tab is the sandbox's.** After the vault is connected, `new`
  makes a session on your Rex server whose one tab runs on that host (`session.create` with a `host` on the
  tab), so the tab's first shell has the vault. Your Rex server reaches a host the first time a tab asks for
  it, and keeps that ssh connection open: 2.4 to 6.1 seconds in our tests, the longest from a sandbox 296
  ms away, where a plain `ssh … true` took 3 seconds. Until then the server answers "the host has not been
  reached", and `new` asks again for up to 15 seconds. In the sandbox the tab is a block of a session named
  `api-fix (remote)`, with no window, and the sandbox has no session of its own. The watcher counts blocks,
  not windows, so that tab keeps the session open.
- **New terminals of the session are moved to the sandbox.** `rex-sandbox tabs` runs
  [`bin/rex-sandbox-tabs.lua`](bin/rex-sandbox-tabs.lua) with `rex do --all`, one per Rex server (a lock
  that perl holds for as long as it runs), and its log is `~/.config/rex-sandbox/tabs.log`. On each
  `block_created` of a terminal with no host, in a session labelled with the name of a rex-sandbox host, it
  asks the provider whether the sandbox is awake (`rex-sandbox state`, about 300 ms), opens a terminal on
  the host beside the new one (`session.new_split`) and closes the new one. It never asks a host that may be
  asleep: such a call holds the whole session up, and the server makes the terminal anyway when the host
  comes back. A sleeping sandbox gets a terminal on your computer that runs `rex-sandbox wake <name> --here`
  instead. New Session's own tab is labelled "Starting <name>" and the waking one "Waking <name>", and
  both stay.
- **Small packets are sent at once, on both sides.** A terminal sends a few bytes at a time. Left as they
  come, your computer and the sandbox each hold such a packet back until the one before it is answered,
  so a key typed while the last one is still on its way comes back a round trip late, and ssh's sign-in
  waits at several of its steps. On your computer ssh's bytes are therefore carried by a small relay
  ([`bin/rex-sandbox-relay`](bin/rex-sandbox-relay), where `nc` was, and `nc` still when there is no
  `perl`). In the sandbox the setup turns the same switch on for sshd (`NoDelay=yes` on `ssh.socket`), and
  lets a connection keep its sending speed across a quiet moment (`net.ipv4.tcp_slow_start_after_idle = 0`,
  in `/etc/sysctl.d/90-rex-sandbox.conf`). These are the two system settings it changes. A long sleep can
  undo both, because the sandbox comes back on a machine that was started before it had this disk, so
  every `wake` puts them into effect again, once per start of the machine. After four such wakes, a typed
  key came back after one round trip again (264 to 315 ms to Tokyo, 67 to 71 ms to Europe), where it took
  about 400 and up to 570 with the settings lost. To a sandbox 285 ms away, a typed key came back after
  285 ms where it took up to 530, the sign-in took 2.7 seconds where it took 3.7, and a screen drawn after a
  pause arrived in under 0.4 seconds where it took 0.6.
- **What is on your computer:** `~/.config/rex-sandbox`, with one small file per session, an SSH key used
  for sandboxes only, and the ssh entries. No token is stored there.

## Good to know

- **Boat keeps a stopped sandbox for 14 days.** Wake a session within that time or save what matters.
- **Do not power the sandbox off from inside** (`sudo poweroff`). Boat does not notice and keeps it listed as
  running. Use `rex-sandbox sleep`.
- **A stop takes 6 to 30 seconds at Boat, and connecting to the sandbox meanwhile slows it down.** Most
  took 6 to 10 seconds. The slow ones (20 and 30 seconds) were the first stop of a new sandbox. With
  something knocking on a stopping sandbox's ssh port every few seconds, the stop took 2 to 5 minutes in our
  tests. That is why rex-sandbox never lets a connection through to a sandbox Boat does not call awake.
- **Where sandboxes run is Boat's choice.** `boat new` has no region setting. In our tests sandboxes landed
  in Tokyo and in Europe (France, the Netherlands, Poland, Germany, Lithuania). From our test computer
  the ones in Tokyo were a third of a second away for every round trip, the ones in Europe 65 to 85 ms.
  Every step of a connection is a round trip, so the distance decides most of what you feel: opening an ssh
  connection took 2.5 to 3 seconds to Tokyo and 0.7 to Amsterdam, Rex connecting to a session 3.5 to 4.2
  seconds and 1 second, and so did every `rex -S api-fix …` command typed in a shell, because each one
  opens a connection of its own. A typed key comes back after one round trip. On the day we measured, the
  size seemed to decide the place: of some fifty `small` sandboxes about five in six landed in Tokyo, 4 of
  4 `large` ones in Europe, and of 5 `default` ones 2 in Tokyo and 3 in Europe. Boat promises none of this.
- **Calls through the vault go by OneCLI's gateway, in Virginia.** So the place counts there too. From a
  sandbox in Tokyo one small request through the vault took 0.97 to 0.99 seconds, where the same request
  direct took 0.05, and a 4.6 MB download 2.4 to 2.6 seconds, where direct took 0.05. From a sandbox in
  Europe: 0.46 to 0.49 seconds against 0.06, and 1.2 to 1.4 seconds against 0.1. The setup itself fetches
  OneCLI and Rex before the vault is connected, so it does not pay this.
- **`boat` inside a session.** A session's shell sends its web traffic through the vault, and the `boat`
  command does not accept that. Inside a session, run it as `env -u HTTPS_PROXY -u https_proxy boat …`.
  The sign-in it uses there reaches only that one sandbox.
- **A narrow Boat key.** `boat login` with your account is the simple way. If you would rather give this
  computer a Boat API key that can do less, it needs these actions: `sandbox.create`, `sandbox.delete`,
  `sandbox.read`, `sandbox.update`, `sandbox.stop`, `sandbox.resume`, `exec`, `file.read`, `file.write`,
  `ssh`, `account.read`. Boat's `full-sandbox` preset is not enough (it cannot create or resume). Such a key
  cannot make the `rex-sandbox` environment, so make one yourself, set it up as in
  [How it works](#how-it-works), and name it in `BOAT_ENVIRONMENT`.
- **Leftovers.** `rex-sandbox doctor` lists sandboxes of yours and vault sessions that carry a `rex-sandbox-` name
  but belong to no session on this computer, with the command that removes each. They can come from another
  computer of yours, so it never removes them by itself.
- **With your computer off.** The plugin runs where your Rex server runs. Install it on a machine that is
  always on, connect your phone to that machine's Rex, and sessions work with your laptop closed. Do not use
  a Boat sandbox as that machine: in our test a Boat sandbox could not reach another sandbox on the same
  Boat machine.

## What was tested

Run live on 25 and 26 December 2026, against Boat and OneCLI, with Rex 1.0.1 and OneCLI 3.27. The OneCLI
side was run on a new account, and on a new vault of an account in production.

- **From nothing, by this README alone** (26 December): a blank Ubuntu machine got Rex, `boat` and `onecli`
  by the lines under [What you need](#what-you-need), a clone of this repository and `install.sh`. Then
  `new` (7 seconds), the two commands of [Use](#use) inside the session, a command typed into the session's
  terminal through Rex and read back from its screen, `sleep`, `wake` with a program still counting where
  it had stopped, a session left alone with `--idle 5` asleep 5 and a half minutes after it was made, the
  plugin's options, a custom script, an update, and an uninstall with Rex running. What that run stumbled
  on is fixed above: the install lines, `delete --yes`, `rex config reload`, and where plugin options reach.
- **From a Mac's shell** (macOS 26, its own bash 3.2, 26 December), with the state in a scratch folder and
  no Rex: the first `new`, which made the Boat environment (9.5 seconds), two more (6 seconds), ssh, `sleep`,
  `wake` (3.5 seconds) and `delete`.
- **Installed on a Mac, with the Rex app running** (26 December): the installer on the real home folder
  (the ssh config kept every byte below the new first line), then the Mac's own Rex server, which the app
  starts with a short `PATH`, ran the actions: `sandbox_new` in 6.3 seconds, opening a sleeping session by
  name in 4.1, and the list. `ssh api-fix.rex-sandbox` worked through the Include line. The Mac's
  `rex` command connected to a new session at the first try (5.5 seconds), typed a command into its
  terminal and read the answer from its screen, with a call through the vault in it (200). After a sleep
  and a wake a counting loop in that terminal carried on.
- **As the Rex app would run it** (26 December). The app could not be driven from outside, so its part was
  run by hand with the app's own environment, read from the running app: a `PATH` of
  `/usr/bin:/bin:/usr/sbin:/sbin` and nothing from a shell. The app is not in Apple's app sandbox. `new`
  (6.2 seconds), ssh and Rex's connection at once and again 70 seconds later, when the connection first
  asks Boat where the sandbox is (5.6 seconds). A session made with `--idle 5` was asleep 5 minutes after
  its last terminal output, ssh to it was refused in 0.4 seconds, **Open** woke it in 4.2, and Rex connected
  again.
- **Made faster, each step measured before and after** (26 December, from a Mac 280 ms away from Tokyo).
  The version before and the version after took turns: `new` four times each (4.4 to 7.9 seconds before,
  3.0 to 4.6 after) with Rex's first connection and an ssh sign-in after each, `wake` after a short sleep
  three times each (3.1 to 3.8 seconds before, 1.8 to 2.3 after), twelve typed keys through a tunnel opened
  the way Rex opens one, typing while 160 KB a second went each way, and a screen drawn after a pause. The
  relay carried 10 MB up, down and both ways at once, whole, and 30 MB each way as fast as `nc` did. Then
  the version installed on the Mac ran a session's life again: `new` from a shell and through the Rex
  server's action (4.1 seconds each), Rex's first connection, ssh, a command typed into the session's
  terminal with a call through the vault in it (200, and 401 direct), `sleep`, ssh refused, `wake` (2.2
  seconds), **Open** on a sleeping session through the Rex server (1.7 seconds), a session made with
  `--idle 1` asleep 87 seconds after it was made, and `delete`, with nothing left behind. A `new` with a
  wrong size, a wrong vault, stopped right after the sandbox had an id, stopped while the vault was
  connecting, and with a setup that fails: each removed what it had made. A custom setup of 62 KB arrived
  whole and ran, and one of 80 KB was refused before anything was made. A second round the same day kept
  three smaller things: the sandbox's two scripts travel without their comment lines (the first command is
  6.7 KB where it was 8.9), the setup does its system work in one root shell, and the sandbox's own call to
  Boat no longer looks for an update of `boat` first (it answered after 0.3 seconds where it took 1.2).
  Taking turns five times, `new` was no slower for them and perhaps a little faster: in Tokyo 3.7 to 5.2
  seconds with them and 3.9 to 7.2 without. Then Rex's sessions were looked at while the vault connects,
  not after it: the last step of a new session, from the vault connected to the Rex session made, took 62
  to 76 ms in three sessions, where it took 134 to 563 in six without. A `wake` that gives a sandbox a new
  vault session kept its Rex session, and replaced one whose last tab was closed, whose new shell reached
  the vault (200).
- `new`, `list`, `wake`, `sleep`, `delete`, `doctor`, the installer (twice in a row) and plain ssh.
- The installer and the uninstaller against pretend home folders ([`test/install.sh`](test/install.sh)), on
  macOS 26, Ubuntu, Debian and Alpine, on 26 December: both files come back byte for byte, also when a last
  line has no line end. The Rex of a Mac loaded the plugin from each place the installer can put it.
- The relay against a service on the same computer ([`test/relay.sh`](test/relay.sh)), on macOS 26: 3 MB
  there and back, keys one by one, each side closing first, and two wrong addresses.
- The first command, built with a pretend `boat` ([`test/pack.sh`](test/pack.sh)): the two scripts as they
  are sent still parse and keep every line that is not a comment and every here-document whole, a custom
  setup arrives untouched, and the command stays under 7500 characters. Six copies broken on purpose were
  each caught.
- A call from inside a sandbox: 401 direct, 200 through the vault, with the vault's key added on the way.
  A host that is not in the vault: 200 through the vault.
- Going idle and stopping, waking with the session intact, a busy terminal and a busy CPU keeping it awake.
- Closing the Rex session: the vault session ended, and a wake brought a new one.
- A vault session ended from the OneCLI account, and one disconnected by hand inside: a wake brought a new
  one, and a wake of a healthy session did not.
- The watcher stopped by hand: Boat's own timer stopped the sandbox.
- A `new` that fails (no vault named in an account with two, a wrong vault, a wrong service, a sandbox with
  no Boat sign-in), a `new` stopped by Rex's own time limit at seven different moments, and a `new` killed
  outright at three: each removed its sandbox and its vault session, and nothing was left behind.
- A changed host key: ssh refused, `wake` repaired it. A wrong recorded address: the next ssh corrected it.
- A sandbox deleted behind the tool's back: `list` says gone, `delete` cleans up.
- A session from a saved image, and a custom setup script.
- The plugin's actions through the Rex server, and the session picker with scripted answers
  ([`test/smoke.lua`](test/smoke.lua)): open, sleep, delete, and cancelling at each question.

In the Rex app (27 December, app 1.0.1): **Sandbox: New Session** from the palette made a session, twice,
and the app showed neither (see [The Rex app](#the-rex-app)).

**With Rex 1.1** (27 December, from a Mac): the 1.1.0-preview.4 server and its `rex` command ran from a
scratch folder, on a socket of their own, beside the Mac's own Rex, which was left as it was. The sandboxes
kept Rex 1.0.1 as their own server, and that was enough for them.

- `new` made the session on that server, with its tab in the sandbox: a call through the vault in the tab
  answered 200, and 401 direct. `new` took 4.6 to 11.4 seconds over five runs. The tab took 2.4 to 6.1
  seconds of that in the four runs where it was timed. In the sandbox there was no session of its own, and
  the watcher counted the tab's session.
- The server stopped and started again, as when your computer is off and comes back: a program counting in
  the tab went on the whole time, and the tab was back 4 to 6 seconds after the start.
- `sleep` until Boat called it asleep, then `wake`: 1.2 to 2.3 seconds, and the tab took typing 2.4 to 2.8
  seconds after the wake started, with the counting program still there.
- `wake` with the tab there: 0.8 seconds, nothing added. With its last tab closed: a new tab in the same
  session, 1.3 seconds.
- `delete`: the session closed, and the host gone from both servers' lists.
- The plugin's **New Session** through that server, with [`test/smoke.lua`](test/smoke.lua): it told the
  app `session.select` with the new session.
- Again on the Mac's Rex 1.0.1, the 1.0 way with this code: `new` in 4.0 seconds, a session on the
  sandbox's server, `wake`, `delete`.
- **New Session's progress tab** (27 December, on a 1.1 server of its own): `new` answered with the session
  in 0.1 to 0.5 seconds, and its tab showed the steps. Made: the tab gave way to the sandbox's tab at 10.7
  and 11.9 seconds. A vault that does not exist: the tab said so 2 seconds in, the sandbox was deleted, and
  Enter closed the session. Ctrl-C a second into the making, and the session closed a second into it: each
  time Boat, OneCLI, the Rex server and this computer held nothing of it afterwards. (Before the making ran
  in a process of its own, closing the session left the sandbox and its vault session behind.)
- **The vault door** in that tab (27 December, the same server, a 142 by 47 tab as in the app): made in 7.0
  seconds, the four bolts drawn back as the steps ended, the door open on the sandbox's prompt, and the
  sandbox's tab, opened behind the door, in front with the door's tab gone. A vault that does not exist: the
  bolts locked again 1.3 seconds in, with the reason, "sandbox … deleted" and Enter to close. Ctrl-C 3
  seconds in: "Stopped.", the sandbox deleted and the vault session ended. Ctrl-C after the last step (the
  door already open): the session stayed, made. The tab closed 2.5 seconds in, and the whole session closed
  4 seconds in: within a second nothing of it was left at Boat, OneCLI, the Rex server or this computer.
  `REX_SANDBOX_LOADER=plain`, given as a variable only, reached the tab and showed the lines. Also seen,
  with a stand-in for the making: a phone's 46 by 44 and an 80 by 24 tab. The door used 2.8 seconds of CPU
  in 12 seconds, 12 MB of memory, and wrote 88 KB a second to the tab. The scene that replaced the door
  (28 December, a Mac, Rex server 1.1.0-preview.4): a session made live in 4.8 seconds with the four steps
  and their times, "is ready", and the sandbox's tab left in the session. A vault that does not exist: the
  cross on the second step, OneCLI's reason, "sandbox … deleted" and "Nothing was left behind". In both the
  app was on another session, so the tab stayed 80 by 24 and showed the words alone. A Rex terminal made at
  142 by 47 held the scene as 47 rows of 142 cells, each sextant one cell wide. Not seen yet: the scene as the
  Rex app draws it. It was looked at only in a terminal of our own (142 by 47, a phone's 46 by 44, a failure,
  `blocks`, and a tab growing from 80 by 24 in the middle of a run), where it writes about 175 KB a second.
- **New terminals in a sandbox's session** (27 December, the same server, terminals made through the API
  with no host, as the app's New Tab makes them): a new tab and a split were on the sandbox 0.5 to 0.7
  seconds after they were made (0.2 seconds before the provider was asked first), in the same window and
  place, and `hostname` there answered the sandbox's name. A session that is not a sandbox's kept its tab on
  this computer. A sleeping sandbox: the tab said it was waking it at 0.4 seconds, the sandbox's terminal
  was there at 1.8 and the waking tab gone at 2.2. New Session with the helper running: its tab stayed until
  the sandbox was made. Three starts in a row ran one helper. A config reload started it, a second reload
  added none, and a restart of the server ended it and started it again. It used 0.03 seconds of CPU and
  33 MB of memory while it waited, and ended 80 seconds after the last sandbox's session was deleted.
  Before the provider was asked first, a sleeping sandbox held the session
  up for 3 to 60 seconds and left a tab on this computer, and the server added the sandbox's terminal a
  minute later anyway.

**In the Rex app with a 1.1 server** (27 December): the Mac's own Rex server was switched to the
1.1.0-preview.4, on the same address and with the same state, under the Rex app 1.0.2. **Sandbox: New
Session** from the palette: the session was in the app 5 seconds after the last answer, the app opened it,
and its tab showed the sandbox's shell with the OneCLI greeting. A click in the app closed it 8 seconds
later, which destroyed the session on the Mac's server, held there for undo, and left the tab's shell in
the sandbox. A switch of the Rex server ends the programs in its tabs: Rex keeps the sessions and tabs, as
new shells.

Not tested yet: more than that one session in the app, the app's own New Tab and **+** button (the same
thing was tested through the API), the app's window showing a sandbox added by hand with **Add Remote
Host…**, a phone, and how a particular coding agent's idle screen looks to the watcher.

## Another provider

[`providers/boat.sh`](providers/boat.sh) is the whole of what rex-sandbox asks from Boat on your computer:
ten small functions, listed at the top of the file. Write a file beside it with the same functions and set
`PROVIDER=<its name>`. What a sandbox asks from Boat about itself is in the folder beside it:
[`providers/boat/inside.sh`](providers/boat/inside.sh) (its id, stop, the stop timer) and, optional,
[`providers/boat/visits.sh`](providers/boat/visits.sh) (who uses a demo's link). The setting counts for every
session: sessions at two providers at the same time are not supported. The sandbox has to be a Linux machine
with systemd that you reach over ssh. Boat is the only provider so far. `test/provider.sh` checks with a pretend one that nothing
else names Boat.

## Develop

```sh
sh test/check.sh                                                     # the plugin loads, with every option, and the door and the tab helper compile
sh test/install.sh                                                   # the installer, in pretend home folders
sh test/relay.sh                                                     # the relay, against a service on this computer
sh test/pack.sh                                                      # the first command: what is sent, and its size
sh test/failed.sh                                                    # a sandbox that is not made: the environment, try again, close
sh test/doctor.sh                                                    # what doctor calls a leftover: yours, not a teammate's
sh test/provider.sh                                                  # another provider, a pretend one, with no Boat anywhere
sh test/icon.sh                                                      # the mark before a session's name, and finding the session under any mark
rex do test/smoke.lua plugin=$PWD/rex_sandbox.lua action=sessions    # one action, prompts answered by arguments
shellcheck -S warning bin/rex-sandbox examples/custom.sh install.sh providers/*.sh providers/*/*.sh sandbox/setup.sh sandbox/rex-sandbox-watch test/*.sh
```

Every pull request into `main` runs the same checks in CI ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)):
shellcheck and a syntax check of every script on Linux, then the tests on Linux and on macOS, with the
stable Rex release. They need no Boat, no OneCLI and no Rex server. `main` takes changes only through a pull
request whose checks passed.

MIT licence.
