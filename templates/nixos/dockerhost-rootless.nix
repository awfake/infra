# A host for Docker Compose apps (deploy-app.yml).
{
  config,
  pkgs,
  ...
}:
let
  deployAgent = pkgs.writers.writePython3Bin "dockerhost-deploy-agent" {
    libraries = [ pkgs.python3Packages.pyyaml ];
    flakeIgnore = [ "E501" ];
    makeWrapperArgs = [
      "--prefix"
      "PATH"
      ":"
      (pkgs.lib.makeBinPath [ config.virtualisation.docker.rootless.package ])
    ];
  } (builtins.readFile ./dockerhost-deploy-agent.py);
in
{
  imports = [ ./bare.nix ];

  # Apps are deployed as "deploy" to its own rootless Docker, so a compose file cannot get root on the
  # VM, not even with a privileged container or a mount of /. modules/nixos-dockerhost lets
  # in the key of tofu, and a key per slot, which can only run this.
  environment.systemPackages = [ deployAgent ];

  virtualisation.docker.rootless = {
    enable = true;
    extraPackages = [ pkgs.passt ];
    setSocketVariable = true;
    daemon.settings = {
      log-format = "json";
      log-driver = "journald";
      log-opts = {
        tag = "{{.Name}}";
        labels = "com.docker.compose.project,com.docker.compose.service";
      };
    };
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

  # CPU, memory and network of each container, for servers/ri-monitoring. Behind Caddy, because its own
  # web UI also shows the VM's processes.
  services.cadvisor = {
    enable = true;
    port = 9101;
    extraOptions = [
      "-docker=unix:///run/cadvisor/deploy/docker.sock"
      # Docker's own containerd, which holds the images.
      "-containerd=/run/cadvisor/deploy/docker/containerd/containerd.sock"
      "-docker_only"
      # As often as it is read. By default, it measures idle containers less often.
      "-housekeeping_interval=5s"
      "-allow_dynamic_housekeeping=false"
      "-enable_metrics=cpu,memory,network"
      "-store_container_labels=false"
      "-whitelisted_container_labels=com.docker.compose.project,com.docker.compose.service"
    ];
  };
  systemd.services.cadvisor = {
    serviceConfig.RuntimeDirectory = "cadvisor";
    # It looks for Docker only once, when it starts.
    preStart = ''
      ln -sfn "/run/user/$(id -u deploy)" /run/cadvisor/deploy
      until [ -S /run/cadvisor/deploy/docker.sock ]; do sleep 1; done
    '';
  };
  services.caddy.virtualHosts.":2020".extraConfig = ''
    handle /containers {
      rewrite * /metrics
      reverse_proxy 127.0.0.1:9101
    }
  '';

  # Removes the images of earlier deploys: rootless Docker has no automatic cleanup. A system unit,
  # so a switch starts its timer; a user unit would wait for the next boot. Takes the lock of
  # the deploy agent (dockerhost-deploy-agent.py) alone: a deploy's image has no container between its pull and its start.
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
}
