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

  # A dashboard in dashboards/ lists the widgets it shows, from widgets/, and where. Panels that
  # only it shows are in it as they are.
  dashboard =
    file:
    let
      template = lib.importJSON file;
      panels = map (
        p:
        if p ? widget then
          lib.importJSON ./widgets/${p.widget}.json // lib.removeAttrs p [ "widget" ]
        else
          p
      ) template.panels;
    in
    pkgs.writeText (baseNameOf file) (lib.toJSON (template // { inherit panels; }));
  dashboards = pkgs.linkFarm "dashboards" (
    lib.mapAttrs (f: _: dashboard ./dashboards/${f}) (builtins.readDir ./dashboards)
  );
in
{
  imports = [
    ../../templates/nixos-onprem/configuration.nix
    ../../templates/nixos/reverse-proxy.nix
    ./glitchtip.nix
  ];

  services.victoriametrics = {
    enable = true;
    # Only through the reverse proxy, which gives it its domain.
    listenAddress = "127.0.0.1:8428";
    # vmagent sends late data after a NetBird outage, which the query cache would not show.
    extraOptions = [
      "-search.disableCache"
      "-loggerFormat=json"
    ];
    prometheusConfig.global.scrape_interval = "30s";

    # The VMs send their own metrics (templates/nixos/bare.nix). Only the apps are read from here.
    prometheusConfig.scrape_configs = [
      {
        # A VM that is down sends nothing, so only a read from here can tell it is down.
        job_name = "health";
        scrape_interval = "5s";
        static_configs = map (vm: {
          targets = [ "${vm}.vm.awfake.internal:9100" ];
          labels = { inherit vm; };
        }) (lib.attrNames servers);
        # Only `up` is kept: the VM already sends these metrics.
        metric_relabel_configs = [
          {
            action = "drop";
            source_labels = [ "__name__" ];
            regex = ".+";
          }
        ];
      }
      {
        job_name = "app";
        metrics_path = "/probe";
        params.module = [ "http" ];
        static_configs =
          map (s: {
            targets = [ s.domain ];
            labels = {
              # The slot dashboard picks the domain by it.
              inherit (s) vm slot domain;
              app = "${s.vm} / ${s.slot}";
            };
          }) slots
          ++ map (domain: {
            targets = [ domain ];
            labels.app = domain;
          }) otherDomains;
        # VictoriaMetrics asks the blackbox exporter, which makes the request to the app.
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
      {
        # The URL comes from CI, which Nix cannot read, so tofu writes the target (main.tf).
        job_name = "netbird";
        file_sd_configs = [ { files = [ "/var/lib/netbird-metrics/targets.json" ]; } ];
      }
    ];
  };

  services.prometheus.exporters.blackbox = {
    enable = true;
    listenAddress = "127.0.0.1";
    configFile = pkgs.writeText "blackbox.yml" "modules: { http: { prober: http } }";
    extraFlags = [ "--log.format=json" ];
  };

  services.grafana = {
    enable = true;
    declarativePlugins = with pkgs.grafanaPlugins; [
      victoriametrics-metrics-datasource
      victoriametrics-logs-datasource
    ];
    settings = {
      server.domain = "grafana.awfake.internal";
      # No accounts: NetBird decides who gets here. Editors, so that people can make dashboards of
      # their own, from the widgets (main.tf) too. Provisioned dashboards stay read-only.
      "auth.anonymous" = {
        enabled = true;
        org_role = "Editor";
      };
      # Only for tofu (main.tf), which also makes the password.
      security.admin_password = "$__file{/run/credentials/grafana.service/admin-password}";
      # Required, but it only encrypts data source passwords, and there are none.
      security.secret_key = "unused";
      dashboards.default_home_dashboard_path = "${dashboard ./dashboards/system-summary.json}";
      "log.console".format = "json";
    };
    provision = {
      datasources.settings.datasources = [
        {
          name = "VictoriaMetrics";
          uid = "victoriametrics";
          type = "victoriametrics-metrics-datasource";
          url = "http://127.0.0.1:8428";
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
      # Seen only in Grafana, under Alerting: nothing sends them anywhere yet.
      alerting.rules.settings = {
        apiVersion = 1;
        groups = [
          {
            orgId = 1;
            name = "VMs";
            folder = "Alerts";
            interval = "1m";
            rules = [
              {
                uid = "disk-full";
                title = "Disk over 80%";
                condition = "B";
                data = [
                  {
                    refId = "A";
                    datasourceUid = "victoriametrics";
                    relativeTimeRange = {
                      from = 600;
                      to = 0;
                    };
                    # One alert per VM.
                    model = {
                      refId = "A";
                      instant = true;
                      expr = ''1 - node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"}'';
                    };
                  }
                  {
                    refId = "B";
                    datasourceUid = "__expr__";
                    model = {
                      refId = "B";
                      type = "threshold";
                      expression = "A";
                      conditions = [
                        {
                          evaluator = {
                            type = "gt";
                            params = [ 0.8 ];
                          };
                        }
                      ];
                    };
                  }
                ];
                for = "5m";
                # A VM that is down shows on the status dashboard instead.
                noDataState = "OK";
                execErrState = "Error";
                annotations.summary = "{{ $labels.vm }}: disk {{ humanizePercentage $values.A.Value }} full";
              }
            ];
          }
        ];
      };
    };
  };

  # Tofu puts the password there after the switch, and then starts Grafana.
  systemd.services.grafana = {
    unitConfig.ConditionPathExists = "/var/lib/grafana-admin/password";
    serviceConfig.LoadCredential = "admin-password:/var/lib/grafana-admin/password";
  };

  reverseProxy.domains."grafana.awfake.internal" = 3000;
  reverseProxy.domains."metrics.awfake.internal" = 8428;
}
