#!/usr/bin/env bash
# CI entry point: ./scripts/tofu-all.sh plan|apply <base-commit>
# Plans or applies every server, and destroys the VMs of servers deleted since <base-commit>.
# Plans don't lock the state, so they can run beside an apply. ALLOW_REPLACE=true lets apply replace VMs.
set -euo pipefail

action=$1
base=$2
if [[ $action == apply ]]; then
  plan=(plan -input=false -out=tfplan)
  destroy=(destroy -auto-approve -input=false)
else
  plan=(plan -input=false -lock=false -out=tfplan)
  destroy=(plan -destroy -input=false -lock=false)
fi

# Each server is its own tofu root, so tofu cannot see the IPs of other servers.
dupes=$(sed -nE 's/^\s*ip\s*=\s*"([^"]+)".*/\1/p' servers/*/main.tf | sort | uniq -d)
if [[ -n $dupes ]]; then
  echo "::error::IP used by more than one server: ${dupes//$'\n'/, }"
  exit 1
fi

# A deleted server takes its state file with it, so destroy it from a checkout of the old commit.
# Destroys run first, so a new server can take a deleted server's IP in the same change.
# --no-renames: main.tf files are near-identical, so git would pair a deleted server with an added one.
removed=$(git diff --no-renames --name-only --diff-filter=D "$base" HEAD -- 'servers/*/main.tf' | xargs -rn1 dirname)
if [[ -n $removed ]]; then
  old=$(mktemp -d)
  git worktree add -q --detach "$old" "$base"
  for dir in $removed; do
    echo "::group::destroy $dir"
    scripts/tofu.sh "$old/$dir" "${destroy[@]}"
    echo "::endgroup::"
  done
  git worktree remove --force "$old"
fi

vms='.resource_changes[] | select(.type == "proxmox_virtual_environment_vm")'
# Proxmox cannot shrink disks, and the provider only finds out half-way through apply.
shrunk_disks="$vms"'
  | select(.change.before != null and .change.after != null)
  | (.change.before.disk | map({(.interface): .size}) | add) as $old
  | .change.after.disk[]
  | select(.size < ($old[.interface] // 0))
  | "\(.interface): \($old[.interface]) GiB -> \(.size) GiB"'
# Replacing a VM wipes its disk.
replaced="$vms"' | select(.change.actions | index("delete")) | .address'

for tf in servers/*/main.tf; do
  dir=$(dirname "$tf")
  echo "::group::$dir"
  scripts/tofu.sh "$dir" "${plan[@]}"
  json=$(scripts/tofu.sh "$dir" show -json tfplan)
  shrunk=$(jq -r "$shrunk_disks" <<<"$json")
  if [[ -n $shrunk ]]; then
    echo "::error::$dir: disks cannot be made smaller (${shrunk//$'\n'/, })"
    exit 1
  fi
  replace=$(jq -r "$replaced" <<<"$json")
  if [[ -n $replace && $action == apply && ${ALLOW_REPLACE:-} != true ]]; then
    echo "::error::$dir: the plan replaces the VM and wipes its disk. Run the infra workflow with allow_replace to do it."
    exit 1
  elif [[ -n $replace ]]; then
    echo "::warning::$dir: the plan replaces the VM and wipes its disk. Apply needs allow_replace."
  fi
  if [[ $action == apply ]]; then
    scripts/tofu.sh "$dir" apply -input=false tfplan
  fi
  echo "::endgroup::"
done
