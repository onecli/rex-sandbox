#!/bin/bash
# What a sandbox asks from Boat about itself, with the sign-in Boat gives it: that one sees only this sandbox.
# Sent with the first command as ~/.config/rex-sandbox/provider.sh. sandbox/setup.sh and sandbox/rex-sandbox-watch
# read it, so it only defines things, and stays small.
#
#   self_id                       print this sandbox's id, or nothing
#   self_stop <id>                stop it
#   self_extend <id> <seconds>    let the provider's own stop timer run this long from now
#   SELF_WHY                      said when there is no id: what is wrong, and how to put it right

# The first one listed is this one. boat is told not to look for an update of itself first. In a new sandbox that
# made this call take 1.2 seconds where it takes 0.3, and it was then the last of the setup's jobs to end.
self_id() { BOAT_NO_UPDATE=1 boat list --json 2>/dev/null | jq -r '(.sandboxes // [])[0].id // empty'; }
self_stop() { boat stop "$1" --json >/dev/null 2>&1; }
self_extend() { boat extend "$1" --ttl "$2" --json >/dev/null 2>&1; }
# (Boat gives a sandbox made from an image a sign-in of its own only when the image was saved from a sandbox
# that had one. An image saved from a `boat new --no-env` sandbox gives sandboxes with none. Seen live.)
# shellcheck disable=SC2034 # sandbox/setup.sh reads it
SELF_WHY="the sandbox has no Boat sign-in of its own, so it could never stop itself when idle. If you start from an image, save that image from a sandbox made with: boat new --environment rex-sandbox. Otherwise turn the sign-in on for the Boat environment you use: boat env set <name> --boat-credentials true."
