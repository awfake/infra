# A host for Docker Compose apps (modules/composed-app).
{ pkgs, ... }:
{
  imports = [ ./bare.nix ];

  # Apps are deployed as "deploy" to its own rootless Docker, so a compose file cannot get root on the
  # VM, not even with a privileged container or a mount of /. The VM module gives "deploy" its SSH key.
  virtualisation.docker.rootless = {
    enable = true;
    extraPackages = [ pkgs.passt ];
  };
  # The default port forwarding hides the client's IP from containers. RootlessKit 3 fixes that, but
  # nixpkgs ships 2.x; until then pasta is the fast mode that keeps the IP (Docker calls it experimental).
  systemd.user.services.docker.environment = {
    DOCKERD_ROOTLESS_ROOTLESSKIT_NET = "pasta";
    DOCKERD_ROOTLESS_ROOTLESSKIT_PORT_DRIVER = "implicit";
  };
  users.users.deploy = {
    isNormalUser = true;
    # Starts the user's Docker, and so the containers, at boot without a login.
    linger = true;
  };

  # Each provider filters traffic in front of the VM: the on-prem LAN, a cloud firewall.
  # Apps choose their own ports, which this config cannot know.
  networking.firewall.enable = false;
}
