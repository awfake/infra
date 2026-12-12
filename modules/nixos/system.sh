#!/usr/bin/env bash
# Run by main.tf as its external data source: prints the system the server's VM should run, as
# {"path": ..., "drv": ...}. The query on stdin has flake and server.

set -euo pipefail

eval "$(jq -r '@sh "FLAKE=\(.flake) SERVER=\(.server)"')"

nix --extra-experimental-features "nix-command flakes" eval --json \
  "$FLAKE#nixosConfigurations.\"$SERVER\".config" \
  --apply 'c: {
    path = c.system.build.toplevel.outPath;
    drv = c.system.build.toplevel.drvPath;
  }'
