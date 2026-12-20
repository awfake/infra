# Sentry, for the errors of the apps. Its own Docker Compose setup ("self-hosted") as it is: dozens of
# services that its install script sets up, migrates and upgrades, which no NixOS module covers.
{ pkgs, ... }:
let
  version = "26.12.1";
  src = pkgs.fetchFromGitHub {
    owner = "getsentry";
    repo = "self-hosted";
    rev = version;
    hash = "sha256-vHPDeq80DTjW4+XA/TK/tD/iIYa58bDOqesweaLifWE=";
  };
  # .env.custom takes the place of .env, so it is .env with these values changed.
  env = {
    # Only errors: traces, profiles, replays and the rest need twice the memory.
    COMPOSE_PROFILES = "errors-only";
    SENTRY_BIND = "127.0.0.1:9000";
    SENTRY_EVENT_RETENTION_DAYS = "30";
  };
in
{
  virtualisation.docker = {
    enable = true;
    daemon.settings = {
      log-format = "json";
      log-driver = "journald";
      log-opts.tag = "{{.Name}}";
    };
  };

  # Installs Sentry on the first start and after a change of version, which takes many minutes. Then
  # Docker starts the containers itself, also after a reboot.
  systemd.services.sentry = {
    wantedBy = [ "multi-user.target" ];
    requires = [ "docker.service" ];
    after = [
      "docker.service"
      "network-online.target"
    ];
    wants = [ "network-online.target" ];
    path = with pkgs; [
      bash
      coreutils
      curl
      docker
      findutils
      gawk
      gnugrep
      gnused
      jq
      openssl
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      TimeoutStartSec = "1h";
      StateDirectory = "sentry";
      WorkingDirectory = "/var/lib/sentry";
    };
    script = ''
      # The release's files, next to those its install made from the examples (with the secret key).
      cp -rT ${src} .
      chmod -R u+w .
      sed ${
        toString (pkgs.lib.mapAttrsToList (k: v: "-e 's|^${k}=.*|${k}=${v}|'") env)
      } .env >.env.custom

      if [ ! -e sentry/config.yml ]; then
        cp sentry/config.example.yml sentry/config.yml
        # For the links in Sentry, like the DSNs of the projects.
        echo "system.url-prefix: 'http://sentry.awfake.internal'" >>sentry/config.yml
      fi

      if [ "$(cat .installed 2>/dev/null)" != ${version} ]; then
        # The install wants AVX2, which the VMs' CPU type lacks, but ClickHouse only needs SSE 4.2.
        bash install.sh --skip-user-creation --no-report-self-hosted-issues --skip-commit-check \
          --skip-sse42-requirements --apply-automatic-config-updates
        echo ${version} >.installed
      fi
      docker compose --env-file .env.custom up --detach
    '';
  };

  reverseProxy.domains."sentry.awfake.internal" = 9000;
}
