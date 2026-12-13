# VictoriaLogs: every server's logs (templates/nixos/bare.nix), with its web UI at
# http://logs.awfake.internal/select/vmui
{ ... }:
{
  imports = [
    ../../templates/nixos-onprem/configuration.nix
    ../../templates/nixos/reverse-proxy.nix
  ];

  services.victorialogs = {
    enable = true;
    # Only through the reverse proxy, which gives it its domain.
    listenAddress = "127.0.0.1:9428";
    extraOptions = [
      "-retentionPeriod=30d"
      # Drops the oldest days early rather than fill the disk.
      "-retention.maxDiskUsagePercent=80"
      "-journald.streamFields=_HOSTNAME,_SYSTEMD_UNIT,CONTAINER_NAME"
    ];
  };

  reverseProxy.domains."logs.awfake.internal" = 9428;
}
