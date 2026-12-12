{
  imports = [
    ../../templates/nixos-onprem/configuration.nix
    ../../templates/nixos/dockerhost-rootless.nix
  ];

  deploy.slots = {
    prod = {
      repo = "ri-www";
      port = 8080;
      tags = "v*";
      reviewers = [ "adamwych" ];
    };
  };
}
