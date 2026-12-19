# The logs again, to the SigNoz of servers/ri-monitoring (signoz.nix). A journald source of its own:
# the one of bare.nix waits until every sink it feeds has its logs, so SigNoz being down would hold
# back the logs to VictoriaLogs too.
{ ... }:
{
  services.vector.settings = {
    sources.journald_signoz.type = "journald";
    transforms.parse_signoz = {
      type = "remap";
      inputs = [ "journald_signoz" ];
      source = builtins.readFile ./vector-journald.vrl + builtins.readFile ./vector-signoz.vrl;
    };
    sinks.signoz = {
      type = "http";
      inputs = [ "parse_signoz" ];
      uri = "http://signoz-ingest.awfake.internal/";
      # A JSON array of the logs.
      encoding.codec = "json";
      compression = "gzip";
    };
  };
}
