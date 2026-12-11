{
  imports = [
    # Must be the template that main.tf creates the VM from.
    ../../templates/nixos-onprem/configuration.nix
    ../../templates/nixos/dockerhost-rootless.nix
  ];
}
