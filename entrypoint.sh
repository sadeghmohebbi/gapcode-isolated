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

if [ "$#" -eq 0 ]; then
    set -- gapcode
fi

exec "$@"
