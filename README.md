# Isolated GapCode CLI in Docker

Run the GapCode CLI in a throwaway Docker container with its **own** auth,
OAuth sessions, config and history — completely separate from the GapCode
install on your host. Point it at any local repository and it works there,
without touching your host `~/.gapcode`.

## What you get

- A fresh GapCode binary installed inside the image from the official GapGPT
  installer, so it can differ from your host version.
- An isolated `GAPCODE_HOME` kept in the Docker volume `gapcode-isolated-home`.
  Host `~/.gapcode`, host `OPENAI_API_KEY`/OAuth tokens are never mounted or
  forwarded.
- A container user mapped to your host user, so files written into mounted
  repos keep correct ownership. With rootless Docker, this is UID/GID `0` inside
  the container, mapped to the unprivileged host account running Docker.
- A helper script, `bin/gapcode-docker`, that mounts the current git repo root
  (or `$PWD`) at `/workspace` and runs GapCode there.

## Quick start

```bash
# Build the image (needs network; installs the latest GapCode)
./bin/gapcode-docker build

# Log in inside the isolated home (device-code OAuth or API key)
./bin/gapcode-docker login

# Run GapCode in whatever repo you are in
cd ~/Codes/some-repo
/path/to/gapcode-isolated/bin/gapcode-docker

# Or point it at a host directory without cd-ing first
/path/to/gapcode-isolated/bin/gapcode-docker ~/Codes/some-repo
```

Put `bin/` on your `PATH` (or symlink the script somewhere on `PATH`) to call
`gapcode-docker` from anywhere:

```bash
ln -sf "$PWD/bin/gapcode-docker" ~/.local/bin/gapcode-docker
```

The helper mounts the git repo root you are standing in (or `$PWD` outside a
repo) at `/workspace`. You can also pass a directory explicitly:

```bash
gapcode-docker ~/Codes/some-repo            # mount that repo at /workspace
gapcode-docker --workdir ~/Codes/some-repo  # same, explicit flag
GAPCODE_DOCKER_WORKDIR=~/Codes/some-repo gapcode-docker
```

`/workspace` is a read-write bind mount, not a copy. Edits, new files, and
deletions under `/workspace` are immediately visible in your host checkout and
persist after the container exits. Changes outside `/workspace` are not written
to the checkout. The CLI itself runs from the image, so its version can differ
from the one installed on your host.

The helper uses your selected Docker daemon. Regular Docker runs as the image's
configured UID/GID, with no change to the launch defaults. Rootless support is
automatic when the daemon reports rootless mode. For example, if you have a
Docker context named `rootless`:

```bash
DOCKER_CONTEXT=rootless make build
DOCKER_CONTEXT=rootless make run
```

## Commands

| Command | Description |
| --- | --- |
| `gapcode-docker` | Run GapCode interactively in the current repo |
| `gapcode-docker <dir>` | Run GapCode with `<dir>` mounted at `/workspace` |
| `gapcode-docker <args>` | Forward args to `gapcode` (e.g. `--model ...`) |
| `gapcode-docker build` | Build/refresh the image for your UID/GID |
| `gapcode-docker rebuild` | Rebuild from scratch (`--no-cache`) |
| `gapcode-docker login` | Log in to the isolated home |
| `gapcode-docker logout` | Remove isolated credentials |
| `gapcode-docker exec "..."` | Run `gapcode exec` non-interactively |
| `gapcode-docker shell` | Open a bash shell in the container |
| `gapcode-docker doctor` | Run `gapcode doctor` |
| `gapcode-docker install` | Build/verify image + volume, then link the helper |
| `gapcode-docker reset` | Delete the isolated home volume (wipes auth/history) |

## Make targets

A `Makefile` wraps the common flows (`make` or `make help` lists everything):

```bash
make build                 # build the image
make login                 # log in to the isolated home
make run                   # run GapCode in the current repo
make run ARGS="--model deepseek-v4.1-flash"
make exec ARGS="summarize this repo"
make shell                 # bash inside the container
make doctor
make reset                 # wipe the isolated auth/history volume
make lint                  # bash -n on the scripts
make test                  # verify workspace writes and Docker startup behavior
make install               # build/verify image + volume, then symlink helper
make info                  # image/volume/docker status
make clean                 # remove image + volume
```

Run `make build` before `make test`. The tests use disposable volumes to check
workspace writes (including from the GapCode sandbox), unchanged startup as
the image user, and managed app-server recovery on rootless Docker. The sandbox
check uses the default privileged Docker mode. No GapCode credentials are needed.

## Using a different token / OAuth identity

The container never reads your host credentials. Log in once inside the
isolated home:

```bash
./bin/gapcode-docker login            # device-code OAuth against GapGPT
```

Or inject an API key that is different from your host one:

```bash
GAPCODE_API_KEY="sk-..." ./bin/gapcode-docker exec "summarize this repo"
```

`GAPCODE_API_KEY` is exported to the container as `OPENAI_API_KEY`; the host's
own `OPENAI_API_KEY` is ignored unless you pass it explicitly this way.

## Optional host mounts

Off by default, opt in when needed:

```bash
# Use your git identity/aliases (read-only)
GAPCODE_DOCKER_GITCONFIG=1 ./bin/gapcode-docker

# Allow git over SSH to private remotes (read-only keys)
GAPCODE_DOCKER_SSH=1 ./bin/gapcode-docker
```

## Permissions and sandboxing inside the container

GapCode normally sandboxes the commands it runs with bundled `bubblewrap`.
Inside Docker that fails with:

```text
bwrap: No permissions to create a new namespace ...
```

or:

```text
bwrap: Failed to make / slave: Permission denied
```

To avoid those permission errors the helper runs the container with
`--privileged` by default, which lets `bubblewrap` create the namespaces and
mounts it needs. The container is still the isolation boundary. Disable it if
your Docker setup forbids privileged containers:

```bash
GAPCODE_DOCKER_PRIVILEGED=0 ./bin/gapcode-docker
```

If you prefer to keep the container unprivileged, you can instead disable
GapCode's inner sandbox entirely:

```bash
GAPCODE_DOCKER_BYPASS_SANDBOX=1 ./bin/gapcode-docker
```

This adds `--dangerously-bypass-approvals-and-sandbox` to the `gapcode`
invocation, so no namespaces or task isolation are created inside the
container.

### Rootless Docker: app server does not become ready after upgrading

If the error mentions the owner of `app-server-control.sock`'s parent, run
`make build` in the same Docker context, then rerun the same GapCode command.
Rootless startup updates ownership in older isolated volumes and removes
dangling app-server links to container-local sockets. This preserves login,
configuration, and history; do not run `make reset` to fix it. Use a separate
`GAPCODE_DOCKER_VOLUME` for simultaneous containers running managed app servers.
The warning about system Bubblewrap is separate: GapCode uses its bundled copy.

## Environment variables

| Variable | Default | Purpose |
| --- | --- | --- |
| `GAPCODE_DOCKER_IMAGE` | `gapcode-isolated:latest` | Image tag |
| `GAPCODE_DOCKER_VOLUME` | `gapcode-isolated-home` | Isolated home volume |
| `GAPCODE_DOCKER_WORKDIR` | unset | Host directory to mount at `/workspace` |
| `GAPCODE_DOCKER_PRIVILEGED` | `1` | Run container with `--privileged` so bwrap works |
| `GAPCODE_API_KEY` | unset | API key injected as `OPENAI_API_KEY` |
| `GAPCODE_LANDING_SESSION_ID` | unset | Optional installer/login session id |
| `GAPCODE_DOCKER_GITCONFIG` | unset | `1` mounts host `~/.gitconfig` read-only |
| `GAPCODE_DOCKER_SSH` | unset | `1` mounts host `~/.ssh` read-only |
| `GAPCODE_DOCKER_BYPASS_SANDBOX` | unset | `1` disables GapCode's inner sandbox (container is the boundary) |
| `GAPCODE_DOCKER_AUTH_PORT` | `1455` | Host port for the OAuth login callback; `0` disables publishing |
| `GAPCODE_DOCKER_HOST_ALIAS` | `host.remote.internal` | DNS name for the Docker host inside the container; empty disables it |

## Reaching the Docker host from inside the container

The container is started with `--add-host host.remote.internal:host-gateway`,
so the machine running the Docker daemon resolves as `host.remote.internal`
from inside the container. This makes it reachable over SSH (and any other
protocol) without hardcoding the bridge IP:

```bash
# Mount your host keys (read-only) so the container can authenticate
GAPCODE_DOCKER_SSH=1 ./bin/gapcode-docker shell
# inside the container:
ssh host.remote.internal
```

The container username matches your host username, so `ssh` logs in as the same
account. The host must be running an SSH server that listens on an address
reachable from the Docker bridge (usually the default `0.0.0.0:22`), and the
mounted key must be in that account's `authorized_keys`. Override the DNS name
with `GAPCODE_DOCKER_HOST_ALIAS=my.host.name`, or set it to an empty value to
skip adding the host entry.

## OAuth login callback port

`gapcode login` starts a local OAuth server on `127.0.0.1:1455` inside the
container. The helper publishes that port on the host loopback
(`127.0.0.1:1455:1455`) and starts a small `socat` relay inside the container,
because the login server only listens on loopback. This lets your host browser
deliver the OAuth callback to the container. If the host port is already in
use, pick another one:

```bash
GAPCODE_DOCKER_AUTH_PORT=1456 ./bin/gapcode-docker login
```

## How isolation works

- The image installs GapCode into `/opt/gapcode` (binary on `PATH`).
- At runtime `GAPCODE_HOME=/home/gapcode/.gapcode`, backed by the
  `gapcode-isolated-home` volume. On first run the entrypoint seeds only the
  installer's provider config (`config.toml`, `gapgpt-hosts.json`); auth is
  created fresh by `gapcode login`.
- Your repo is bind-mounted at `/workspace`; nothing else from the host is
  exposed unless you opt in above.

## Rebuilding for a new host UID/GID

The image bakes in your UID/GID for correct file ownership. If you move to a
machine with a different UID/GID, rebuild:

```bash
./bin/gapcode-docker rebuild
```
