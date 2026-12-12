#!/usr/bin/env bash
# Run by main.tf as its external data source: prints the system the server's VM should run, as
# {"path": ..., "drv": ..., "slots": ...}. The query on stdin has flake and server.

set -euo pipefail

eval "$(jq -r '@sh "FLAKE=\(.flake) SERVER=\(.server)"')"

nix --extra-experimental-features "nix-command flakes" eval --json \
  "$FLAKE#nixosConfigurations.\"$SERVER\".config" \
  --apply 'c: {
    path = c.system.build.toplevel.outPath;
    drv = c.system.build.toplevel.drvPath;
    # As JSON: an external data source only takes strings. null on a server that is not a Docker host.
    slots = builtins.toJSON (c.deploy.slots or null);
  }'
