#!/usr/bin/env bash
# Attempts to power ON a Droplet if it's OFF.
# Does nothing if the Droplet is already ON.

set -euo pipefail

id=$(jq -r .id)

request_power_on() {
  curl -fsS \
    -H "Authorization: Bearer $DIGITALOCEAN_TOKEN" \
    -H "Content-Type: application/json" \
    -d '{"type":"power_on"}' \
    "https://api.digitalocean.com/v2/droplets/$id/actions" >/dev/null
}

is_droplet_on() {
  curl -fsS \
    -H "Authorization: Bearer $DIGITALOCEAN_TOKEN" \
    "https://api.digitalocean.com/v2/droplets/$id" |
    jq -e '.droplet.status == "active"' >/dev/null
}

if ! is_droplet_on; then
  request_power_on
  for _ in $(seq 60); do
    is_droplet_on && break
    sleep 5
  done
  is_droplet_on || { echo "droplet $id is still not running 5 minutes after power_on" >&2 && exit 1; }
fi

echo "{\"id\": \"$id\"}"
