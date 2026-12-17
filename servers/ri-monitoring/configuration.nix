{
  lib,
  pkgs,
  servers,
  ...
}:
let
  # Server name => the domains it serves. A new server or slot is monitored without a change here.
  domains = lib.mapAttrs (_: s: lib.attrNames s.config.reverseProxy.domains) servers;
in
{
  imports = [
    ../../templates/nixos-onprem/configuration.nix
    ../../templates/nixos/reverse-proxy.nix
  ];

  services.prometheus = {
    enable = true;
    listenAddress = "127.0.0.1";
    globalConfig.scrape_interval = "30s";

    scrapeConfigs = [
      {
        job_name = "vm";
        # VMs have no domain of their own, but each domain of a server resolves to its VM.
        static_configs = lib.mapAttrsToList (vm: ds: {
          targets = [ "${lib.head ds}:9100" ];
          labels = { inherit vm; };
        }) domains;
      }
      {
        job_name = "app";
        metrics_path = "/probe";
        params.module = [ "http" ];
        static_configs = [ { targets = lib.concatLists (lib.attrValues domains); } ];
        # Prometheus asks the blackbox exporter, which makes the request to the app.
        relabel_configs = [
          {
            source_labels = [ "__address__" ];
            target_label = "__param_target";
          }
          {
            source_labels = [ "__address__" ];
            target_label = "app";
          }
          {
            target_label = "__address__";
            replacement = "127.0.0.1:9115";
          }
        ];
      }
    ];

    exporters.blackbox = {
      enable = true;
      listenAddress = "127.0.0.1";
      configFile = pkgs.writeText "blackbox.yml" "modules: { http: { prober: http } }";
    };
  };

  services.grafana = {
    enable = true;
    settings = {
      server.domain = "grafana.awfake.internal";
      # No accounts: NetBird decides who gets here, and dashboards are provisioned from this directory.
      "auth.anonymous".enabled = true;
      security.disable_initial_admin_creation = true;
      # Required, but it only encrypts data source passwords, and there are none.
      security.secret_key = "unused";
      dashboards.default_home_dashboard_path = "${./dashboards/status.json}";
    };
    provision = {
      datasources.settings.datasources = [
        {
          name = "Prometheus";
          uid = "prometheus";
          type = "prometheus";
          url = "http://127.0.0.1:9090";
        }
      ];
      dashboards.settings.providers = [ { options.path = ./dashboards; } ];
    };
  };

  reverseProxy.domains."grafana.awfake.internal" = 3000;
}
