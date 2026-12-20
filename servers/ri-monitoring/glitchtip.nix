# GlitchTip, for the errors of the apps. It takes Sentry's SDKs, but needs only Postgres and Valkey.
{ pkgs, ... }:
let
  secretFile = "/var/lib/glitchtip-secret/env";
in
{
  services.glitchtip = {
    enable = true;
    settings = {
      GLITCHTIP_DOMAIN = "http://glitchtip.awfake.internal";
      ALLOWED_HOSTS = "glitchtip.awfake.internal";
      ENABLE_USER_REGISTRATION = true;
    };
    environmentFiles = [ secretFile ];
  };

  # SECRET_KEY, made once on the VM. It signs the sessions, so it must not change.
  systemd.services.glitchtip-secret = {
    requiredBy = [ "glitchtip.service" ];
    before = [ "glitchtip.service" ];
    path = [ pkgs.openssl ];
    serviceConfig = {
      Type = "oneshot";
      StateDirectory = "glitchtip-secret";
      StateDirectoryMode = "0700";
      UMask = "0077";
    };
    script = ''[ -e ${secretFile} ] || echo "SECRET_KEY=$(openssl rand -hex 32)" >${secretFile}'';
  };

  reverseProxy.domains."glitchtip.awfake.internal" = 8000;
}
