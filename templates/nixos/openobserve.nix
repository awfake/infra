# The logs and metrics again, to the OpenObserve of servers/ri-monitoring (openobserve.nix). Through
# openobserve-ingest, which adds the password, so that the VMs do not need it.
{ ... }:
let
  url = "http://openobserve-ingest.awfake.internal/api/default";
in
{
  services.vector.settings = {
    # A journald source of its own, for the reason in signoz-logs.nix.
    sources.journald_openobserve.type = "journald";
    transforms.parse_openobserve = {
      type = "remap";
      inputs = [ "journald_openobserve" ];
      source = builtins.readFile ./vector-journald.vrl + builtins.readFile ./vector-openobserve.vrl;
    };
    sinks.openobserve = {
      type = "http";
      inputs = [ "parse_openobserve" ];
      uri = "${url}/default/_json";
      # A JSON array of the logs.
      encoding.codec = "json";
    };
  };

  # vmagent keeps a disk buffer per URL, so OpenObserve being down does not hold back VictoriaMetrics.
  services.vmagent.extraArgs = [ "-remoteWrite.url=${url}/prometheus/api/v1/write" ];
}
