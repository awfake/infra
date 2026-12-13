{ lib, ... }:
{
  imports = [
    ../../templates/nixos-onprem/configuration.nix
    ../../templates/nixos/dockerhost-rootless.nix
    ../../templates/nixos/reverse-proxy.nix
  ];

  reverseProxy.domains = lib.mapAttrs' (_: slot: lib.nameValuePair slot.domain slot.port) (
    lib.importJSON ./slots.json
  );
}
