{
  lib,
  pkgs,
  servers,
  ...
}:
let
  # All of this comes from the other servers: a new server or slot is monitored without a change here.
  slotsOf =
    vm: if lib.pathExists ../${vm}/slots.json then lib.importJSON ../${vm}/slots.json else { };
  slots = lib.concatMap (
    vm:
    lib.mapAttrsToList (slot: s: {
      inherit vm slot;
      inherit (s) domain;
    }) (slotsOf vm)
  ) (lib.attrNames servers);

  # What has a domain but is not a slot, like Grafana.
  otherDomains = lib.subtractLists (map (s: s.domain) slots) (
    lib.concatMap (s: lib.attrNames (s.config.reverseProxy.domains or { })) (lib.attrValues servers)
  );

  vmTargets =
    port:
    map (vm: {
      targets = [ "${vm}.vm.awfake.internal:${toString port}" ];
      labels = { inherit vm; };
    });

  vmDashboard =
    vm:
    let
      template = lib.importJSON ./dashboards/vm.json;
      panels = lib.filter (p: p.title != "Slots" || slotsOf vm != { }) template.panels;
    in
    pkgs.writeText "${vm}.json" (
      lib.replaceStrings [ "@vm@" ] [ vm ] (lib.toJSON (template // { inherit panels; }))
    );
  slotDashboard =
    s:
    pkgs.writeText "slot.json" (
      lib.replaceStrings [ "@vm@" "@slot@" "@domain@" ] [ s.vm s.slot s.domain ] (
        lib.readFile ./dashboards/slot.json
      )
    );
  dashboards = pkgs.linkFarm "dashboards" (
    {
      "status.json" = ./dashboards/status.json;
    }
    // lib.mapAttrs' (vm: _: lib.nameValuePair "${vm}.json" (vmDashboard vm)) servers
    // lib.listToAttrs (map (s: lib.nameValuePair "${s.vm}_${s.slot}.json" (slotDashboard s)) slots)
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
        static_configs = vmTargets 9100 (lib.attrNames servers);
      }
      {
        job_name = "process";
        scrape_interval = "5s";
        static_configs = vmTargets 9256 (lib.attrNames servers);
      }
      {
        job_name = "caddy";
        scrape_interval = "5s";
        static_configs = vmTargets 2020 (lib.attrNames servers);
      }
      {
        job_name = "container";
        scrape_interval = "5s";
        metrics_path = "/containers";
        static_configs = vmTargets 2020 (lib.unique (map (s: s.vm) slots));
      }
      {
        job_name = "app";
        metrics_path = "/probe";
        params.module = [ "http" ];
        static_configs =
          map (s: {
            targets = [ s.domain ];
            labels = {
              inherit (s) vm slot;
              app = "${s.vm} / ${s.slot}";
            };
          }) slots
          ++ map (domain: {
            targets = [ domain ];
            labels.app = domain;
          }) otherDomains;
        # Prometheus asks the blackbox exporter, which makes the request to the app.
        relabel_configs = [
          {
            source_labels = [ "__address__" ];
            target_label = "__param_target";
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
    declarativePlugins = with pkgs.grafanaPlugins; [
      prometheus
      victoriametrics-logs-datasource
    ];
    settings = {
      server.domain = "grafana.awfake.internal";
      # No accounts: NetBird decides who gets here, and dashboards are provisioned from dashboards/.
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
        {
          name = "VictoriaLogs";
          uid = "victorialogs";
          type = "victoriametrics-logs-datasource";
          url = "http://logs.awfake.internal";
        }
      ];
      dashboards.settings.providers = [ { options.path = dashboards; } ];
    };
  };

  reverseProxy.domains."grafana.awfake.internal" = 3000;
}
