# SigNoz, next to Grafana + VictoriaMetrics + VictoriaLogs, to compare them. It reads the same exporters
# on its own, and gets the logs from a Vector pipeline of its own (templates/nixos/signoz-logs.nix), so
# it can go away again without a change to the rest.
#
# The containers follow SigNoz's own Docker setup (github.com/SigNoz/foundry,
# docs/examples/docker/compose), with SQLite instead of PostgreSQL and the ClickHouse Keeper in
# ClickHouse itself. They use the VM's network, so they listen on 127.0.0.1 where they let us: the VM
# has no firewall.
{
  config,
  lib,
  pkgs,
  servers,
  ...
}:
let
  yaml = pkgs.formats.yaml { };
  clickhouse = "docker.io/clickhouse/clickhouse-server:25.12.5";
  collector = "docker.io/signoz/signoz-otel-collector:v0.144.20";

  # The histogramQuantile function of ClickHouse, which SigNoz's queries use.
  userScripts =
    pkgs.runCommand "signoz-user-scripts"
      {
        src = pkgs.fetchurl {
          url = "https://github.com/SigNoz/signoz/releases/download/histogram-quantile%2Fv0.0.1/histogram-quantile_linux_amd64.tar.gz";
          hash = "sha256-M5lwc+ttgre+Tyf5/I7J4oo5Xg8gZ01dVLsvoop1SI0=";
        };
      }
      "mkdir $out && tar -xzf $src -O histogram-quantile >$out/histogramQuantile && chmod +x $out/histogramQuantile";

  clickhouseConfig = yaml.generate "signoz.yaml" {
    listen_host = "127.0.0.1";
    http_port = 8123;
    tcp_port = 9000;
    # SigNoz's tables are replicated ones, which do not start without it, even with one replica.
    interserver_http_port = 9009;
    interserver_http_host = "127.0.0.1";
    path = "/var/lib/clickhouse/";
    tmp_path = "/var/lib/clickhouse/tmp/";
    user_files_path = "/var/lib/clickhouse/user_files/";
    format_schema_path = "/var/lib/clickhouse/format_schemas/";
    # Not in /var/lib/clickhouse, which the image's entrypoint chowns, and this one is read-only.
    user_scripts_path = "/var/lib/signoz-user-scripts/";
    user_defined_executable_functions_config = "*functions.yaml";
    logger = {
      console = 1;
      level = "information";
      formatting.type = "json";
    };
    # The rest of the VM needs memory too.
    max_server_memory_usage_to_ram_ratio = 0.5;
    # SigNoz's tables are made "ON CLUSTER", which needs a cluster and a Keeper, even for one server.
    display_name = "cluster";
    macros = {
      shard = "00";
      replica = "00";
    };
    remote_servers.cluster.shard = [
      {
        replica = [
          {
            host = "127.0.0.1";
            port = 9000;
          }
        ];
      }
    ];
    distributed_ddl.path = "/clickhouse/task_queue/ddl";
    keeper_server = {
      tcp_port = 9181;
      server_id = 1;
      log_storage_path = "/var/lib/clickhouse/coordination/log";
      snapshot_storage_path = "/var/lib/clickhouse/coordination/snapshots";
      coordination_settings.raft_logs_level = "warning";
      raft_configuration.server = [
        {
          id = 1;
          hostname = "127.0.0.1";
          port = 9234;
        }
      ];
    };
    zookeeper.node = [
      {
        host = "127.0.0.1";
        port = 9181;
      }
    ];
    # ClickHouse's own logs of what it does, kept a day only, as SigNoz does.
    query_log.ttl = "event_date + INTERVAL 1 DAY DELETE";
    query_thread_log.ttl = "event_date + INTERVAL 1 DAY DELETE";
    query_views_log.ttl = "event_date + INTERVAL 1 DAY DELETE";
    query_metric_log.ttl = "event_date + INTERVAL 1 DAY DELETE";
    part_log.ttl = "event_date + INTERVAL 1 DAY DELETE";
    trace_log.ttl = "event_date + INTERVAL 1 DAY DELETE";
    text_log.ttl = "event_date + INTERVAL 1 DAY DELETE";
    metric_log.ttl = "event_date + INTERVAL 1 DAY DELETE";
    asynchronous_metric_log.ttl = "event_date + INTERVAL 1 DAY DELETE";
    latency_log.ttl = "event_date + INTERVAL 1 DAY DELETE";
    error_log.ttl = "event_date + INTERVAL 1 DAY DELETE";
    session_log.ttl = "event_date + INTERVAL 1 DAY DELETE";
    processors_profile_log.ttl = "event_date + INTERVAL 1 DAY DELETE";
    zookeeper_log.ttl = "event_date + INTERVAL 1 DAY DELETE";
    user_directories.users_xml.path = "signoz.yaml";
    profiles.default.log_queries = 1;
    quotas.default.interval.duration = 3600;
    # Only on 127.0.0.1, so no password.
    users.default = {
      password = "";
      networks.ip = "127.0.0.1";
      profile = "default";
      quota = "default";
      access_management = 1;
    };
  };

  clickhouseFunctions = yaml.generate "functions.yaml" {
    functions = {
      type = "executable";
      name = "histogramQuantile";
      command = "./histogramQuantile";
      format = "CSV";
      return_type = "Float64";
      argument = [
        {
          name = "buckets";
          type = "Array(Float64)";
        }
        {
          name = "counts";
          type = "Array(Float64)";
        }
        {
          name = "quantile";
          type = "Float64";
        }
      ];
    };
  };

  # The image adds listen_host 0.0.0.0 in a file of its own; a file of the same name replaces it.
  clickhouseDockerConfig = pkgs.writeText "docker_related_config.xml" "<clickhouse></clickhouse>";

  # The VMs send their metrics to VictoriaMetrics themselves (templates/nixos/bare.nix). SigNoz reads
  # the same exporters over NetBird instead, as often.
  vmJob = job_name: port: metrics_path: vms: {
    inherit job_name metrics_path;
    scrape_interval = "5s";
    static_configs = map (vm: {
      targets = [ "${vm}.vm.awfake.internal:${toString port}" ];
      labels = { inherit vm; };
    }) vms;
  };
  vms = lib.attrNames servers;
  vmsWith = service: lib.filter (vm: servers.${vm}.config.services.${service}.enable) vms;

  collectorConfig = yaml.generate "collector.yaml" {
    receivers = {
      otlp.protocols = {
        grpc.endpoint = "127.0.0.1:4317";
        http.endpoint = "127.0.0.1:4318";
      };
      # From Vector (templates/nixos/signoz-logs.nix).
      "httplogreceiver/json" = {
        endpoint = "127.0.0.1:8082";
        source = "json";
      };
      prometheus.config = {
        global.scrape_interval = "30s";
        scrape_configs = [
          # Not "vm": SigNoz's filters find nothing for a value that is also a label's name.
          (vmJob "node" 9100 "/metrics" vms)
          (vmJob "process" 9256 "/metrics" vms)
          (vmJob "caddy" 2020 "/metrics" (vmsWith "caddy"))
          (vmJob "container" 2020 "/containers" (vmsWith "cadvisor"))
        ]
        # The apps and NetBird, as VictoriaMetrics reads them.
        ++ lib.filter (
          j:
          lib.elem j.job_name [
            "app"
            "netbird"
          ]
        ) config.services.victoriametrics.prometheusConfig.scrape_configs;
      };
    };
    processors = {
      batch = {
        send_batch_size = 50000;
        send_batch_max_size = 55000;
        timeout = "5s";
      };
      "batch/meter" = {
        send_batch_size = 20000;
        send_batch_max_size = 25000;
        timeout = "5s";
      };
      "signozspanmetrics/delta" = {
        metrics_exporter = "signozclickhousemetrics";
        metrics_flush_interval = "60s";
        latency_histogram_buckets = [
          "100us"
          "1ms"
          "2ms"
          "6ms"
          "10ms"
          "50ms"
          "100ms"
          "250ms"
          "500ms"
          "1000ms"
          "1400ms"
          "2000ms"
          "5s"
          "10s"
          "20s"
          "40s"
          "60s"
        ];
        dimensions_cache_size = 100000;
        dimensions = [
          {
            name = "service.namespace";
            default = "default";
          }
          {
            name = "deployment.environment";
            default = "default";
          }
          { name = "signoz.collector.id"; }
          { name = "service.version"; }
        ];
        aggregation_temporality = "AGGREGATION_TEMPORALITY_DELTA";
        enable_exp_histogram = true;
      };
      # Not the severity: it would take the raw level of the message (Information, "info", ...) over the
      # one Vector sends, which templates/nixos/vector-signoz.vrl makes the same for all.
      signozlogsnormalizer = {
        severity_text.enabled = false;
        severity_number.enabled = false;
      };
      signozspanmapper.groups = [ ];
      # Also drops what Vector reads of the journal the first time, if it is older than SigNoz keeps.
      "filter/drop_stale" = {
        error_mode = "ignore";
        logs.log_record = [
          ''time_unix_nano != 0 and time < Now() - Duration("360h")''
          ''time_unix_nano == 0 and observed_time_unix_nano != 0 and observed_time < Now() - Duration("360h")''
        ];
        metrics.datapoint = [ ''time_unix_nano != 0 and time < Now() - Duration("360h")'' ];
        traces.span = [ ''start_time_unix_nano != 0 and start_time < Now() - Duration("360h")'' ];
      };
    };
    connectors.signozmeter = {
      metrics_flush_interval = "1h";
      dimensions = [
        { name = "service.name"; }
        { name = "deployment.environment"; }
        { name = "host.name"; }
      ];
    };
    exporters =
      let
        db = name: "tcp://127.0.0.1:9000/${name}";
      in
      {
        clickhousetraces = {
          datasource = db "signoz_traces";
          low_cardinal_exception_grouping = false;
          use_new_schema = true;
          timeout = "45s";
          sending_queue.enabled = false;
        };
        clickhouselogsexporter = {
          dsn = db "signoz_logs";
          use_new_schema = true;
          timeout = "45s";
          sending_queue.enabled = false;
        };
        signozclickhousemetrics = {
          dsn = db "signoz_metrics";
          timeout = "45s";
          sending_queue.enabled = false;
        };
        signozclickhousemeter = {
          dsn = db "signoz_meter";
          timeout = "45s";
          sending_queue.enabled = false;
        };
        metadataexporter = {
          enabled = true;
          dsn = db "signoz_metadata";
          timeout = "45s";
          cache.provider = "in_memory";
        };
      };
    extensions.signoz_health_check.endpoint = "127.0.0.1:13133";
    service = {
      extensions = [ "signoz_health_check" ];
      telemetry.logs.encoding = "json";
      pipelines = {
        traces = {
          receivers = [ "otlp" ];
          processors = [
            "signozspanmetrics/delta"
            "signozspanmapper"
            "filter/drop_stale"
            "batch"
          ];
          exporters = [
            "clickhousetraces"
            "signozmeter"
            "metadataexporter"
          ];
        };
        metrics = {
          receivers = [
            "otlp"
            "prometheus"
          ];
          processors = [
            "filter/drop_stale"
            "batch"
          ];
          exporters = [
            "signozclickhousemetrics"
            "signozmeter"
            "metadataexporter"
          ];
        };
        logs = {
          receivers = [
            "otlp"
            "httplogreceiver/json"
          ];
          processors = [
            "signozlogsnormalizer"
            "filter/drop_stale"
            "batch"
          ];
          exporters = [
            "clickhouselogsexporter"
            "signozmeter"
            "metadataexporter"
          ];
        };
        "metrics/meter" = {
          receivers = [ "signozmeter" ];
          processors = [ "batch/meter" ];
          exporters = [ "signozclickhousemeter" ];
        };
      };
    };
  };

  # SigNoz changes the collector's config (log pipelines made in its UI) through OpAMP.
  opampConfig = yaml.generate "opamp.yaml" { server_endpoint = "ws://127.0.0.1:4320/v1/opamp"; };
in
{
  virtualisation.oci-containers.containers = {
    signoz-clickhouse = {
      image = clickhouse;
      environment = {
        CLICKHOUSE_CONFIG = "/etc/clickhouse-server/signoz.yaml";
        CLICKHOUSE_SKIP_USER_SETUP = "1";
      };
      volumes = [
        "/var/lib/signoz/clickhouse:/var/lib/clickhouse"
        "${userScripts}:/var/lib/signoz-user-scripts:ro"
        "${clickhouseConfig}:/etc/clickhouse-server/signoz.yaml:ro"
        "${clickhouseFunctions}:/etc/clickhouse-server/functions.yaml:ro"
        "${clickhouseDockerConfig}:/etc/clickhouse-server/config.d/docker_related_config.xml:ro"
      ];
      extraOptions = [ "--network=host" ];
    };

    signoz = {
      image = "docker.io/signoz/signoz:v0.156.0";
      environment = {
        SIGNOZ_TELEMETRYSTORE_PROVIDER = "clickhouse";
        SIGNOZ_TELEMETRYSTORE_CLICKHOUSE_DSN = "tcp://127.0.0.1:9000";
        SIGNOZ_SQLSTORE_PROVIDER = "sqlite";
        SIGNOZ_SQLSTORE_SQLITE_PATH = "/var/lib/signoz/signoz.db";
        SIGNOZ_APISERVER_ADDRESS = "127.0.0.1:8080";
        SIGNOZ_INSTRUMENTATION_METRICS_READERS_PULL_EXPORTER_PROMETHEUS_HOST = "127.0.0.1";
        SIGNOZ_PPROF_ENABLED = "false";
        # Sends usage, with the users' emails, to SigNoz.
        SIGNOZ_STATSREPORTER_ENABLED = "false";
        # No accounts, as in Grafana: NetBird decides who gets here, and every request is the root
        # user's. That also lets tofu in (signoz.tf). Its password is never asked for.
        SIGNOZ_USER_ROOT_ENABLED = "true";
        SIGNOZ_USER_ROOT_EMAIL = "admin@signoz.awfake.internal";
        SIGNOZ_USER_ROOT_PASSWORD = "Unused-impersonation-1";
        SIGNOZ_IDENTN_IMPERSONATION_ENABLED = "true";
        SIGNOZ_IDENTN_TOKENIZER_ENABLED = "false";
        SIGNOZ_IDENTN_APIKEY_ENABLED = "false";
      };
      volumes = [ "/var/lib/signoz/signoz:/var/lib/signoz" ];
      extraOptions = [ "--network=host" ];
      dependsOn = [ "signoz-clickhouse" ];
    };

    # First makes or updates SigNoz's tables. SigNoz does that in a container of its own, once, but
    # the migrations do nothing when the tables are up to date.
    signoz-collector = {
      image = collector;
      entrypoint = "/bin/sh";
      cmd = [
        "-c"
        ''
          /signoz-otel-collector migrate ready &&
          /signoz-otel-collector migrate bootstrap &&
          /signoz-otel-collector migrate sync up &&
          /signoz-otel-collector migrate async up &&
          exec /signoz-otel-collector --config=/etc/collector.yaml --manager-config=/etc/opamp.yaml --copy-path=/var/tmp/collector.yaml
        ''
      ];
      environment = {
        SIGNOZ_OTEL_COLLECTOR_CLICKHOUSE_DSN = "tcp://127.0.0.1:9000";
        SIGNOZ_OTEL_COLLECTOR_TIMEOUT = "10m";
      };
      volumes = [
        "${collectorConfig}:/etc/collector.yaml:ro"
        "${opampConfig}:/etc/opamp.yaml:ro"
        # Of the "netbird" job, from main.tf.
        "/var/lib/netbird-metrics:/var/lib/netbird-metrics:ro"
      ];
      extraOptions = [ "--network=host" ];
      dependsOn = [ "signoz-clickhouse" ];
    };
  };

  systemd.tmpfiles.rules = [
    "d /var/lib/signoz/clickhouse 0700 root root -"
    "d /var/lib/signoz/signoz 0700 root root -"
    "d /var/lib/netbird-metrics 0755 root root -"
  ];

  reverseProxy.domains."signoz.awfake.internal" = 8080;
  # Where the VMs send their logs, and apps could send OTLP. Not in reverseProxy.domains, whose
  # domains the "app" job probes: there is no page here.
  services.caddy.virtualHosts."http://signoz-ingest.awfake.internal".extraConfig = ''
    reverse_proxy /v1/* 127.0.0.1:4318
    reverse_proxy 127.0.0.1:8082
  '';
}
