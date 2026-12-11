#!/usr/bin/env bash
# Run by main.tf: switches the VM at $HOST to the system $SYSTEM, built from $DRV.
#
# The VM-side work is in switch-vm.sh. It either switches at once or, when the kernel changes,
# reboots. Either way the VM goes back to the system it ran before if the new one locks CI out:
#   - after a switch, a dead-man timer that this script stops once it can still connect;
#   - after a reboot, a one-time boot, so a kernel panic falls back to the old system.

set -euo pipefail

# From system.sh under NIXOS_SKIP_EVAL: the VM already runs $SYSTEM, it just differs from the state,
# e.g. after a rollback.
if [[ -z $DRV ]]; then
  exit 0
fi

# Exit codes of switch-vm.sh.
SWITCHED=0
REBOOTING=100

# The host key changes whenever a VM is replaced, and runners keep no known_hosts anyway.
export NIX_SSHOPTS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR"

# Runs a command on the VM, over a new connection each time.
vm() {
  # ServerAlive: a switch that breaks the network would otherwise hang the session forever.
  # shellcheck disable=SC2086 # NIX_SSHOPTS holds several options.
  ssh $NIX_SSHOPTS \
    -o ConnectTimeout=5 \
    -o ServerAliveInterval=5 \
    -o ServerAliveCountMax=6 \
    "root@$HOST" "$@"
}

# Runs a command on the VM until it succeeds: every 5 seconds, at most <tries> times.
retry_on_vm() {
  local tries=$1
  shift

  for _ in $(seq "$tries"); do
    if vm "$@"; then
      return 0
    fi
    sleep 5
  done

  return 1
}

fail() {
  echo "$HOST: $1" >&2
  exit 1
}

# Makes GRUB boot the newest system by default.
reset_grub_default() {
  vm "$SYSTEM/sw/bin/grub-editenv" /boot/grub/grubenv set saved_entry=0
}

confirm_switch() {
  if ! retry_on_vm 12 systemctl stop switch-rollback.timer; then
    fail "no SSH after the switch; the VM switches back to the previous system in 5 minutes"
  fi
}

check_reboot() {
  # Long enough for the VM to go down, short of a full boot.
  sleep 15

  if ! retry_on_vm 60 true; then
    fail "no SSH for 5 minutes after the reboot; reset the VM to boot the previous system"
  fi

  local booted
  booted=$(vm readlink /run/booted-system)

  if [[ $booted != "$SYSTEM" ]]; then
    # Make the system that booted the default again, so the next reboot doesn't try the broken one.
    vm "nix-env -p /nix/var/nix/profiles/system --set $booted && $booted/bin/switch-to-configuration boot"
    reset_grub_default
    fail "the new system failed to boot; the VM is back on the previous one"
  fi

  reset_grub_default
}

# A new VM may still be booting.
if ! retry_on_vm 60 true; then
  fail "no SSH for 5 minutes"
fi

# Built here, so the small VMs never build anything themselves.
nix --extra-experimental-features nix-command build --no-link "$DRV^*"
nix --extra-experimental-features nix-command copy --no-check-sigs --to "ssh-ng://root@$HOST" "$SYSTEM"

rc=0
vm bash -s -- "$SYSTEM" <"$(dirname "$0")/switch-vm.sh" || rc=$?

case $rc in
  "$SWITCHED") confirm_switch ;;
  "$REBOOTING") check_reboot ;;
  *) exit "$rc" ;;
esac
