{ config, pkgs, ... }:
let
  # Also in main.tf, for the header of openobserve-ingest. OpenObserve takes no top-level domain
  # longer than 6 letters.
  email = "admin@openobserve.local";
  ingest = "http://openobserve-ingest.awfake.internal/api/default/prometheus/api/v1/write";
in
{
  virtualisation.oci-containers.containers.openobserve = {
    image = "docker.io/openobserve/openobserve:v1.2.0";
    environment = {
      ZO_HTTP_ADDR = "127.0.0.1";
      ZO_GRPC_ADDR = "127.0.0.1";
      ZO_DATA_DIR = "/data";
      ZO_ROOT_USER_EMAIL = email;
      ZO_WEB_URL = "http://openobserve.awfake.internal";
      ZO_COMPACT_DATA_RETENTION_DAYS = "30";
      ZO_LOG_JSON_FORMAT = "true";
      # Sends usage to OpenObserve.
      ZO_TELEMETRY = "false";
    };
    # ZO_ROOT_USER_PASSWORD, from tofu (main.tf). Only the first start reads it, to make the user.
    environmentFiles = [ "/var/lib/openobserve-admin/env" ];
    volumes = [ "/var/lib/openobserve:/data" ];
    extraOptions = [ "--network=host" ];
  };

  # Tofu puts the password there after the switch, and then starts it.
  systemd.services.podman-openobserve.unitConfig.ConditionPathExists = "/var/lib/openobserve-admin/env";
  systemd.tmpfiles.rules = [ "d /var/lib/openobserve 0700 root root -" ];

  # What VictoriaMetrics reads from here: the apps and the health of the VMs. The VMs send the rest
  # (templates/nixos/openobserve.nix).
  systemd.services.openobserve-scrape = {
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart = toString [
        "${config.services.vmagent.package}/bin/vmagent"
        "-promscrape.config=${
          (pkgs.formats.yaml { }).generate "scrape.yaml" {
            inherit (config.services.victoriametrics.prometheusConfig) global scrape_configs;
          }
        }"
        "-remoteWrite.url=${ingest}"
        "-remoteWrite.tmpDataPath=%S/openobserve-scrape"
        "-remoteWrite.maxDiskUsagePerURL=1GB"
        "-httpListenAddr=127.0.0.1:8430"
        "-loggerFormat=json"
      ];
      DynamicUser = true;
      StateDirectory = "openobserve-scrape";
      Restart = "always";
    };
  };

  reverseProxy.domains."openobserve.awfake.internal" = 5080;
  # OPENOBSERVE_AUTH, from tofu (main.tf).
  systemd.services.caddy.serviceConfig.EnvironmentFile = "-/var/lib/openobserve-admin/env";
  # Where the VMs send their logs and metrics. It adds the root user's password, so it lets through
  # only what they send. Not in reverseProxy.domains, whose domains the "app" job probes.
  services.caddy.virtualHosts."http://openobserve-ingest.awfake.internal".extraConfig = ''
    @ingest path /api/default/default/_json /api/default/prometheus/api/v1/write
    handle @ingest {
      reverse_proxy 127.0.0.1:5080 {
        header_up Authorization "Basic {env.OPENOBSERVE_AUTH}"
      }
    }
    handle {
      respond 404
    }
  '';
}
