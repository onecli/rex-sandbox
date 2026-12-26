# rex-sandbox

Open each [Rex](https://www.superlogical.com/rex) session in its own cloud sandbox. Programs in the sandbox reach
your [OneCLI](https://onecli.sh) vault and hold none of your keys.

You pick **Sandbox: New Session** in Rex. A few seconds later you are in a terminal on a fresh machine, where
`gh`, `curl` and your coding agent can call the services in your vault. Leave it alone and the sandbox goes to
sleep. Come back and it wakes up where you left it.

| | |
|---|---|
| A new session | 4 to 10 seconds, measured over twenty-five runs. Most took 6 to 8 |
| Rex connecting to it | one ssh connection. 6 seconds from a Mac a third of a second away from the sandbox |
| Waking a sleeping session | about 4 seconds |
| A sleeping session costs | no machine time at Boat. Its disk is kept |
| Keys inside the sandbox | none of yours. One OneCLI session token, for this sandbox only |

Sandboxes come from [Boat](https://boat.dev) today. The provider is one small file, so another service can
be added (see [Another provider](#another-provider)).

> **Status: new.** Every command and every action below was run live against Boat and OneCLI: from a Linux
> machine in the role of your computer, set up from nothing by this README, and installed on a Mac, through
> that Mac's own Rex server with the Rex app running. Not seen yet: the palette inside the Rex app, the app's
> window showing the sandbox, and a phone. See [What was tested](#what-was-tested).

## What you need

- [Rex](https://www.superlogical.com/rex), on the computer that runs your Rex server. On Linux:
  `curl -fsSL https://pkgs.superlogical.com/rex/install.sh | sh`. Tested with Rex 1.0.1.
- The `boat` command, signed in: `curl -fsSL https://boat.dev/install | sh`, then `boat login`.
- The `onecli` command, signed in, with a vault: `curl -fsSL https://onecli.sh/cli/install | sh`, then
  `onecli login`. Tested with OneCLI 3.27. Mind the `/cli/`: the line without it installs OneCLI's
  self-hosted server, not the command.
- `jq`. The rest is on a Mac and on most Linux machines already: `bash`, `ssh`, `nc`, `openssl`, `perl`.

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

In Rex, open the command palette:

| Action | What it does |
|---|---|
| **Sandbox: New Session** | Asks for a name, makes the sandbox, connects it to your vault, opens it |
| **Sandbox: Sessions…** | Your sessions with their state. Pick one to open it, put it to sleep or delete it |

Or from a shell:

```sh
rex-sandbox new api-fix          # make a session
rex-sandbox list                 # your sessions: awake, asleep, busy or gone
rex-sandbox wake api-fix         # wake it. Also mends a session that stopped connecting or lost its vault
rex-sandbox sleep api-fix        # stop it now. Its disk is kept
rex-sandbox delete api-fix --yes # end its vault access and delete the sandbox for good
ssh api-fix.rex-sandbox          # plain ssh works too
rex-sandbox doctor               # check the setup, and list leftovers
```

`new`, `list` and `wake` take `--json`.

A session is a Rex host with the session's name, so the `rex` command reaches it too:
`rex -S api-fix ls`, `rex -S api-fix send -s api-fix 'make test'`.

The actions can be run from a script: `rex do sandbox_new name=api-fix`, `rex do sandbox_list`. A script
is not the app, so the last step, asking the app to show the session, needs the app's Remote Control
setting, which is off unless you turned it on. Without it the session is made all the same, and Rex says
that the app did not take the request. Rex's own description says an action picked inside the app needs
no such setting. That is the part not seen yet (see [What was tested](#what-was-tested)).

Inside a session nothing is special. The vault is already connected:

```sh
curl https://api.github.com/user     # answered with the GitHub key in your vault, which the sandbox never sees
onecli status                        # the session this sandbox holds
```

## Sleeping and waking

A small watcher runs inside each sandbox. It looks every 20 seconds.

- **Busy.** A terminal had input or output in the last 40 seconds, or the programs in your Rex session used
  more than 5% of a CPU. The sandbox stays on.
- **Idle for 15 minutes.** The sandbox stops. Your files, your Rex session and the vault session are kept.
  `wake` brings it back in about 4 seconds, programs still running.
- **Closed for 10 minutes.** You closed the Rex session (its last tab). The watcher ends the vault session,
  then stops the sandbox. If you wake it later it gets a new vault session and a new Rex session.

A connection never wakes a sandbox by accident: ssh to a sleeping session is refused in a third of a second
with `api-fix is asleep`. Only `wake` and the palette's **Open** wake it.

`wake` also mends the vault access. A vault session can end from the OneCLI side: you end it in your
account, or the key that started it is revoked or runs out. The session's shells then lose the web
altogether, because their traffic goes through the vault. `rex-sandbox wake api-fix` (or **Open**) notices
and gives the sandbox a new vault session, in about 3 seconds.

If the watcher itself dies, Boat stops the sandbox 30 minutes later. While you work the watcher keeps
pushing that timer forward.

## Settings

Set them in the plugin, as flags, as `REX_SANDBOX_*` variables, or as `KEY=value` lines in
`~/.config/rex-sandbox/config`. A flag wins over a variable, a variable over the file.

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
| `size` | `--size` | `SIZE` | `small` |
| `image` | `--image` | `IMAGE` | a plain sandbox |
| `custom` | `--custom` | `CUSTOM` | `~/.config/rex-sandbox/custom.sh` when it exists |
| | | `BOAT_ENVIRONMENT` | `rex-sandbox`, made for you |
| | | `KIND` | `claude` (the agent OneCLI sets the session up for) |
| `cli` | | | `rex-sandbox` |
| `label`, `category`, `keys` | | | how the actions are named, grouped and bound |

## Your own setup

Put a script at `~/.config/rex-sandbox/custom.sh` and it runs in every new sandbox, as the sandbox's user
(`sudo` works). It runs beside the rest of the setup, so the session does not wait for it.
[`examples/custom.sh`](examples/custom.sh) installs a coding agent: the session was ready after 7 seconds and
the agent 7 seconds after that.

Never put a key in that script. It travels through your sandbox provider. Keys belong in the vault.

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
    participant Box as The sandbox
    participant Vault as OneCLI
    You->>Boat: make a sandbox (carries your SSH key and a setup script)
    You->>Vault: start a session (beside the create, so it costs no time)
    Boat->>Box: start
    Box->>Box: install Rex and OneCLI, make a one-time key (about 1 second, side by side)
    You->>Box: the session token, encrypted to that one-time key
    Box->>Vault: connect
    You->>Box: Rex connects over ssh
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
  API key or make an environment. The watcher needs it to stop the sandbox. To use an environment of your
  own instead, set `BOAT_ENVIRONMENT`.
- **ssh checks the host key.** Each sandbox's host key is read through Boat's API, not on first connect, and
  ssh is strict about it. When a sandbox comes back at a new address after a long sleep, the address and key
  are looked up again.
- **Rex is told where the sandbox's Rex server listens.** The session is added to your Rex hosts as
  `ssh://api-fix.rex-sandbox/run/user/1000/rex/server.sock`, the path read from the sandbox. With the
  plain `ssh://api-fix.rex-sandbox`, Rex first asks the sandbox for that path over an ssh connection of its
  own and then opens a second one. From a Mac a third of a second away that first connection took 10.9
  seconds, and the `rex` command gives up after 10. With the path it took 5.5 seconds, first try.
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
  in France and in Tokyo. From a computer in Israel the ones in Tokyo were a third of a second away for
  every round trip: opening an ssh connection took 4.3 seconds, against 0.3 to 1.8 seconds from a machine in
  Boat's own data centres. Rex connecting to a session took 5.5 to 6 seconds from there, and so did every
  `rex -S api-fix …` command typed in a shell, because each one opens a connection of its own. Typing
  feels that distance too.
- **`boat` inside a session.** A session's shell sends its web traffic through the vault, and the `boat`
  command does not accept that. Inside a session, run it as `env -u HTTPS_PROXY -u https_proxy boat …`.
  The sign-in it uses there reaches only that one sandbox.
- **A narrow Boat key.** `boat login` with your account is the simple way. If you would rather give this
  computer a Boat API key that can do less, it needs these actions: `sandbox.create`, `sandbox.delete`,
  `sandbox.read`, `sandbox.update`, `sandbox.stop`, `sandbox.resume`, `exec`, `file.read`, `file.write`,
  `ssh`, `account.read`. Boat's `full-sandbox` preset is not enough (it cannot create or resume). Such a key
  cannot make the `rex-sandbox` environment, so make one yourself, set it up as in
  [How it works](#how-it-works), and name it in `BOAT_ENVIRONMENT`.
- **Leftovers.** `rex-sandbox doctor` lists sandboxes and vault sessions that carry a `rex-sandbox-` name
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
  starts with a short `PATH`, ran the actions: `sandbox_new` in 6.3 seconds, `sandbox_open` on a sleeping
  session in 4.1, `sandbox_list`. `ssh api-fix.rex-sandbox` worked through the Include line. The Mac's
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
- `new`, `list`, `wake`, `sleep`, `delete`, `doctor`, the installer (twice in a row) and plain ssh.
- The installer and the uninstaller against pretend home folders ([`test/install.sh`](test/install.sh)), on
  macOS 26, Ubuntu, Debian and Alpine, on 26 December: both files come back byte for byte, also when a last
  line has no line end. The Rex of a Mac loaded the plugin from each place the installer can put it.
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
- All four plugin actions through the Rex server, and the session picker with scripted answers
  ([`test/smoke.lua`](test/smoke.lua)): open, sleep, delete, and cancelling at each question.

Not tested yet: the palette inside the Rex app (its name box and its pickers), the app's window showing
the sandbox after it connects, and a phone. The actions were run from a shell, and the app there had its
Remote Control setting off, so it did not take the request to connect. Also not tested: how a particular
coding agent's idle screen looks to the watcher.

## Another provider

[`providers/boat.sh`](providers/boat.sh) is the whole of what rex-sandbox asks from Boat on your computer:
ten small functions, listed at the top of the file. Write a file beside it with the same functions and set
`PROVIDER=<its name>`. The watcher inside the sandbox calls the provider in three functions at the top of
[`sandbox/rex-sandbox-watch`](sandbox/rex-sandbox-watch).

## Develop

```sh
sh test/check.sh                                                     # the plugin loads, with every option
sh test/install.sh                                                   # the installer, in pretend home folders
rex do test/smoke.lua plugin=$PWD/rex_sandbox.lua action=list        # one action, prompts answered by flags
shellcheck bin/rex-sandbox providers/*.sh sandbox/*.sh install.sh test/*.sh
```

MIT licence.
