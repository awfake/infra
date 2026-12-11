#!/usr/bin/env bash
# Run by main.tf as its external data source: prints the system the server's VM should run, as
# {"path": ..., "drv": ...}. The query on stdin has flake and server.

set -euo pipefail

eval "$(jq -r '@sh "FLAKE=\(.flake) SERVER=\(.server)"')"

nix --extra-experimental-features "nix-command flakes" eval --json \
  "$FLAKE#nixosConfigurations.\"$SERVER\".config.system.build.toplevel" \
  --apply 't: { path = t.outPath; drv = t.drvPath; }'
