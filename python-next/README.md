# python-next devcontainer

A Fedora-based dev container for Python (3.12, 3.13, 3.14) and Next.js development.
Python versions are managed by [uv](https://github.com/astral-sh/uv) and baked into the image.

## Prerequisites

- [Podman](https://podman.io/) (rootless mode recommended)
- [VS Code](https://code.visualstudio.com/) with the [Dev Containers extension](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-containers) (optional)

## Build

```bash
podman build -t python-next .
```

## Run

### Interactive shell with persistant homedir (home-python-next)

The second `-v` is the state folder on the Mac (see [Where your data lives](#where-your-data-lives));
create it once with `mkdir -p ~/devcontainer-homes/python-next/history`. Without it, nothing in home is
kept on the Mac.

```bash
podman run --rm -it \
  --userns=keep-id \
  --hostname=python-next \
  -e TERM=xterm-256color \
  -v /etc/localtime:/etc/localtime:ro \
  -v "$(pwd):/workspaces:z" \
  -v home-python-next:/home/dev \
  -v "$HOME/devcontainer-homes/python-next:/home/dev/.devcontainer-state" \
  -e HISTFILE=/home/dev/.devcontainer-state/history/zsh_history \
  python-next
```

`--userns=keep-id` maps your host UID to the `dev` user inside the container so volume-mounted files have the right ownership.

The `:z` label on volume mounts sets the SELinux context correctly on Fedora/RHEL hosts. Use `:Z` instead if the directory should not be shared between containers.

### With a specific project directory

```bash
export PROJECT_DIR=/path/to/your/project

podman run --rm -it \
  --userns=keep-id \
  --hostname=python-next \
  -e TERM=xterm-256color \
  -v /etc/localtime:/etc/localtime:ro \
  -v "$PROJECT_DIR:/workspaces:z" \
  -v home-python-next:/home/dev \
  -v "$HOME/devcontainer-homes/python-next:/home/dev/.devcontainer-state" \
  -e HISTFILE=/home/dev/.devcontainer-state/history/zsh_history \
  python-next
```

## Using with VS Code Dev Containers

### One-time VSCode setup (Podman)

Add this once to your VSCode user `settings.json` (`Cmd+Shift+P` → "Preferences: Open User Settings (JSON)"):

```json
{
  "dev.containers.dockerPath": "podman"
}
```

### Open the container

1. Open the `python-next/` folder in VS Code.
2. When prompted, click **Reopen in Container** (or run `Dev Containers: Reopen in Container` from the command palette).
3. `postCreate.sh` runs automatically — it sets up dotfiles and installs Claude Code, Codex, and Playwright into the persistent home volume.

The following VS Code extensions are installed automatically: Python, Pylance, debugpy, Ruff, ESLint, Prettier, Tailwind CSS, GitLens, GitHub Copilot, GitHub Actions, EditorConfig, Even Better TOML, YAML, Claude Code, and OpenAI Codex.

### Quick setup with devcontainer-init

If you have the dotfiles installed, run `devcontainer-init` from any project directory:

```bash
cd ~/src/myproject
devcontainer-init
```

It prompts you to choose a config and setup mode (image reference or full copy), shows a colored diff if `.devcontainer/` already exists, and offers to build the image if needed.

### Using this container in a new project

**Option A — Local image reference (recommended for reuse):**

```bash
# 1. Build the image once (from this repo)
cd ~/src/devcontainers/python-next
podman build -t python-next:latest .

# 2. In your new project
mkdir -p ~/src/myproject/.devcontainer
```

Create `~/src/myproject/.devcontainer/devcontainer.json`:

```json
{
  "name": "myproject",
  "image": "python-next:latest",
  "remoteUser": "dev",
  "runArgs": ["--userns=keep-id"],
  "mounts": [
    {
      "source": "myproject-home",
      "target": "/home/dev",
      "type": "volume"
    }
  ],
  "postCreateCommand": "/usr/local/bin/postCreate.sh"
}
```

```bash
# 3. Open in VSCode
code ~/src/myproject
# → VSCode prompts "Reopen in Container" → click it
```

**Option B — Copy config (self-contained, no local image needed):**

```bash
cp -r ~/src/devcontainers/python-next/.devcontainer ~/src/myproject/
cp ~/src/devcontainers/python-next/Dockerfile ~/src/myproject/
cp ~/src/devcontainers/python-next/setup-dotfiles.sh ~/src/myproject/
cp ~/src/devcontainers/python-next/postCreate.sh ~/src/myproject/
cp ~/src/devcontainers/python-next/install-tools.sh ~/src/myproject/
# Then open ~/src/myproject in VSCode
```

The copied `devcontainer.json` uses `"build": { "context": ".." }` which resolves to `myproject/Dockerfile`. ✓

### Updating Claude/Codex

Claude Code, Codex, and Playwright are installed into the persistent home volume (`home-python-next` by default), not baked into the image. The Rust toolchain and the `clauth` and `rtk` binaries are baked into the image under `/opt/cargo` and `/opt/rustup`; `update-tools` also refreshes Rust, `clauth` and `rtk`. Update everything anytime from inside the running container without rebuilding:

```bash
update-tools
```

### Updating the base image

To update Python versions, system tools, or other image-level changes, rebuild and trigger "Rebuild Container" in VSCode:

```bash
cd ~/src/devcontainers/python-next
podman build -t python-next:latest .
# In VSCode: Cmd+Shift+P → "Dev Containers: Rebuild Container"
```

Your home volume is preserved across rebuilds, so Claude/Codex/Playwright don't need reinstalling.

## Where your data lives

The Podman VM disk is disposable: if the VM is lost or corrupted you rebuild it and lose nothing that
matters. To make that true, what can't be rebuilt lives in a plain folder on the Mac (backed up file by
file by Time Machine), not in the VM. Each container has **one** extra mount, the state folder, with one
folder per project, named after the project folder (`~/devcontainer-homes/glidepath` for `~/src/glidepath`):

| On the Mac | In the container |
|---|---|
| `~/devcontainer-homes/<project>/` | `/home/dev/.devcontainer-state` |
| `.../home/` | the kept items, at their paths relative to home |
| `.../history/zsh_history` | zsh history (`HISTFILE` points here) |
| `.../.replaced/` | older copies of files that `devcontainer-persist` set aside |

**What is kept is a list.** `/etc/devcontainer-persist.conf` in the image (from
[`devcontainer-persist.conf`](devcontainer-persist.conf)) names the items; `devcontainer-persist` makes
each one a symlink into the state folder (`~/.claude -> ~/.devcontainer-state/home/.claude`):

```
.claude/            Claude Code sessions, memory, settings, agents, hooks
.clauth/            clauth logins and profiles
.config/            gh login, app config and API keys
.ssh/known_hosts
.gitconfig          git identity and settings
.claude.json        Claude Code's global state: folder trust, MCP servers, onboarding
saved/              your own files to keep (~/saved/...)
.?*.local           the dotfiles' per-machine overrides (~/.zshrc.local, ...), files or folders
```

A project keeps more by listing them, one per line, in its own `.devcontainer/persist.conf` (a trailing
`/` means a folder, a glob in the last part matches files or folders, anything else is a file). To keep
something new for every project, add a line to `devcontainer-persist.conf` and rebuild the image.
Nothing else changes: not the mount, not `devcontainer-init`.

`devcontainer-persist restore` runs when the container is created, before the dotfiles and tool installs
and again after them (the saved copies win over files an installer rewrote; those go to `.replaced/`
with a message). `devcontainer-persist adopt` runs at every start and in every new interactive shell.
`adopt` re-links a file that a tool saved over its link (the newer edit wins; the older copy goes to
`.replaced/`, which keeps the newest 5 copies of each item plus the newest of each of the last 7 days)
and picks up new files and new matches such as a new `~/.foo.local`. Runs take a lock and only swap
paths atomically, so several at once (or a tool saving at the same moment) lose nothing. A listed file is not created empty (an empty `~/.claude.json` reads as corrupt): it is
kept once it exists. `~/.claude.json` is saved by rename all the time, so the Mac copy is as new as the
last new shell or container start. A folder is never overwritten: a home folder moves into the state
folder when the saved one is missing or empty; if both have content, the home one is renamed
`~/<name>.conflict-<time>` with a warning. Projects that share one home volume share installed tools,
but each keeps its own state folder. `initializeCommand` creates the state folder before the container starts.
Your project code is already on the Mac through the workspace bind mount.

**Not kept, on purpose:** installed tools (Claude Code, Codex, npm globals, uv tools: `postCreate`
reinstalls them), caches and virtual environments (they rebuild), session scratchpads
(`/tmp/claude-<uid>`), and loose files in home (put files you want kept in `~/saved/`).
**AWS credentials are never shared between containers:** grant access in the one container that needs
it (for example `aws login --remote`), and nothing AWS-related is listed, mounted or backed up.
Claude Code still deletes session transcripts older than 30 days (its default); Time Machine keeps older copies.

A warning appears in new interactive shells if anything under `/workspaces` is not a host mount, because
such files exist only in the container and are lost on a rebuild.

### Recovering after a VM loss

```bash
podman machine rm -f podman-machine-default      # only if the VM is lost or corrupted
podman machine init --cpus 12 --memory 49152 --disk-size 100    # use your usual sizes
podman machine start
cd ~/src/devcontainers/python-next && make        # rebuild the image
# In VSCode: "Dev Containers: Reopen in Container" (or Rebuild Container)
```

Your Claude sessions, logins, config, history, known hosts and `.local` files are still in
`~/devcontainer-homes/`, and the new container links them back in. Re-run `aws login --remote` in any container that needs AWS.

## OAuth2 Browser Forwarding

Tools like Claude Code that require browser-based OAuth flows use [oauth2-forwarder](https://github.com/sam-mfb/oauth2-forwarder) to proxy the browser open from inside the container to your host browser.

**1. Install oauth2-forwarder on your host** (one-time setup):

```bash
npm install -g oauth2-forwarder
```

**2. Start the server on your host** (before running the container):

```bash
o2f-server
# Prints something like: Listening on port 9999
```

**3. Pass the server address into the container:**

```bash
podman run --rm -it \
  --userns=keep-id \
  --hostname=python-next \
  -e TERM=xterm-256color \
  -v /etc/localtime:/etc/localtime:ro \
  -v "$(pwd):/workspaces:z" \
  -v home-python-next:/home/dev \
  -v "$HOME/devcontainer-homes/python-next:/home/dev/.devcontainer-state" \
  -e HISTFILE=/home/dev/.devcontainer-state/history/zsh_history \
  -e OAUTH2_FORWARDER_SERVER="host.containers.internal:9999" \
  python-next
```

The container has `BROWSER=o2f-browser` set by default, so any tool that respects the `BROWSER` env var will automatically route through the forwarder.

## Playwright / Browser Automation

Playwright is installed as a `uv` tool on first run (via `install-tools.sh`). No browser binaries are installed in the container — instead, Playwright connects to Chrome running on your host via the Chrome DevTools Protocol (CDP).

If a project would rather run Chromium inside the container, the image already includes the shared libraries Chromium needs (Fedora equivalents of Playwright's apt-only `--with-deps`). Download the browser per project, since its version is tied to that project's Playwright version:

```bash
npx playwright install chromium    # re-run after bumping @playwright/test
```

**1. Launch Chrome on your host with remote debugging enabled:**

```bash
# macOS
/Applications/Google\ Chrome.app/Contents/MacOS/Google\ Chrome \
  --remote-debugging-port=9222 \
  --no-first-run \
  --no-default-browser-check
```

**2. Verify the connection from inside the container:**

```bash
curl http://host.containers.internal:9222/json/version
```

Should return Chrome's version JSON. If `host.containers.internal` doesn't resolve, find the gateway IP with `ip route show default | awk '{print $3}'` and use that instead.

**3. Connect from Python:**

```python
from playwright.sync_api import sync_playwright

with sync_playwright() as p:
    browser = p.chromium.connect_over_cdp("http://host.containers.internal:9222")

    # Use the existing browser tab
    page = browser.contexts[0].pages[0]

    # Or open a new tab in the existing browser window
    # page = browser.contexts[0].new_page()

    page.goto("https://example.com")
    print(page.title())
```

**4. For project-level usage**, add Playwright to your project instead of relying on the global tool:

```bash
uv add playwright
```

Port `9222` is forwarded automatically by VS Code Dev Containers (configured in `devcontainer.json`). When running via `podman run` directly, pass `-p 9222:9222` if you need to expose it, though Podman rootless containers can reach the host at `host.containers.internal` without explicit port mapping.

## Environment Variables

| Variable | Default | Description |
|---|---|---|
| `PROJECT_DIR` | (required) | Host path mounted as `/workspaces` |
| `DOTFILES_REPO` | (see setup-dotfiles.sh) | Git URL of your dotfiles repo, e.g. `https://github.com/youruser/dotfiles.git` |
| `DOTFILES_ROOT` | `/opt/dotfiles` | Path to dotfiles inside the container (cloned automatically) |
| `TERM` | `xterm-256color` | Terminal type; ensures proper color support |
| `BROWSER` | `o2f-browser` | Browser command; routes OAuth flows to host via oauth2-forwarder |
| `OAUTH2_FORWARDER_SERVER` | (unset) | Host address for oauth2-forwarder, e.g. `host.containers.internal:9999` |

## Python Versions

All three Python versions are managed by `uv` and available immediately:

```bash
# List available versions
uv python list

# Create a virtualenv with a specific version
uv venv --python 3.13 .venv

# Run a script with a specific version
uv run --python 3.14 script.py

# Pin a project to a version
echo "3.13" > .python-version
uv venv
```

## Included Tools

**Python:** uv (version manager + package manager); use `uvx <tool>` to run tools like `black`, `ruff`, `mypy`, `pytest`, `ipython` without a global install, or `uv add` to add them to a project

**Node.js:** yarn, pnpm, typescript, eslint, prettier, create-next-app

**Rust:** rustup (minimal profile, stable) with `CARGO_HOME=/opt/cargo` and `RUSTUP_HOME=/opt/rustup`, plus the latest `clauth` (crates.io) and `rtk` (built from the default branch of `github.com/rtk-ai/rtk`). Both are unpinned; the layer is cached, so use `podman build --no-cache` to pick up newer versions. Note: `cargo install rtk` from crates.io is an unrelated crate.

**CLI:** Claude Code, OpenAI Codex, Playwright (all installed on first run into the persistent home volume), oauth2-forwarder, git, git-lfs, gh (GitHub CLI), zsh (Prezto), vim, neovim, tmux, ripgrep, fd, fzf, jq, htop, strace, lsof, tree, man

**Networking:** iputils (ping), iproute (ip/ss), bind-utils (dig/nslookup), net-tools (netstat)
