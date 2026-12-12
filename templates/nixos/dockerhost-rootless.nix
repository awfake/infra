# A host for Docker Compose apps (deploy-app.yml).
{
  config,
  pkgs,
  ...
}:
{
  imports = [ ./bare.nix ];

  config = {
    # Apps are deployed as "deploy" to its own rootless Docker, so a compose file cannot get root on the
    # VM, not even with a privileged container or a mount of /. The VM module gives "deploy" its SSH key.
    virtualisation.docker.rootless = {
      enable = true;
      extraPackages = [ pkgs.passt ];
      setSocketVariable = true;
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

    # Removes the images of earlier deploys: rootless Docker has no automatic cleanup. A system unit,
    # so a switch starts its timer; a user unit would wait for the next boot. Takes the lock of
    # deploy-app.yml alone: a deploy's image has no container between its pull and its start.
    systemd.services.docker-image-prune = {
      startAt = "hourly";
      path = [
        config.virtualisation.docker.rootless.package
        pkgs.util-linux
      ];
      serviceConfig = {
        Type = "oneshot";
        User = "deploy";
      };
      script = ''
        dir=/run/user/$(id -u)
        export DOCKER_HOST=unix://$dir/docker.sock
        exec flock "$dir" docker image prune -af
      '';
    };

    # Each provider filters traffic in front of the VM: the on-prem LAN, a cloud firewall.
    networking.firewall.enable = false;
  };
}
