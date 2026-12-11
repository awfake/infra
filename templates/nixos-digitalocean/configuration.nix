{ config, modulesPath, pkgs, ... }:
{
  imports = [
    ../nixos/bare.nix
    "${modulesPath}/virtualisation/digital-ocean-image.nix"
  ];

  virtualisation.digitalOcean = {
    rebuildFromUserData = false;
    setSshKeys = false;
  };

  services.cloud-init.enable = true;
  services.cloud-init.settings.datasource_list = [ "DigitalOcean" ];

  system.build.uploadImage = pkgs.runCommand config.image.fileName { } ''
    ln -s ${config.system.build.digitalOceanImage}/${config.image.fileName} $out
  '';
}
