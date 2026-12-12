{ config, ... }:
{
  imports = [
    ../../templates/nixos-onprem/configuration.nix
    ../../templates/nixos/dockerhost-rootless.nix
    ../../templates/nixos/reverse-proxy.nix
  ];

  deploy.slots = {
    prod = {
      repo = "ri-www";
      port = 8080;
      tags = "v*";
      reviewers = [ "adamwych" ];
    };
  };

  reverseProxy.domains = {
    "ri-www.awfake.internal" = config.deploy.slots.prod.port;
  };
}
