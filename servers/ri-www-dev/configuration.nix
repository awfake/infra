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
    dev2 = {
      repo = "ri-www";
      port = 8081;
    };
    dev3 = {
      repo = "ri-www";
      port = 8082;
    };
    dev4 = {
      repo = "ri-www";
      port = 8083;
    };
    dev5 = {
      repo = "ri-www";
      port = 8085;
    };
    staging = {
      repo = "ri-www";
      port = 8084;
    };
  };

  reverseProxy.domains = {
    "dev1.ri-www.awfake.internal" = config.deploy.slots.dev1.port;
    "dev2.ri-www.awfake.internal" = config.deploy.slots.dev2.port;
    "dev3.ri-www.awfake.internal" = config.deploy.slots.dev3.port;
    "dev4.ri-www.awfake.internal" = config.deploy.slots.dev4.port;
    "dev5.ri-www.awfake.internal" = config.deploy.slots.dev5.port;
    "staging.ri-www.awfake.internal" = config.deploy.slots.staging.port;
  };
}
