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

# GitHub App "deploy-access", installed on the app repos (administration: write, environments:
# write). Tofu writes each server's address and deploy key to its app repo's GitHub environment.
DEPLOY_ACCESS_APP_ID        # variable
DEPLOY_ACCESS_PRIVATE_KEY
```

2. Add SSH key to the state repo (Settings -> Deploy keys).
3. Generate root's key pair (`ssh-keygen -t ed25519`), commit the public half as
   `templates/nixos/root-key.pub`.
4. Let app repositories call `deploy-app` (Settings -> Actions -> General -> Access: "Accessible from
   repositories in the organization").
5. NetBird: let CI's group reach the on-prem LAN.
6. Run the `nixos-template` action to build a base image for NixOS-powered VMs.

## Adding an app

1. Create `servers/<name>/` with `main.tf` and `configuration.nix` (copy them). In
   `configuration.nix`, `deploy.slots` lists the slots: the compose projects the server runs, each
   with its app repo and host port. A slot's GitHub environment in the app repo is
   `<server>-<slot>`. `tags = "v*"` lets only those tags deploy to a slot, and `reviewers` makes each
   deploy wait for an approval. Compose projects that are not slots are removed with their volumes,
   so removing or renaming a slot deletes its data. Removing the `dockerhost-rootless.nix` import
   deletes all of Docker's data.
2. Run the `infra` action. It creates the VM and, for each slot, an environment in the app repo with
   `DEPLOY_TARGET`, `DEPLOY_HOST_KEY`, `DEPLOY_SSH_KEY`, `DEPLOY_SLOT` and `DEPLOY_PORT`.
3. For an on-prem server: give the app repo (or the environment) the secret `NETBIRD_SETUP_KEY` and
   the variable `NETBIRD_MANAGEMENT_URL`. Use a setup key whose group reaches only this app's VMs.
4. In the app repo: `infra/<compose>/compose.yml` for each variant (dev, staging, prod, ...), with
   `image: ghcr.io/<org>/<app>:${IMAGE_TAG}` and `ports: ["${PORT}:<container port>"]`, and a
   workflow that calls `deploy-app` with the slot's environment (see ri-www). A deploy puts one
   variant into one slot.
