#!/usr/bin/env bash
# Runs tofu in one server or template directory: ./scripts/tofu.sh servers/<name> plan
# Encryption and the state backend are configured here rather than in each directory's .tf,
# so servers stay a single module call.
set -euo pipefail
: "${TOFU_STATE_PASSPHRASE:?must be set}"
: "${STATE_REPO:?must be set, e.g. git@github.com:<org>/infra-state.git}"

dir=$1
shift

# Every directory is its own root, so without a shared cache each one downloads the provider again.
# Lock files aren't committed, so the warning behind the second variable doesn't apply here.
export TF_PLUGIN_CACHE_DIR=${TF_PLUGIN_CACHE_DIR:-$HOME/.terraform.d/plugin-cache}
export TF_PLUGIN_CACHE_MAY_BREAK_DEPENDENCY_LOCK_FILE=true
mkdir -p "$TF_PLUGIN_CACHE_DIR"

# JSON string escaping is valid HCL, but HCL also treats ${ and %{ as templates.
passphrase=$(jq -rn --arg p "$TOFU_STATE_PASSPHRASE" '$p | @json | gsub("(?<c>[$%])\\{"; "\(.c)\(.c){")')
export TF_ENCRYPTION="
key_provider \"pbkdf2\" \"main\" {
  passphrase = $passphrase
}
method \"aes_gcm\" \"main\" {
  keys = key_provider.pbkdf2.main
}
state {
  method   = method.aes_gcm.main
  enforced = true
}
plan {
  method   = method.aes_gcm.main
  enforced = true
}"

# State lives in $STATE_REPO as servers/<name>.json or templates/<name>.json, or as $STATE for roots
# outside this repo. terraform-backend-git serves it to tofu as an HTTP backend and locks it with a
# branch in that repo.
state=${STATE:-"$(basename "$(dirname "$dir")")/$(basename "$dir").json"}
tf() {
  terraform-backend-git git --dir "$dir" --repository "$STATE_REPO" --ref main --state "$state" \
    terraform --tf tofu "$@"
}

tf init -input=false -reconfigure >/dev/null
tf "$@"
