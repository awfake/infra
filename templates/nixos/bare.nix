# The base system of every NixOS template, and all that their images hold. Templates add their
# provider's image module on top; modules/nixos switches each VM to its
# server's configuration once it runs.
{ config, modulesPath, ... }:
{
  imports = [ "${modulesPath}/profiles/minimal.nix" ];

  services.openssh.settings = {
    PasswordAuthentication = false;
    PermitRootLogin = "prohibit-password";
  };
  # Only CI logs in as root, to switch the VM to a new configuration.
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./root-key.pub ];
  # modules/nixos gives each VM its host key. cloud-init would replace it whenever it takes the VM
  # for a new instance (Proxmox derives the instance ID from the VM's cloud-init settings), and deploys
  # would then refuse the VM.
  services.cloud-init.settings = {
    ssh_deletekeys = false;
    ssh_genkeytypes = [ ];
  };
  security.sudo.enable = false;

  # modules/nixos boots a new kernel once only (grub-reboot), with the running system as the saved
  # default. If the new kernel panics, the VM restarts into the running system by itself.
  boot.loader.grub.default = "saved";
  boot.kernelParams = [
    "panic=1"
    # Failures in the initrd panic too, instead of waiting at a rescue shell.
    "boot.panic_on_fail"
  ];
  # grub-editenv, to set the one-time and the saved entry.
  environment.systemPackages = [ config.system.build.grub ];

  # Updates are built in CI and copied over, so the VM needs only what switching to them takes.
  system.disableInstallerTools = true;
  boot.enableContainers = false;
  nix.gc = {
    automatic = true;
    options = "--delete-older-than 14d";
  };

  system.stateVersion = "26.05";
}
