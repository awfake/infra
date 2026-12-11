# Infrastructure

## Bootstrapping

1. Secrets and variables, limited to this repository unless noted:

```sh
STATE_REPO = git@github.com:awfake/infra-tfstate.git
STATE_REPO_SSH_KEY
TOFU_STATE_PASSPHRASE

NETBIRD_MANAGEMENT_URL
NETBIRD_SETUP_KEY           # for CI runners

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

# Org-level, visible to app repos: GitHub App "deploy-trigger", installed on this repo only
# (actions: write).
DEPLOY_TRIGGER_APP_ID       # variable
DEPLOY_TRIGGER_PRIVATE_KEY
```

2. Add SSH key to the state repo (Settings -> Deploy keys).
3. Generate root's key pair (`ssh-keygen -t ed25519`), commit the public half as
   `templates/nixos/root-key.pub`.
4. Let app repositories call `deploy-app` (Settings -> Actions -> General -> Access: "Accessible from
   repositories in the organization").
5. In each app's package settings, give this repo read access (Manage Actions access): deploys read
   the app's compose files, and servers pull its images, with this repo's token.
6. If `main` is protected, let GitHub Actions push to it: the deploy workflow commits what runs in
   each slot to `servers/<server>/deploys.json` with its own token.
7. NetBird: let CI's group reach the on-prem LAN.
8. Run the `nixos-template` action to build a base image for NixOS-powered VMs.

## Adding an app

1. Create `servers/<app>-<environment>/` with `main.tf` and `configuration.nix` (copy them), and
   `slots.json`: the fixed slots on the server, each a compose project with its own host port:
   `{ "<slot>": { "repo": "<org>/<app>", "port": 8080 } }`.
2. In the app repo: `infra/<compose>/compose.yml` for each variant (dev, staging, prod, ...), with
   `image: ghcr.io/<org>/<app>:${IMAGE_TAG}` and `ports: ["${PORT}:<container port>"]`, and a
   workflow that calls `deploy-app` (see ri-www). A deploy puts one variant into one slot.
