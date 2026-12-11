#!/usr/bin/env bash
# Run by the deploy workflow: sets what runs in slot $SLOT of $SERVER, in its deploys.json.
set -euo pipefail

deploys=$SERVER/deploys.json
[[ -f $deploys ]] || echo '{}' >"$deploys"

jq --arg slot "$SLOT" --arg repo "$APP_REPO" --arg compose "$COMPOSE" --arg ref "$REF" \
  '.[$slot] = {$repo, $compose, $ref}' "$deploys" >"$deploys.new"
mv "$deploys.new" "$deploys"
