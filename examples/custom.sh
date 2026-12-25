#!/bin/bash
# An example of your own setup. Copy it to ~/.config/rex-sandbox/custom.sh and change it.
#
# It runs inside every new sandbox, beside the Rex and OneCLI installs, as the sandbox's ordinary user (sudo
# works). The session does not wait for it. Its output is in /tmp/rex-sandbox-custom.log inside the sandbox.
#
# Do not put a key or a token in here: this file travels through your sandbox provider. Secrets belong in
# your OneCLI vault.

# jcode, a coding agent (https://github.com/1jehuang/jcode). About 6 to 8 seconds.
curl -fsSL https://jcode.sh/install | bash

# Your dotfiles, for example:
# git clone --depth 1 https://github.com/you/dotfiles ~/.dotfiles && ~/.dotfiles/install.sh
