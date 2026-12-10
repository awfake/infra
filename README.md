# Infrastructure

## Bootstrapping

1. Add secrets to the GitHub repository (org-level):

```sh
STATE_REPO = git@github.com:awfake/infra-tfstate.git
STATE_REPO_SSH_KEY
TOFU_STATE_PASSPHRASE

NETBIRD_MANAGEMENT_URL
NETBIRD_SETUP_KEY

PROXMOX_VE_ENDPOINT = https://10.0.227.98:8006/
# API Token for the `onprem-hypervisor`.
# Must have the following format: <USER>@<REALM>!<TOKENID>=<TOKEN>
PROXMOX_VE_API_TOKEN
PROXMOX_VE_INSECURE = true

# DEPLOY_SSH_KEY

# Private half of a read-only deploy key on this repo. App repos use it to fetch modules and scripts.
INFRA_REPO_SSH_KEY
```

2. Add SSH key to the state repo (Settings -> Deploy keys).
3. Let app repositories call `deploy-app` (Settings -> Actions -> General -> Access: "Accessible from
   repositories in the organization").
4. Run the `nixos-template` action to build a base image for NixOS-powered VMs.
