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
- A container user whose UID/GID match yours, so files written into mounted
  repos keep correct ownership.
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
```

Put `bin/` on your `PATH` (or symlink the script somewhere on `PATH`) to call
`gapcode-docker` from anywhere:

```bash
ln -sf "$PWD/bin/gapcode-docker" ~/.local/bin/gapcode-docker
```

The helper takes no repository path: it mounts the git repo root you are
standing in (or `$PWD` outside a repo) at `/workspace`, so `cd` into the
repository you want and run `gapcode-docker`. Because the CLI runs from the
image instead of your host install, the same command works against any local
repository with a GapCode version that can differ from the one on your host.

## Commands

| Command | Description |
| --- | --- |
| `gapcode-docker` | Run GapCode interactively in the current repo |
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
make install               # build/verify image + volume, then symlink helper
make info                  # image/volume/docker status
make clean                 # remove image + volume
```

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

## Sandboxing inside the container

GapCode normally sandboxes the commands it runs. Inside this container the
container itself is the isolation boundary, and GapCode's inner sandbox may be
blocked by Docker's seccomp profile. If commands fail to run, opt into
GapCode's own bypass — it is safe here because the container is already
isolated:

```bash
GAPCODE_DOCKER_BYPASS_SANDBOX=1 ./bin/gapcode-docker
```

This adds `--dangerously-bypass-approvals-and-sandbox` to the `gapcode`
invocation.

## Environment variables

| Variable | Default | Purpose |
| --- | --- | --- |
| `GAPCODE_DOCKER_IMAGE` | `gapcode-isolated:latest` | Image tag |
| `GAPCODE_DOCKER_VOLUME` | `gapcode-isolated-home` | Isolated home volume |
| `GAPCODE_API_KEY` | unset | API key injected as `OPENAI_API_KEY` |
| `GAPCODE_LANDING_SESSION_ID` | unset | Optional installer/login session id |
| `GAPCODE_DOCKER_GITCONFIG` | unset | `1` mounts host `~/.gitconfig` read-only |
| `GAPCODE_DOCKER_SSH` | unset | `1` mounts host `~/.ssh` read-only |
| `GAPCODE_DOCKER_BYPASS_SANDBOX` | unset | `1` disables GapCode's inner sandbox (container is the boundary) |
| `GAPCODE_DOCKER_AUTH_PORT` | `1455` | Host port for the OAuth login callback; `0` disables publishing |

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
