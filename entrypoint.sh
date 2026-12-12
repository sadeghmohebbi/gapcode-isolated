#!/usr/bin/env bash
set -euo pipefail

: "${GAPCODE_HOME:=/home/gapcode/.gapcode}"
export GAPCODE_HOME

mkdir -p "${GAPCODE_HOME}"

# Repair only the launcher-managed volume on a rootless Docker daemon.
if [[ "${GAPCODE_ROOTLESS_DOCKER:-}" == 1 && "${EUID}" == 0 &&
      "${GAPCODE_HOME}" == /home/gapcode/.gapcode && ! -L "${GAPCODE_HOME}" ]]; then
    # Older rootless runs used the image's UID. Migrate without following
    # symlinks or widening access. Change the root last so failures can retry.
    if [[ "$(stat -c '%u:%g' -- "${GAPCODE_HOME}")" != 0:0 ]]; then
        find "${GAPCODE_HOME}" -xdev -mindepth 1 \( ! -uid 0 -o ! -gid 0 \) \
            -exec chown -h 0:0 -- {} +
        chown -h 0:0 -- "${GAPCODE_HOME}"
    fi

    # Old socket targets in /tmp disappear when their container exits.
    for socket in "${GAPCODE_HOME}/app-server-control/app-server-control.sock" \
                  "${GAPCODE_HOME}/app-server-daemon/daemon-updater.sock"; do
        if [[ ! -L "${socket%/*}" && -L "${socket}" && ! -e "${socket}" &&
              "$(readlink -- "${socket}")" == /tmp/codex-daemon-*/* ]]; then
            rm -f -- "${socket}"
        fi
    done
fi

# Seed installer-provided defaults (provider config / endpoint hosts) into the
# isolated home the first time the volume is used. Never touches auth.
if [ -d /opt/gapcode-defaults ]; then
    for f in config.toml gapgpt-hosts.json; do
        src="/opt/gapcode-defaults/${f}"
        dst="${GAPCODE_HOME}/${f}"
        if [ -f "${src}" ] && [ ! -e "${dst}" ]; then
            cp "${src}" "${dst}"
        fi
    done
fi

# The CLI's OAuth login server binds 127.0.0.1:1455 inside the container. When
# the auth port is published, relay traffic arriving on the container's network
# interface to that loopback listener so the host browser can deliver the
# OAuth callback.
if [ "${GAPCODE_AUTH_RELAY:-0}" = "1" ] && command -v socat >/dev/null 2>&1; then
    relay_ip="$(hostname -I 2>/dev/null | awk '{print $1}')"
    if [ -n "${relay_ip}" ]; then
        socat "TCP-LISTEN:1455,bind=${relay_ip},fork,reuseaddr" \
            "TCP:127.0.0.1:1455" >/dev/null 2>&1 &
    fi
fi

if [ "$#" -eq 0 ]; then
    set -- gapcode
fi

exec "$@"
