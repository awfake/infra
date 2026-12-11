# /// script
# dependencies = ["pyjwt[crypto]==2.15.1"]
# ///
"""Checks that a deploy request comes from the app it names: the request carries a GitHub OIDC token,
which GitHub signs and fills with facts about the run that asked for it.

Usage (in CI): TOKEN=... APP_REPO=owner/app REF=<sha> uv run check-deploy-token.py
"""

import os
import sys

import jwt

ISSUER = "https://token.actions.githubusercontent.com"
# Must match the audience deploy-app.yml asks for.
AUDIENCE = "infra-deploy"

token = os.environ["TOKEN"]
key = jwt.PyJWKClient(f"{ISSUER}/.well-known/jwks").get_signing_key_from_jwt(token)
claims = jwt.decode(token, key, algorithms=["RS256"], audience=AUDIENCE, issuer=ISSUER)

expected = {
    "repository": os.environ["APP_REPO"],
    # Only the commit that ran the workflow, not any commit of the repo.
    "sha": os.environ["REF"],
    # Only our shared workflow, from main, not a workflow written in an app's branch.
    "job_workflow_ref": f"{os.environ['GITHUB_REPOSITORY']}/.github/workflows/deploy-app.yml@refs/heads/main",
}

wrong = [f"{k} is {claims.get(k)!r}, expected {v!r}" for k, v in expected.items() if claims.get(k) != v]
if wrong:
    sys.exit("::error::Deploy token: " + "; ".join(wrong))
