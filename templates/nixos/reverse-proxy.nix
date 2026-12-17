# Serves local ports on port 80 by domain name. HTTP only: TLS ends in front of the VM, if anywhere.
{ config, lib, ... }:
{
  options.reverseProxy.domains = lib.mkOption {
    description = "Domain name => the local port it goes to.";
    type = lib.types.attrsOf lib.types.port;
    default = { };
  };

  config.services.caddy = {
    enable = true;
    # Request counts per domain.
    globalConfig = ''
      metrics {
        per_host
      }
    '';
    virtualHosts =
      lib.mapAttrs' (
        domain: port:
        lib.nameValuePair "http://${domain}" { extraConfig = "reverse_proxy 127.0.0.1:${toString port}"; }
      ) config.reverseProxy.domains
      // {
        # What servers/ri-monitoring reads.
        ":2020" = {
          logFormat = null;
          extraConfig = "metrics /metrics";
        };
      };
  };
}
