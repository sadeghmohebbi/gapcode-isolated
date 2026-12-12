#!/usr/bin/env bash
set -euo pipefail

project_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
image="${GAPCODE_DOCKER_IMAGE:-gapcode-isolated:latest}"

fail() {
    echo "workspace test: $*" >&2
    exit 1
}

docker image inspect "${image}" >/dev/null \
    || fail "build ${image} before running this test (make build)"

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

git init -q "${repo}"
mkdir "${repo}/nested"
printf 'from host\n' > "${repo}/edited.txt"
touch "${repo}/deleted.txt"

run_gapcode() {
    GAPCODE_DOCKER_IMAGE="${image}" GAPCODE_DOCKER_VOLUME="${volume}" \
        GAPCODE_DOCKER_AUTH_PORT=0 GAPCODE_DOCKER_PRIVILEGED="$1" \
        GAPCODE_DOCKER_GITCONFIG=0 GAPCODE_DOCKER_SSH=0 \
        GAPCODE_DOCKER_BYPASS_SANDBOX=0 GAPCODE_API_KEY= GAPCODE_LANDING_SESSION_ID= \
        "${project_dir}/bin/gapcode-docker" --workdir "${repo}/nested" "${@:2}"
}

run_gapcode 0 shell <<'EOF'
set -eu
test "$PWD" = /workspace
grep -qx 'from host' edited.txt
printf 'edited in container\n' > edited.txt
printf 'created in container\n' > created.txt
rm deleted.txt
EOF

grep -qx 'edited in container' "${repo}/edited.txt" || fail "edit did not reach host"
grep -qx 'created in container' "${repo}/created.txt" || fail "new file did not reach host"
[ ! -e "${repo}/deleted.txt" ] || fail "deletion did not reach host"
[ "$(stat -c '%u:%g' "${repo}/created.txt")" = "$(id -u):$(id -g)" ] \
    || fail "new file is not owned by the host user"

run_gapcode 1 sandbox -c 'sandbox_mode="workspace-write"' -- /bin/sh -ec \
    'printf "written by sandbox\n" > sandbox.txt'
grep -qx 'written by sandbox' "${repo}/sandbox.txt" || fail "sandbox write did not reach host"

echo "workspace bind mount OK: edits, new files, deletions, and sandbox writes reached the host"