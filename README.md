# Infrastructure

## Bootstrapping

1. Secrets and variables, limited to this repository unless noted:

```sh
STATE_REPO = git@github.com:awfake/infra-tfstate.git
STATE_REPO_SSH_KEY
TOFU_STATE_PASSPHRASE

NETBIRD_MANAGEMENT_URL
NETBIRD_SETUP_KEY           # for CI runners
NETBIRD_API_TOKEN           # access token of a NetBird service user with the admin role

PROXMOX_VE_ENDPOINT = https://10.0.227.98:8006/
# API Token for the `onprem-hypervisor`.
# Must have the following format: <USER>@<REALM>!<TOKENID>=<TOKEN>
PROXMOX_VE_API_TOKEN
PROXMOX_VE_INSECURE = true

DIGITALOCEAN_TOKEN
SPACES_ACCESS_KEY_ID        # Spaces key, for uploading template images
SPACES_SECRET_ACCESS_KEY

# Private half of templates/nixos/root-key.pub: root on every NixOS VM.
ROOT_SSH_KEY

# GitHub App "deploy-access", installed on the app repos (administration: write, environments:
# write). Tofu writes each server's hostname and deploy key to its app repo's GitHub environment.
DEPLOY_ACCESS_APP_ID        # variable
DEPLOY_ACCESS_PRIVATE_KEY
```

2. Add SSH key to the state repo (Settings -> Deploy keys).
3. Generate root's key pair (`ssh-keygen -t ed25519`), commit the public half as
   `templates/nixos/root-key.pub`.
4. Let app repositories call `deploy-app` (Settings -> Actions -> General -> Access: "Accessible from
   repositories in the organization").
5. NetBird: let CI's group reach the on-prem LAN, and distribute that route to CI's group only. Create
   a group `servers`: every NixOS VM joins NetBird into it (modules/nixos), and its domains resolve to
   its NetBird IP. Let `servers` reach `servers` (logs go to `servers/ri-logs`, see
   http://logs.awfake.internal/select/vmui; `servers/ri-monitoring` reads ports 9100, 9256 and 2020 of
   every VM and port 80 of every app, see http://grafana.awfake.internal), let people's groups
   reach `servers` on port 80, and let CI's group reach `servers` on port 22 (app deploys).
6. Run the `nixos-template` action to build a base image for NixOS-powered VMs.
