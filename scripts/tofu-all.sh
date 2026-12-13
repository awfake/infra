#!/usr/bin/env bash
# CI entry point: ./scripts/tofu-all.sh plan|apply|list [server-dir...]
# Plans or applies the given servers in the given order (default: all, <name>-dev ones first). A
# server that was deleted since the last apply is one of them: its VM is destroyed. list only prints
# the servers.
# Plans don't lock the state, so they can run beside an apply. ALLOW_REPLACE=true lets a plan replace
# or destroy VMs: without it, plan fails the same way as apply.
# REPLACE="<server dir>:<address> ..." makes those resources again, for example to repair a VM.
set -euo pipefail

action=$1
shift
# The commit that tofu-apply.yml applied last. Without the tag, nothing counts as deleted.
base=$(git rev-parse -q --verify 'refs/tags/applied^{commit}' || git rev-parse HEAD)
# --no-renames: main.tf files are near-identical, so git would pair a deleted server with an added one.
removed=$(git diff --no-renames --name-only --diff-filter=D "$base" HEAD -- 'servers/*/main.tf' | xargs -rn1 dirname)
dirs=("$@")
if [[ ${#dirs[@]} -eq 0 ]]; then
  # Dev servers (<name>-dev) go first: an apply stops at the first failure, so a change that breaks
  # one does not reach the others.
  dev=()
  rest=()
  for dir in servers/*/ $removed; do
    if [[ ${dir%/} == *-dev ]]; then dev+=("$dir"); else rest+=("$dir"); fi
  done
  dirs=("${dev[@]}" "${rest[@]}")
fi
if [[ $action == list ]]; then
  printf '%s\n' "${dirs[@]%/}"
  exit
fi
# CI queues its runs, but a local run can still overlap one, so applies wait for the state lock.
if [[ $action == apply ]]; then
  plan=(plan -input=false -lock-timeout=15m -out=tfplan)
else
  plan=(plan -input=false -lock=false -out=tfplan)
fi

# Only the old commit has the configuration of a deleted server, which tofu needs to destroy it.
if [[ -n $removed ]]; then
  old=$(mktemp -d)
  git worktree add -q --detach "$old" "$base"
  trap 'git worktree remove --force "$old"' EXIT
fi

vms='.resource_changes[] | select(.type == "proxmox_virtual_environment_vm" or .type == "digitalocean_droplet")'
# Proxmox cannot shrink disks, and the provider only finds out half-way through apply.
shrunk_disks='.resource_changes[] | select(.type == "proxmox_virtual_environment_vm")
  | select(.change.before != null and .change.after != null)
  | (.change.before.disk | map({(.interface): .size}) | add) as $old
  | .change.after.disk[]
  | select(.size < ($old[.interface] // 0))
  | "\(.interface): \($old[.interface]) GiB -> \(.size) GiB"'
# Replacing or destroying a VM wipes its disk.
replaced="$vms"' | select(.change.actions | index("delete")) | .address'

for dir in "${dirs[@]}"; do
  dir=${dir%/}
  echo "::group::$dir"
  src=$dir
  destroy=()
  if [[ ! -e $dir/main.tf ]]; then
    src=$old/$dir
    destroy=(-destroy)
  fi
  replace_args=()
  for r in ${REPLACE:-}; do
    if [[ ${r%%:*} == "$dir" ]]; then replace_args+=("-replace=${r#*:}"); fi
  done
  scripts/tofu.sh "$src" "${plan[@]}" "${destroy[@]}" "${replace_args[@]}"
  # On GitHub, the run's summary page shows each plan. Written before the checks below, so a plan
  # that fails them is there too.
  if [[ $action == plan && -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    # GitHub colors a diff block by the first character of each line, and "!" is its mark for a change.
    text=$(scripts/tofu.sh "$src" show -no-color tfplan | sed -E 's/^( +)(-\/\+|\+\/-|[-+~])/\2\1/; s/^~/!/')
    result=$(grep -m1 -E '^(Plan:|No changes)' <<<"$text" || true)
    printf '<details><summary>%s: %s</summary>\n\n```diff\n%s\n```\n\n</details>\n' \
      "$dir${destroy:+, deleted}" "${result:-see the plan}" "$text" >>"$GITHUB_STEP_SUMMARY"
  fi
  json=$(scripts/tofu.sh "$src" show -json tfplan)
  shrunk=$(jq -r "$shrunk_disks" <<<"$json")
  if [[ -n $shrunk ]]; then
    echo "::error::$dir: disks cannot be made smaller (${shrunk//$'\n'/, })"
    exit 1
  fi
  replace=$(jq -r "$replaced" <<<"$json")
  if [[ -n $replace && ${ALLOW_REPLACE:-} != true ]]; then
    echo "::error::$dir: the plan replaces or destroys the VM and wipes its disk. Run the workflow with allow_replace to do it."
    exit 1
  elif [[ -n $replace ]]; then
    echo "::warning::$dir: the plan replaces or destroys the VM and wipes its disk."
  fi
  if [[ $action == apply ]]; then
    scripts/tofu.sh "$src" apply -input=false -lock-timeout=15m tfplan
  fi
  echo "::endgroup::"
done
