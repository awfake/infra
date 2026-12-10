{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  outputs =
    { nixpkgs, ... }:
    let
      lib = nixpkgs.lib;
      nixos =
        modules:
        lib.nixosSystem {
          system = "x86_64-linux";
          inherit modules;
        };
      dirs =
        path: pred:
        lib.attrNames (lib.filterAttrs (n: t: t == "directory" && pred n) (builtins.readDir path));
      # A template is NixOS when its name contains "nixos".
      templates = dirs ./templates (lib.hasInfix "nixos");
      # Servers on a NixOS template have a configuration.nix that imports their template's base.nix.
      servers = dirs ./servers (name: builtins.pathExists ./servers/${name}/configuration.nix);
    in
    {
      nixosConfigurations = lib.genAttrs servers (name: nixos [ ./servers/${name}/configuration.nix ]);

      # One disk image per NixOS template: nix build .#<template>
      # The Proxmox API only accepts plain disk images (not VMA backups), so the raw image is
      # compressed to qcow2 for the upload.
      packages.x86_64-linux = lib.genAttrs templates (
        name:
        let
          inherit (nixos [ ./templates/${name}/base.nix ]) config pkgs;
        in
        pkgs.runCommand "${name}.qcow2" { } ''
          ${pkgs.qemu-utils}/bin/qemu-img convert -c -O qcow2 ${config.system.build.cloudImage}/${config.image.baseName}.img $out
        ''
      );
    };
}
