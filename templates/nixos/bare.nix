{ modulesPath, ... }:
{
  imports = [ "${modulesPath}/profiles/minimal.nix" ];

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

  # --- NetBird
  services.netbird = {
    enable = true;
    clients.default.login = {
      enable = true;
      setupKeyFile = "/var/lib/netbird-join/setup-key";
    };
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
  services.journald.upload = {
    enable = true;
    settings.Upload.URL = "http://logs.awfake.internal:80/insert/journald"; # Do not remove the port.
  };
  # The logs server is only reachable over NetBird.
  systemd.services.systemd-journal-upload = {
    wantedBy = [ "netbird-login.service" ];
    after = [ "netbird-login.service" ];
    unitConfig.ConditionPathExists = "/var/lib/netbird-join/setup-key";
  };

  # --- Monitoring
  # servers/ri-monitoring reads it on port 9100, over NetBird.
  services.prometheus.exporters.node.enable = true;
  # CPU per process, read on port 9256. Without a rule, the exporter tracks no process at all.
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
