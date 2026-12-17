{
  lib,
  pkgs,
  servers,
  ...
}:
let
  # Both lists come from the other servers: a new server or slot is monitored without a change here.
  vmTargets =
    port:
    lib.mapAttrsToList (vm: _: {
      targets = [ "${vm}.vm.awfake.internal:${toString port}" ];
      labels = { inherit vm; };
    }) servers;
  appDomains = lib.concatMap (s: lib.attrNames (s.config.reverseProxy.domains or { })) (
    lib.attrValues servers
  );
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
        # Short, to show spikes.
        scrape_interval = "5s";
        static_configs = vmTargets 9100;
      }
      {
        job_name = "caddy";
        scrape_interval = "5s";
        static_configs = vmTargets 2020;
      }
      {
        job_name = "app";
        metrics_path = "/probe";
        params.module = [ "http" ];
        static_configs = [ { targets = appDomains; } ];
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
          # The scrape interval of the VMs, from which Grafana picks the range of a rate.
          jsonData.timeInterval = "5s";
        }
      ];
      dashboards.settings.providers = [ { options.path = ./dashboards; } ];
    };
  };

  reverseProxy.domains."grafana.awfake.internal" = 3000;
}
