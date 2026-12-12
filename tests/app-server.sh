#!/usr/bin/env bash
set -euo pipefail

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
image="${GAPCODE_DOCKER_IMAGE:-gapcode-isolated:latest}"
docker image inspect "${image}" >/dev/null
security_options="$(docker info --format '{{range .SecurityOptions}}{{println .}}{{end}}')"

repo="$(mktemp -d)"
volume=""
cleanup() {
    if [ -n "${volume}" ]; then
        docker volume rm "${volume}" >/dev/null || true
    fi
    rm -rf -- "${repo}"
}
trap cleanup EXIT
volume="$(docker volume create)"
mount=(-v "${volume}:/home/gapcode/.gapcode")
run_image() {
    docker run --rm --pull=never --network none "${mount[@]}" "$@"
}

# Seed the volume as the image user, which is also the UID used by older
# rootless launches. Reuse the installed release so daemon startup needs no download.
run_image --entrypoint bash "${image}" -ec '
    d="${GAPCODE_HOME}"
    mkdir -m 700 "$d/app-server-control" "$d/app-server-daemon" "$d/sessions"
    mkdir -p "$d/packages/app-server-daemon"
    ln -s /opt/gapcode/packages/standalone/current "$d/packages/app-server-daemon/current"
    ln -s /tmp/codex-daemon-old/control "$d/app-server-control/app-server-control.sock"
    ln -s /tmp/codex-daemon-old/updater "$d/app-server-daemon/daemon-updater.sock"
    (umask 077; printf "test history\n" > "$d/sessions/fixture.jsonl")
'

# Without the rootless marker, startup must not migrate or clean the volume.
run_image "${image}" bash -ec '
    d="${GAPCODE_HOME}"
    test "$(stat -c "%u:%g" "$d")" = "$(id -u):$(id -g)"
    test -L "$d/app-server-control/app-server-control.sock"
    test -L "$d/app-server-daemon/daemon-updater.sock"
'

if ! grep -qx 'name=rootless' <<< "${security_options}"; then
    echo "default startup OK; rootless app-server test skipped (daemon is not rootless)"
    exit 0
fi

run_daemon() {
    GAPCODE_DOCKER_IMAGE="${image}" GAPCODE_DOCKER_VOLUME="${volume}" \
        GAPCODE_DOCKER_AUTH_PORT=0 GAPCODE_DOCKER_PRIVILEGED=0 \
        GAPCODE_DOCKER_GITCONFIG=0 GAPCODE_DOCKER_SSH=0 \
        GAPCODE_DOCKER_BYPASS_SANDBOX=0 GAPCODE_API_KEY= GAPCODE_LANDING_SESSION_ID= \
        timeout 20 "${project_dir}/bin/gapcode-docker" --workdir "${repo}" app-server daemon start
}

run_daemon
# The first container's /tmp is gone. Startup must also recover when the UID
# is already correct but the previous container left another dangling link.
run_daemon

run_image --user 0:0 --entrypoint bash "${image}" -ec '
    d="${GAPCODE_HOME}"
    test "$(stat -c "%u:%g" "$d")" = "$(id -u):$(id -g)"
    test "$(stat -c "%u:%a" "$d/app-server-control")" = "$(id -u):700"
    test "$(stat -c "%u:%a" "$d/sessions/fixture.jsonl")" = "$(id -u):600"
    grep -qx "test history" "$d/sessions/fixture.jsonl"
    test ! -L "$d/app-server-daemon/daemon-updater.sock"
'

echo "app server OK: restarted after stale sockets without losing session data"