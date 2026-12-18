"""
Usage: dockerhost-deploy-agent <slot> <port>
This script is used to run deployments without giving GitHub Actions full SSH access.
"""

import fcntl
import json
import os
import re
import shutil
import subprocess
import sys
import yaml

slot, port = sys.argv[1:]
run = f"/run/user/{os.getuid()}"
directory = os.path.expanduser(f"~/compose/{slot}")
compose_file = f"{directory}/compose.yml"
docker_config = f"{run}/deploy-auth/{slot}"


def fail(message):
    print(f"::error::{message}")
    sys.exit(1)

# ---


def read_stdin():
    return sys.stdin.buffer.read(1024 * 1024 + 1)


def save_stdin(path):
    guard_against_parallel_deploy()
    with open(path, "wb") as file:
        file.write(read_stdin())

# ---


def guard_against_parallel_deploy():
    """
    Guard against two deployments to the same slot at the same time.
    Locks a file, waits for it to be unlocked if it was already locked by another runner.
    """
    fcntl.flock(os.open(directory, os.O_RDONLY), fcntl.LOCK_EX)


def guard_against_system_changes():
    """
    Guard against deployments while the system is being updated / changed.
    Locks a file, waits for it to be unlocked if it was already locked by another runner.
    """
    lock = os.open(run, os.O_RDONLY)
    try:
        fcntl.flock(lock, fcntl.LOCK_SH | fcntl.LOCK_NB)
    except BlockingIOError:
        print("::notice::An infra run or the image cleanup is using the"
              " server. This deploy waits for it, which can take a few"
              " minutes.", flush=True)
        fcntl.flock(lock, fcntl.LOCK_SH)

# ---


def validate_compose(tag):
    """
    Make sure that the compose.yml isn't trying to do something sketchy.
    For security reasons, we don't want to allow compose.yml to do things like
    mounting `/` volumes, etc.
    """

    # Lists of properties allowed to be set by a compose.yml.
    TOP_LEVEL_KEYS = {"services", "volumes", "networks"}
    SERVICE_KEYS = {
        "image", "command", "entrypoint", "environment", "user", "working_dir",
        "init", "read_only", "ports", "volumes", "tmpfs", "networks",
        "depends_on", "healthcheck", "restart", "stop_grace_period",
        "stop_signal",
    }
    MOUNT_TYPES = {"volume", "tmpfs"}

    def refuse(what, name):
        fail(f"compose.yml: {what} '{name}' is not allowed in a slot."
             " See dockerhost-deploy-agent.py in infra.")

    def mapping(what, value):
        if not isinstance(value, dict):
            fail(f"compose.yml: {what} must be a mapping.")
        return value

    def allow_keys(what, value, allowed):
        for name in mapping(what, value):
            # Compose ignores x-..., which files use for their YAML anchors.
            # A key can also be no string: YAML reads "on" as a boolean.
            if name not in allowed and not str(name).startswith("x-"):
                refuse(f"in {what}, key", name)

    try:
        with open(compose_file) as file:
            written = yaml.safe_load(file)
    except FileNotFoundError:
        fail("compose.yml: send it with 'compose' before 'up'.")
    except yaml.YAMLError as error:
        fail(f"compose.yml: {' '.join(str(error).split())}")

    allow_keys("the file", written, TOP_LEVEL_KEYS)
    services = mapping("services", written.get("services"))
    for name, service in services.items():
        allow_keys(f"service '{name}'", service, SERVICE_KEYS)
    # One with settings can be an external one, or a directory of the VM.
    for kind in "volumes", "networks":
        for name, settings in mapping(kind, written.get(kind) or {}).items():
            if settings:
                fail(f"compose.yml: {name} in {kind} may not have settings.")

    # With every ${...} filled in: a variable can hold a host path or a port.
    resolved = json.loads(
        compose("config", "--format", "json", tag=tag, stdout=subprocess.PIPE)
    )
    for service in resolved["services"].values():
        for mount in service.get("volumes") or []:
            if mount["type"] not in MOUNT_TYPES:
                refuse("mount type", mount["type"])
        for published in service.get("ports") or []:
            if published.get("published") != port:
                refuse("published port", published.get("published", ""))

# ---


def login():
    """Stdin is base64 of `user:token`."""
    auth = read_stdin().strip()
    guard_against_parallel_deploy()
    with open(f"{docker_config}/config.json", "w") as file:
        json.dump({"auths": {"ghcr.io": {"auth": auth.decode()}}}, file)


def compose(*args, tag, **kwargs):
    """Runs docker compose for this slot. Ends the deploy if it fails."""
    result = subprocess.run(
        ["docker", "compose", "-p", slot, "-f", compose_file, *args],
        env=os.environ | {
            "DOCKER_HOST": f"unix://{run}/docker.sock",
            "DOCKER_CONFIG": docker_config,
            # compose.yml picks the image with ${IMAGE_TAG} and publishes
            # ${PORT}.
            "IMAGE_TAG": tag,
            "PORT": port,
        },
        **kwargs,
    )
    if result.returncode != 0:
        sys.exit(result.returncode)
    return result.stdout


def up(tag, wait_timeout):
    MAX_WAIT_TIMEOUT = 600
    if not (re.fullmatch("[0-9]+", wait_timeout)
            and int(wait_timeout) <= MAX_WAIT_TIMEOUT):
        fail(f"wait-timeout must be at most {MAX_WAIT_TIMEOUT} seconds.")
    guard_against_parallel_deploy()
    try:
        validate_compose(tag)
        guard_against_system_changes()
        compose(
            "up", "-d", "--remove-orphans",
            "--wait", "--wait-timeout", wait_timeout,
            tag=tag,
            # docker must not wait for the client's stdin.
            stdin=subprocess.DEVNULL,
        )
    finally:
        shutil.rmtree(docker_config, ignore_errors=True)

# ---


os.umask(0o077)
os.makedirs(directory, exist_ok=True)
os.makedirs(docker_config, exist_ok=True)

match os.environ.get("SSH_ORIGINAL_COMMAND", "").split():
    case ["ping"]:
        pass
    case ["env"]:
        save_stdin(f"{directory}/.env")
    case ["login"]:
        login()
    case ["compose"]:
        save_stdin(compose_file)
    case ["up", tag, wait_timeout]:
        up(tag, wait_timeout)
    case _:
        fail(f"This key can only deploy to the slot '{slot}'.")
