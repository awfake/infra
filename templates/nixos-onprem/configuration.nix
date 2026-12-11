{ config, modulesPath, pkgs, ... }:
{
  imports = [
    ../nixos/bare.nix
    "${modulesPath}/virtualisation/proxmox-image.nix"
  ];

  system.build.uploadImage = pkgs.runCommand "nixos-onprem.qcow2" { } ''
    ${pkgs.qemu-utils}/bin/qemu-img convert -c -O qcow2 ${config.system.build.cloudImage}/${config.image.baseName}.img $out
  '';
}
