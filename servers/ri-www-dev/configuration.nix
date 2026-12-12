{ config, ... }:
{
  imports = [
    ../../templates/nixos-onprem/configuration.nix
    ../../templates/nixos/dockerhost-rootless.nix
    ../../templates/nixos/reverse-proxy.nix
  ];

  deploy.slots = {
    dev1 = {
      repo = "ri-www";
      port = 8080;
    };
    staging = {
      repo = "ri-www";
      port = 8084;
    };
  };

  reverseProxy.domains = {
    "dev1.ri-www.awfake.internal" = config.deploy.slots.dev1.port;
    "staging.ri-www.awfake.internal" = config.deploy.slots.staging.port;
  };
}
