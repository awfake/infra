#!/usr/bin/env bash
# Runs on the VM as root, sent over SSH by switch.sh: switch-vm.sh <system>
#
# Exits with:
#   0    Switched to <system>. A timer switches back in 5 minutes unless switch.sh stops it.
#   100  Rebooting into <system>, once only. If it panics, GRUB boots the current system again.

set -euo pipefail

system=$1
profile=/nix/var/nix/profiles/system

grub_env() {
  "$system/sw/bin/grub-editenv" /boot/grub/grubenv "$@"
}

# The same check as NixOS's autoUpgrade: only a new kernel, initrd or kernel modules need a reboot.
needs_reboot() {
  local booted new
  booted=$(readlink /run/booted-system/{initrd,kernel,kernel-modules})
  new=$(readlink "$system"/{initrd,kernel,kernel-modules})

  [[ $booted != "$new" ]]
}

# Switches back to <old> after <delay> unless switch.sh confirms over a new SSH connection: a system
# that breaks the network or sshd would otherwise lock CI out until someone opens the console.
arm_rollback() {
  local old=$1 delay=$2

  # From a run that failed before it could confirm, or the one of the switch below.
  systemctl stop switch-rollback.timer 2>/dev/null || true

  # --collect: a failed rollback must not block the name for the next run.
  systemd-run --unit=switch-rollback --collect --on-active="$delay" \
    /bin/sh -c "$old/sw/bin/nix-env -p $profile --set $old && $old/bin/switch-to-configuration switch"
}

switch_now() {
  local old
  old=$(readlink /run/current-system)

  # The switch waits for the services it starts, and some take long.
  arm_rollback "$old" 5min
  "$system/bin/switch-to-configuration" switch
  arm_rollback "$old" 5min
  grub_env set saved_entry=0
}

reboot_once() {
  "$system/bin/switch-to-configuration" boot

  # Entry 0 is the new system. 1>1 is the second-newest generation in the "All configurations"
  # submenu: the one running now, and what GRUB falls back to if the new one panics.
  grub_env set next_entry=0 saved_entry='1>1'

  # Keeps the lock of lock_deploys after this script ends, until the VM goes down: a waiting deploy
  # would otherwise start and be cut off. Not forever, in case the reboot does not happen.
  setsid sleep 300 </dev/null >/dev/null 2>&1 &

  systemctl --no-block reboot
}

# Takes the lock of app deploys (templates/nixos/dockerhost-deploy-agent.py) until this script ends: a
# switch may restart Docker or reboot the VM under a running deploy.
lock_deploys() {
  local dir
  # No user or no runtime directory: not a Docker host, or its Docker does not run yet.
  dir=/run/user/$(id -u deploy 2>/dev/null) || return 0
  [[ -d $dir ]] || return 0

  exec 9<"$dir"
  if ! flock -n 9; then
    echo "An app deploy or the image cleanup is running on the VM. Waiting for it to end before the switch."
    flock 9
  fi
}

# Cloud-init must finish first, so that it does not change the VM while the system switches.
cloud-init status --wait >/dev/null || true

lock_deploys

nix-env -p "$profile" --set "$system"

if needs_reboot; then
  reboot_once
  exit 100
fi

switch_now
