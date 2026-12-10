# Base of the "nixos" template image. Servers on this template import it from their configuration.nix.
{ modulesPath, ... }:
{
  # Hosts import the image module too, so their disk, bootloader and cloud-init setup match the template.
  # Cloud-init (fed by OpenTofu) sets the hostname and network on each boot.
  imports = [
    "${modulesPath}/virtualisation/proxmox-image.nix"
    ./compose.nix
  ];

  virtualisation.docker.enable = true;
  virtualisation.docker.autoPrune.enable = true;

  services.openssh.settings = {
    PasswordAuthentication = false;
    PermitRootLogin = "prohibit-password";
  };
  # CI deploys as root: nixos-rebuild needs it, and nobody else logs in.
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./deploy-key.pub ];

  nix.gc = {
    automatic = true;
    options = "--delete-older-than 14d";
  };

  system.stateVersion = "26.05";
}
