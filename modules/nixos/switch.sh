#!/usr/bin/env bash
# Run by main.tf: switches the VM at $HOST to the system $SYSTEM, built from $DRV.
#
# The VM-side work is in switch-vm.sh. It either switches at once or, when the kernel changes,
# reboots. Either way the VM goes back to the system it ran before if the new one locks CI out:
#   - after a switch, a dead-man timer that this script stops once it can still connect;
#   - after a reboot, a one-time boot, so a kernel panic falls back to the old system.

set -euo pipefail

# Exit codes of switch-vm.sh.
SWITCHED=0
REBOOTING=100

# The host key changes whenever a VM is replaced, and runners keep no known_hosts anyway.
export NIX_SSHOPTS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o Compression=yes"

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
    vm "$@" && return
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

check_reboot() {
  # Long enough for the VM to go down, short of a full boot.
  sleep 15

  retry_on_vm 60 true || fail "no SSH for 5 minutes after the reboot; reset the VM to boot the previous system"

  local booted
  booted=$(vm readlink /run/booted-system)
  # Make the system that booted the default again, so the next reboot doesn't try the broken one.
  [[ $booted == "$SYSTEM" ]] ||
    vm "nix-env -p /nix/var/nix/profiles/system --set $booted && $booted/bin/switch-to-configuration boot"
  reset_grub_default
  [[ $booted == "$SYSTEM" ]] || fail "the new system failed to boot; the VM is back on the previous one"
}

# A new VM may still be booting.
retry_on_vm 60 true || fail "no SSH for 5 minutes"

# Built here, so the small VMs never build anything themselves.
nix --extra-experimental-features nix-command build --no-link "$DRV^*"
nix --extra-experimental-features nix-command copy --no-check-sigs --substitute-on-destination --to "ssh-ng://root@$HOST" "$SYSTEM"

rc=0
vm bash -s -- "$SYSTEM" <"$(dirname "$0")/switch-vm.sh" || rc=$?

case $rc in
  "$SWITCHED")
    retry_on_vm 12 true || fail "no SSH after the switch; the VM switches back to the previous system in 5 minutes"
    vm systemctl stop switch-rollback.timer ||
      fail "the rollback timer is gone, so it may have switched the VM back to the previous system already"
    ;;
  "$REBOOTING") check_reboot ;;
  *) exit "$rc" ;;
esac
