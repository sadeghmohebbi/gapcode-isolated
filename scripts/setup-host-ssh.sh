#!/usr/bin/env bash
#
# setup-host-ssh.sh — install and configure OpenSSH server on this host so the
# isolated GapCode container can reach it as `host.remote.internal` over SSH.
#
# Run as root:
#   sudo ./scripts/setup-host-ssh.sh [target-user]
#
# The target user defaults to the invoking sudo user (or "sadegh" when run
# directly as root). Safe to re-run.

set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
    echo "error: run as root: sudo $0 [target-user]" >&2
    exit 1
fi

TARGET_USER="${1:-${SUDO_USER:-sadegh}}"
if [ "$TARGET_USER" = "root" ]; then
    echo "error: refusing to configure SSH access for root; pass a normal user" >&2
    exit 1
fi
TARGET_HOME="$(getent passwd "$TARGET_USER" | cut -d: -f6)"
TARGET_GROUP="$(id -gn "$TARGET_USER")"
if [ -z "$TARGET_HOME" ] || [ ! -d "$TARGET_HOME" ]; then
    echo "error: unknown user or missing home: $TARGET_USER" >&2
    exit 1
fi

echo "==> Installing openssh-server"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends openssh-server

echo "==> Ensuring host keys exist"
ssh-keygen -A

echo "==> Ensuring sshd accepts public keys"
install -d -m 0755 /etc/ssh/sshd_config.d
cat > /etc/ssh/sshd_config.d/10-gapcode-host.conf <<'EOF'
# Managed by gapcode-isolated/scripts/setup-host-ssh.sh
# sshd listens on all interfaces by default, which includes the Docker bridge.
PubkeyAuthentication yes
EOF
chmod 0644 /etc/ssh/sshd_config.d/10-gapcode-host.conf

echo "==> Preparing SSH key for ${TARGET_USER}"
SSH_DIR="${TARGET_HOME}/.ssh"
install -d -m 0700 -o "$TARGET_USER" -g "$TARGET_GROUP" "$SSH_DIR"

KEY="${SSH_DIR}/id_ed25519"
if [ ! -f "$KEY" ]; then
    runuser -u "$TARGET_USER" -- ssh-keygen -q -t ed25519 -N '' -f "$KEY" \
        -C "${TARGET_USER}@$(hostname)"
fi
# A passphrase-protected key cannot be used non-interactively from the
# container, so fall back to a dedicated passphrase-less key.
if ! runuser -u "$TARGET_USER" -- ssh-keygen -y -P '' -f "$KEY" >/dev/null 2>&1; then
    echo "    ${KEY} is passphrase-protected; using a dedicated key instead"
    KEY="${SSH_DIR}/id_ed25519_gapcode"
    if [ ! -f "$KEY" ]; then
        runuser -u "$TARGET_USER" -- ssh-keygen -q -t ed25519 -N '' -f "$KEY" \
            -C "${TARGET_USER}@$(hostname)-gapcode"
    fi
fi

AUTH_KEYS="${SSH_DIR}/authorized_keys"
touch "$AUTH_KEYS"
PUBKEY="$(cat "${KEY}.pub")"
if ! grep -qxF "$PUBKEY" "$AUTH_KEYS"; then
    printf '%s\n' "$PUBKEY" >> "$AUTH_KEYS"
fi
chown "$TARGET_USER:$TARGET_GROUP" "$AUTH_KEYS"
chmod 0600 "$AUTH_KEYS"
echo "    authorized key: ${KEY}.pub"

echo "==> Adding ~/.ssh/config entry for host.remote.internal"
DOCKER_GW="$(ip -4 -o addr show docker0 2>/dev/null \
    | awk '{print $4}' | cut -d/ -f1 | head -n1 || true)"
SSH_CONFIG="${SSH_DIR}/config"
if ! grep -q '^# >>> gapcode-isolated host access' "$SSH_CONFIG" 2>/dev/null; then
    {
        echo '# >>> gapcode-isolated host access >>>'
        echo 'Host host.remote.internal'
        [ -n "$DOCKER_GW" ] && echo "    HostName ${DOCKER_GW}"
        echo "    User ${TARGET_USER}"
        echo "    IdentityFile ~/.ssh/$(basename "$KEY")"
        echo '    StrictHostKeyChecking accept-new'
        echo '    UserKnownHostsFile ~/.ssh/known_hosts'
        echo '# <<< gapcode-isolated host access <<<'
    } >> "$SSH_CONFIG"
    chown "$TARGET_USER:$TARGET_GROUP" "$SSH_CONFIG"
    chmod 0600 "$SSH_CONFIG"
fi

echo "==> Opening firewall for container traffic"
if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q '^Status: active'; then
    ufw allow from 172.16.0.0/12 to any port 22 proto tcp \
        comment 'gapcode container ssh' >/dev/null
    ufw allow from 10.0.2.0/24 to any port 22 proto tcp \
        comment 'gapcode rootless ssh' >/dev/null
    echo "    ufw: allowed SSH from Docker bridge ranges"
else
    echo "    ufw not active; no firewall rule added"
fi

echo "==> Starting sshd"
sshd -t
if [ -d /run/systemd/system ]; then
    systemctl enable ssh >/dev/null 2>&1 || true
    systemctl restart ssh
else
    service ssh restart
fi

echo "==> Verifying"
if ss -ltn | grep -qE ':22[[:space:]]'; then
    echo "    sshd listening on :22"
else
    echo "error: sshd is not listening on :22" >&2
    exit 1
fi
if runuser -u "$TARGET_USER" -- ssh -o BatchMode=yes \
        -o StrictHostKeyChecking=accept-new -o ConnectTimeout=5 \
        -i "$KEY" "${TARGET_USER}@127.0.0.1" true 2>/dev/null; then
    echo "    key auth via 127.0.0.1: OK"
else
    echo "warning: local key auth test failed; check /var/log/auth.log" >&2
fi

cat <<EOF

Done. Test from the container:

  GAPCODE_DOCKER_SSH=1 ./bin/gapcode-docker shell
  ssh host.remote.internal 'hostname; whoami'

EOF
