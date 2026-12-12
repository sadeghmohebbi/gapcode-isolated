# Isolated GapCode CLI image.
#
# The binary is installed fresh from the official GapGPT installer at build
# time and lives in /opt/gapcode. At runtime GAPCODE_HOME points at a separate
# directory (/home/gapcode/.gapcode) that is expected to be a Docker volume, so
# auth tokens, OAuth sessions, config and history never touch the host's
# ~/.gapcode.

FROM docker.arvancloud.ir/ubuntu:24.04

ARG USERNAME=gapcode
ARG USER_UID=1000
ARG USER_GID=1000
ARG GAPCODE_INSTALL_URL="https://gapgpt.ir/install.sh"
ARG GAPCODE_LANDING_SESSION_ID=""

ENV DEBIAN_FRONTEND=noninteractive

# Use ArvanCloud for both the Ubuntu archive and security pocket, falling back
# to the official mirrors if ArvanCloud is mid-sync (apt fails on stale indexes).
RUN cp /etc/apt/sources.list.d/ubuntu.sources /tmp/ubuntu.sources.orig \
    && sed -i -E 's|https?://([a-z]{2}\.)?archive.ubuntu.com/ubuntu|http://mirror.arvancloud.ir/ubuntu|g; s|https?://security.ubuntu.com/ubuntu|http://mirror.arvancloud.ir/ubuntu|g' /etc/apt/sources.list.d/ubuntu.sources \
    && { apt-get update || { cp /tmp/ubuntu.sources.orig /etc/apt/sources.list.d/ubuntu.sources && apt-get update; }; } \
    && apt-get install -y --no-install-recommends \
        bash \
        ca-certificates \
        curl \
        git \
        gnupg \
        gzip \
        less \
        openssh-client \
        procps \
        ripgrep \
        socat \
        tar \
        tzdata \
        unzip \
        xz-utils \
    && rm -rf /var/lib/apt/lists/*

# Node.js 24 LTS (NodeSource) for projects that expect a JS runtime / npm.
RUN curl -fsSL https://deb.nodesource.com/setup_24.x | bash - \
    && apt-get install -y --no-install-recommends nodejs \
    && rm -rf /var/lib/apt/lists/*

# Create a user whose UID/GID match the host so files written into mounted
# repositories keep the right ownership. Base images often already ship a
# UID/GID 1000 account (ubuntu:24.04 has "ubuntu"), in which case useradd is
# skipped, so the home directory is created explicitly either way.
RUN if ! getent group "${USER_GID}" >/dev/null 2>&1; then \
        groupadd --gid "${USER_GID}" "${USERNAME}"; \
    fi \
    && if ! getent passwd "${USER_UID}" >/dev/null 2>&1; then \
        useradd --uid "${USER_UID}" --gid "${USER_GID}" -m -s /bin/bash "${USERNAME}"; \
    fi \
    && mkdir -p /home/gapcode /opt/gapcode \
    && chown "${USER_UID}:${USER_GID}" /home/gapcode /opt/gapcode

ENV HOME=/home/gapcode
ENV GAPCODE_HOME=/opt/gapcode

# Install GapCode as the unprivileged user using the official installer.
# The installer ignores GAPCODE_HOME; it installs into GAPCODE_INSTALL_DIR
# (default: $HOME/.gapcode/bin), so point it at /opt/gapcode/bin directly.
# GAPCODE_NON_INTERACTIVE keeps it from prompting.
USER ${USER_UID}:${USER_GID}
RUN curl -fsSL "${GAPCODE_INSTALL_URL}" \
        | GAPCODE_NON_INTERACTIVE=1 \
          GAPCODE_LANDING_SESSION_ID="${GAPCODE_LANDING_SESSION_ID}" \
          GAPCODE_INSTALL_DIR=/opt/gapcode/bin \
          bash

USER root

# If the installer ignored GAPCODE_HOME and used ~/.gapcode, relocate the tree
# and repair the absolute symlinks it created (bin/gapcode, packages/*/current)
# so nothing points back at the old home.
# Make the installed program readable/traversable when the rootless Docker
# runtime user enters GapCode's sandbox and drops its container capabilities.
RUN if [ ! -e /opt/gapcode/bin/gapcode ] && [ -e /home/gapcode/.gapcode/bin/gapcode ]; then \
        mv /home/gapcode/.gapcode /opt/gapcode; \
        find /opt/gapcode -type l | while IFS= read -r link; do \
            target="$(readlink "$link")"; \
            case "$target" in \
                /home/gapcode/.gapcode/*) \
                    ln -sfn "/opt/gapcode/${target#/home/gapcode/.gapcode/}" "$link" ;; \
            esac; \
        done; \
    fi \
    && test -e /opt/gapcode/bin/gapcode \
    && chmod -R a+rX /opt/gapcode \
    && ln -sfn /opt/gapcode/bin/gapcode /usr/local/bin/gapcode \
    && mkdir -p /opt/gapcode-defaults \
    && for f in config.toml gapgpt-hosts.json; do \
        if [ -f "/opt/gapcode/$f" ]; then cp "/opt/gapcode/$f" "/opt/gapcode-defaults/$f"; fi; \
    done

# Runtime home (persisted via a Docker volume) and the entrypoint that seeds
# installer defaults into it on first run.
ENV GAPCODE_HOME=/home/gapcode/.gapcode
RUN mkdir -p "${GAPCODE_HOME}" && chown -R "${USER_UID}:${USER_GID}" /home/gapcode /opt/gapcode

COPY entrypoint.sh /usr/local/bin/gapcode-entrypoint
RUN chmod 0755 /usr/local/bin/gapcode-entrypoint

ENV PATH="/opt/gapcode/bin:/usr/local/bin:${PATH}"

# OAuth login callback port (published to the host by bin/gapcode-docker).
EXPOSE 1455

WORKDIR /workspace
USER ${USER_UID}:${USER_GID}

ENTRYPOINT ["/usr/local/bin/gapcode-entrypoint"]
CMD ["gapcode"]
