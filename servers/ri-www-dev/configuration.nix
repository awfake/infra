{
  imports = [
    ../../templates/nixos-onprem/configuration.nix
    ../../templates/nixos/dockerhost-rootless.nix
  ];

  deploy.slots = {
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
    staging = {
      repo = "ri-www";
      port = 8084;
    };
  };
}
