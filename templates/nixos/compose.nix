# Runs Docker Compose projects as systemd services: ri.compose.<project> = ./compose/<project>;
# Each project is a directory with a compose.yml (plus any .env or config files it references).
# Several unrelated projects can share one server.
{
  config,
  lib,
  ...
}:
let
  docker = "${config.virtualisation.docker.package}/bin/docker";
in
{
  options.ri.compose = lib.mkOption {
    type = lib.types.attrsOf lib.types.path;
    default = { };
    description = "Compose projects to run, by project name.";
  };

  config.environment.etc = lib.mapAttrs' (
    name: path: lib.nameValuePair "compose/${name}" { source = path; }
  ) config.ri.compose;

  config.systemd.services = lib.mapAttrs' (
    name: path:
    lib.nameValuePair "compose-${name}" {
      wantedBy = [ "multi-user.target" ];
      after = [ "docker.service" ];
      requires = [ "docker.service" ];
      # A changed project is reloaded, not restarted: `up` only recreates the containers that changed.
      # NixOS restarts a unit when anything but its reload triggers changes, so the unit must not
      # name the store path directly.
      reloadTriggers = [ "${path}" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        WorkingDirectory = "/etc/compose/${name}";
        # Secrets written by CI, kept out of the Nix store. Compose fills ${VAR} in compose.yml from
        # this environment. systemd reads the file again for each command, so a reload picks up changes.
        # "-": projects without secrets have no file.
        EnvironmentFile = "-/var/lib/secrets/${name}.env";
        ExecStart = "${docker} compose -p ${name} up -d --remove-orphans";
        # App deploys reload the service to fetch images pushed under the same tag.
        ExecReload = "${docker} compose -p ${name} up -d --remove-orphans --pull always";
        ExecStop = "${docker} compose -p ${name} down";
      };
    }
  ) config.ri.compose;
}
