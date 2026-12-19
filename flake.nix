{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs =
    { nixpkgs, ... }:
    let
      lib = nixpkgs.lib;
      # Directories in dir that have a configuration.nix.
      nixosDirs =
        dir:
        lib.attrNames (
          lib.filterAttrs (n: t: t == "directory" && builtins.pathExists (dir + "/${n}/configuration.nix")) (
            builtins.readDir dir
          )
        );
      system =
        server: modules:
        lib.nixosSystem {
          system = "x86_64-linux";
          inherit modules;
          # servers/ri-monitoring reads from the other servers what it has to monitor.
          # server is null in images: they are not a server yet.
          specialArgs = { inherit servers server; };
        };
      # One image per provider, with only templates/nixos/bare.nix in it.
      images = lib.genAttrs (nixosDirs ./templates) (
        t: system null [ ./templates/${t}/configuration.nix ]
      );
      # What each server's VM runs. Its configuration.nix imports the provider's template.
      servers = lib.genAttrs (nixosDirs ./servers) (s: system s [ ./servers/${s}/configuration.nix ]);
    in
    {
      # modules/nixos switches each VM to the system named after its server.
      nixosConfigurations = images // servers;

      # The disk image to upload, one per template: nix build .#<template>
      packages.x86_64-linux = lib.mapAttrs (_: c: c.config.system.build.uploadImage) images;
    };
}
