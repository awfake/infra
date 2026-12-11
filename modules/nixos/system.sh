#!/usr/bin/env bash
# Run by main.tf as its external data source: prints the system the server's VM should run, as
# {"path": ..., "drv": ...}. The query on stdin has flake, template, server and host.
#
# With NIXOS_SKIP_EVAL set (app deploys), it prints the system the VM already runs instead, so tofu
# sees no change and needs neither Nix nor the slow evaluation. NixOS changes then wait for the infra
# workflow, which must also set up new VMs.

set -euo pipefail

eval "$(jq -r '@sh "FLAKE=\(.flake) TEMPLATE=\(.template) SERVER=\(.server) HOST=\(.host)"')"

# Only a system that tofu switched to has /etc/nixos-server, not a new VM still on its image.
current_system() {
  ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
    -o BatchMode=yes -o ConnectTimeout=5 \
    "root@$HOST" 'test -e /etc/nixos-server && readlink /run/current-system'
}

if [[ -n ${NIXOS_SKIP_EVAL:-} ]]; then
  if ! path=$(current_system); then
    echo "$SERVER: the VM is not reachable, or does not run its NixOS system yet. Run the infra workflow first." >&2
    exit 1
  fi

  # No drv: switch.sh has nothing to build, and the VM already runs this system.
  jq -n --arg path "$path" '{$path, drv: ""}'
  exit 0
fi

nix --extra-experimental-features "nix-command flakes" eval --json "$FLAKE#lib" --apply "
  lib: let t = (lib.serverSystem \"$TEMPLATE\" \"$SERVER\").config.system.build.toplevel;
  in { path = t.outPath; drv = t.drvPath; }"
