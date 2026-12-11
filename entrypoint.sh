#!/usr/bin/env bash
set -euo pipefail

: "${GAPCODE_HOME:=/home/gapcode/.gapcode}"
export GAPCODE_HOME

mkdir -p "${GAPCODE_HOME}"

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
