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
    # Request counts, which servers/ri-monitoring reads.
    globalConfig = "metrics";
    extraConfig = ''
      :2020 {
        metrics
      }
    '';
    virtualHosts = lib.mapAttrs' (
      domain: port:
      lib.nameValuePair "http://${domain}" { extraConfig = "reverse_proxy 127.0.0.1:${toString port}"; }
    ) config.reverseProxy.domains;
  };
}
