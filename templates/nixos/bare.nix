{
  config,
  lib,
  modulesPath,
  server,
  ...
}:
{
  imports = [
    "${modulesPath}/profiles/minimal.nix"
    ./signoz-logs.nix
    ./openobserve.nix
  ];

  # --- Authentication
  services.openssh.settings = {
    PasswordAuthentication = false;
  };
  # Don't respect authorized_keys from users' /home directories.
  services.openssh.authorizedKeysInHomedir = false;
  services.openssh.hostKeys = [
    {
      type = "ed25519";
      path = "/etc/ssh/ssh_host_ed25519_key";
    }
  ];
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./root-key.pub ];

  services.cloud-init.settings = {
    ssh_deletekeys = false;
    ssh_genkeytypes = [ ];
  };

  security.sudo.enable = false;

  # We use cloud provider's firewall instead.
  networking.firewall.enable = false;

  # --- Rescue
  # If the system fails to boot (e.g. after a kernel update), it will restart and boot into
  # last known working state.
  boot.loader.grub.default = "saved";
  boot.kernelParams = [
    "panic=1"
    "boot.panic_on_fail" # Disable rescue shell, because we don't have physical access to the server.
  ];

  system.disableInstallerTools = true;
  boot.enableContainers = false;
  nix.gc = {
    automatic = true;
    options = "--delete-older-than 14d";
  };

  # The default soft limit of 1024 open files is too low for busy apps and databases. The user
  # manager is for the containers of rootless Docker.
  systemd.settings.Manager.DefaultLimitNOFILE = 1048576;
  systemd.user.settings.Manager.DefaultLimitNOFILE = 1048576;
  # SSH and console logins. In limits.conf, "*" does not include root.
  security.pam.loginLimits =
    map
      (domain: {
        inherit domain;
        type = "-";
        item = "nofile";
        value = "1048576";
      })
      [
        "*"
        "root"
      ];

  # --- NetBird
  services.netbird = {
    enable = true;
    clients.default.login = {
      enable = true;
      setupKeyFile = "/var/lib/netbird-join/setup-key";
    };
    clients.default.environment.NB_LOG_FORMAT = "json";
  };
  systemd.services.netbird-login = {
    # Only join if the setup key file is on the VM.
    # During the very first boot, it obviously won't be there because we didn't have a
    # chance to upload it, yet.
    unitConfig.ConditionPathExists = "/var/lib/netbird-join/setup-key";
    serviceConfig.EnvironmentFile = "-/var/lib/netbird-join/env";
    # A oneshot unit has no start timeout, and its wait for the daemon has no limit either, so tofu,
    # which restarts this unit, would wait forever.
    serviceConfig.TimeoutStartSec = "2min";
  };

  # --- Logging
  services.vector = {
    enable = server != null;
    journaldAccess = true;
    settings = {
      data_dir = "/var/lib/vector";
      sources.journald = {
        type = "journald";
      };
      transforms.parse = {
        type = "remap";
        inputs = [ "journald" ];
        source = builtins.readFile ./vector-journald.vrl;
      };
      sinks.victorialogs = {
        type = "http";
        inputs = [ "parse" ];
        uri = "http://logs.awfake.internal/insert/jsonline?_stream_fields=host,_SYSTEMD_UNIT,CONTAINER_NAME&_msg_field=message&_time_field=timestamp";
        encoding.codec = "json";
        framing.method = "newline_delimited";
        compression = "gzip";
        # Moves the journal checkpoint only after the logs server has the entries, so none are
        # lost while it is unreachable.
        acknowledgements.enabled = true;
      };
    };
  };
  systemd.services.vector.environment.VECTOR_LOG_FORMAT = "json";

  # --- Monitoring
  # Sends the metrics to servers/ri-monitoring, and keeps them on disk while NetBird is down.
  services.vmagent = {
    enable = server != null;
    remoteWrite.url = "http://metrics.awfake.internal/api/v1/write";
    extraArgs = [
      "-httpListenAddr=127.0.0.1:8429"
      "-remoteWrite.maxDiskUsagePerURL=1GB"
      "-loggerFormat=json"
    ];
    prometheusConfig = {
      # Short, to show spikes.
      global.scrape_interval = "5s";
      global.external_labels.vm = server;
      scrape_configs =
        let
          job = job_name: target: {
            inherit job_name;
            static_configs = [ { targets = [ target ]; } ];
          };
        in
        [
          (job "vm" "127.0.0.1:9100")
          (job "process" "127.0.0.1:9256")
        ]
        ++ lib.optional config.services.caddy.enable (job "caddy" "127.0.0.1:2020")
        ++ lib.optional config.services.cadvisor.enable (
          job "container" "127.0.0.1:2020" // { metrics_path = "/containers"; }
        );
    };
  };
  # servers/ri-monitoring also reads it on port 9100, over NetBird, to know the VM is up.
  services.prometheus.exporters.node = {
    enable = true;
    extraFlags = [ "--log.format=json" ];
  };
  # CPU per process. Without a rule, the exporter tracks no process at all.
  services.prometheus.exporters.process = {
    enable = true;
    settings.process_names = [
      {
        name = "{{.Comm}}";
        cmdline = [ ".+" ];
      }
    ];
  };

  # Change it in `flake.nix`, not here!
  system.stateVersion = "26.05";
}
