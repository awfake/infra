#!/usr/bin/env bash
# CI entry point: ./scripts/tofu-all.sh plan|apply <base-commit> [server-dir...]
# Plans or applies the given servers (default: all), and destroys the VMs of servers deleted since
# <base-commit>.
# Plans don't lock the state, so they can run beside an apply. ALLOW_REPLACE=true lets a plan replace VMs:
# without it, plan fails the same way as apply.
# REPLACE="<server dir>:<address> ..." makes those resources again, for example to repair a VM.
set -euo pipefail

action=$1
base=$2
shift 2
dirs=("$@")
[[ ${#dirs[@]} -gt 0 ]] || dirs=(servers/*/)
# CI queues its runs, but a local run can still overlap one, so applies wait for the state lock.
if [[ $action == apply ]]; then
  plan=(plan -input=false -lock-timeout=15m -out=tfplan)
  destroy=(destroy -auto-approve -input=false -lock-timeout=15m)
else
  plan=(plan -input=false -lock=false -out=tfplan)
  destroy=(plan -destroy -input=false -lock=false)
fi

# A deleted server takes its state file with it, so destroy it from a checkout of the old commit.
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

vms='.resource_changes[] | select(.type == "proxmox_virtual_environment_vm" or .type == "digitalocean_droplet")'
# Proxmox cannot shrink disks, and the provider only finds out half-way through apply.
shrunk_disks='.resource_changes[] | select(.type == "proxmox_virtual_environment_vm")
  | select(.change.before != null and .change.after != null)
  | (.change.before.disk | map({(.interface): .size}) | add) as $old
  | .change.after.disk[]
  | select(.size < ($old[.interface] // 0))
  | "\(.interface): \($old[.interface]) GiB -> \(.size) GiB"'
# Replacing a VM wipes its disk.
replaced="$vms"' | select(.change.actions | index("delete")) | .address'

for dir in "${dirs[@]}"; do
  dir=${dir%/}
  echo "::group::$dir"
  replace_args=()
  for r in ${REPLACE:-}; do
    if [[ ${r%%:*} == "$dir" ]]; then replace_args+=("-replace=${r#*:}"); fi
  done
  scripts/tofu.sh "$dir" "${plan[@]}" "${replace_args[@]}"
  # On GitHub, the run's summary page shows each plan. Written before the checks below, so a plan
  # that fails them is there too.
  if [[ $action == plan && -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    # GitHub colors a diff block by the first character of each line, and "!" is its mark for a change.
    text=$(scripts/tofu.sh "$dir" show -no-color tfplan | sed -E 's/^( +)(-\/\+|\+\/-|[-+~])/\2\1/; s/^~/!/')
    result=$(grep -m1 -E '^(Plan:|No changes)' <<<"$text" || true)
    printf '<details><summary>%s: %s</summary>\n\n```diff\n%s\n```\n\n</details>\n' \
      "$dir" "${result:-see the plan}" "$text" >>"$GITHUB_STEP_SUMMARY"
  fi
  json=$(scripts/tofu.sh "$dir" show -json tfplan)
  shrunk=$(jq -r "$shrunk_disks" <<<"$json")
  if [[ -n $shrunk ]]; then
    echo "::error::$dir: disks cannot be made smaller (${shrunk//$'\n'/, })"
    exit 1
  fi
  replace=$(jq -r "$replaced" <<<"$json")
  if [[ -n $replace && ${ALLOW_REPLACE:-} != true ]]; then
    echo "::error::$dir: the plan replaces the VM and wipes its disk. Run the workflow with allow_replace to do it."
    exit 1
  elif [[ -n $replace ]]; then
    echo "::warning::$dir: the plan replaces the VM and wipes its disk."
  fi
  if [[ $action == apply ]]; then
    scripts/tofu.sh "$dir" apply -input=false -lock-timeout=15m tfplan
  fi
  echo "::endgroup::"
done
