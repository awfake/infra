# A host for Docker Compose apps (deploy-app.yml).
{
  config,
  lib,
  pkgs,
  ...
}:
{
  imports = [ ./bare.nix ];

  options.deploy.slots = lib.mkOption {
    description = ''
      The compose projects this VM runs. Each one is also a GitHub environment of its app repo,
      <server>-<slot>, which modules/deploy-environment lets deploy here. What is not a slot does not
      run.
    '';
    default = { };
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          repo = lib.mkOption {
            description = "The app repository's name, without the owner.";
            type = lib.types.str;
          };
          port = lib.mkOption {
            description = "Host port of the app. Its compose.yml publishes it as \${PORT}.";
            type = lib.types.port;
          };
          tags = lib.mkOption {
            description = "Let only tags of the app repo that match this pattern deploy here, for example v*.";
            type = lib.types.nullOr lib.types.str;
            default = null;
          };
          reviewers = lib.mkOption {
            description = "GitHub logins. If set, each deploy waits until one of them approves it.";
            type = lib.types.listOf lib.types.str;
            default = [ ];
          };
        };
      }
    );
  };

  config = {
    assertions = [
      {
        assertion = lib.allUnique (lib.mapAttrsToList (_: slot: slot.port) config.deploy.slots);
        message = "deploy.slots: each slot needs its own port.";
      }
    ];

    # Apps are deployed as "deploy" to its own rootless Docker, so a compose file cannot get root on the
    # VM, not even with a privileged container or a mount of /. The VM module gives "deploy" its SSH key.
    virtualisation.docker.rootless = {
      enable = true;
      extraPackages = [ pkgs.passt ];
    };
    # The default port forwarding hides the client's IP from containers. RootlessKit 3 fixes that, but
    # nixpkgs ships 2.x; until then pasta is the fast mode that keeps the IP (Docker calls it experimental).
    systemd.user.services.docker.environment = {
      DOCKERD_ROOTLESS_ROOTLESSKIT_NET = "pasta";
      DOCKERD_ROOTLESS_ROOTLESSKIT_PORT_DRIVER = "implicit";
    };
    users.users.deploy = {
      isNormalUser = true;
      # Starts the user's Docker, and so the containers, at boot without a login.
      linger = true;
    };

    # Each provider filters traffic in front of the VM: the on-prem LAN, a cloud firewall.
    networking.firewall.enable = false;
  };
}
