{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  outputs =
    { nixpkgs, ... }:
    let
      lib = nixpkgs.lib;
      # A template is NixOS when its directory has a configuration.nix: one image per provider, with
      # only templates/nixos/bare.nix in it.
      templates = lib.attrNames (
        lib.filterAttrs (n: t: t == "directory" && builtins.pathExists ./templates/${n}/configuration.nix) (
          builtins.readDir ./templates
        )
      );
      system =
        modules:
        lib.nixosSystem {
          system = "x86_64-linux";
          inherit modules;
        };
      images = lib.genAttrs templates (t: system [ ./templates/${t}/configuration.nix ]);
    in
    {
      # The system inside each image.
      nixosConfigurations = images;

      # What a server's VM runs: its template plus servers/<server>/configuration.nix. modules/nixos
      # passes the template from main.tf, so it is named only there.
      # /etc/nixos-server marks a VM that runs its server's system, not its image's (see
      # modules/nixos/system.sh).
      lib.serverSystem =
        template: server:
        system [
          ./templates/${template}/configuration.nix
          ./servers/${server}/configuration.nix
          { environment.etc.nixos-server.text = server; }
        ];

      # The disk image to upload, one per template: nix build .#<template>
      packages.x86_64-linux = lib.mapAttrs (_: c: c.config.system.build.uploadImage) images;
    };
}
