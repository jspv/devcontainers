# Python 3.12/3.13/3.14 via uv + Podman README Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Replace DNF-installed Python 3.12 with uv-managed Python 3.12, 3.13, and 3.14 baked into the image, and add a Podman-focused README.

**Architecture:** uv already exists in the image; we switch from DNF python packages to `uv python install` so all three versions are available offline. The Dockerfile gets simpler. The README documents the Podman-first workflow.

**Tech Stack:** Fedora (base), uv (Python version + package manager), Podman (container runtime), VS Code Dev Containers

---

### Task 1: Update Dockerfile to use uv-managed Python

**Files:**
- Modify: `Dockerfile`

**Step 1: Remove DNF Python install block**

In `Dockerfile`, remove lines 4-8 (the `python3.12` / `python3.12-devel` DNF install and `ensurepip` step):

```dockerfile
# DELETE these lines:
# Python 3.12
RUN dnf install -y \
    python3.12 \
    python3.12-devel \
    && dnf clean all

# Bootstrap pip for 3.12
RUN python3.12 -m ensurepip --upgrade
```

**Step 2: Remove the alternatives block**

Remove lines 46-48:

```dockerfile
# DELETE these lines:
# Set Python 3.12 as default
RUN alternatives --install /usr/bin/python python /usr/bin/python3.12 1 \
    && alternatives --install /usr/bin/python3 python3 /usr/bin/python3.12 1
```

**Step 3: Add uv python install after the uv COPY line**

After the existing `COPY --from=ghcr.io/astral-sh/uv:latest /uv /uvx /usr/local/bin/` line, add:

```dockerfile
# Install Python 3.12, 3.13, and 3.14 via uv
RUN uv python install 3.12 3.13 3.14
```

**Step 4: Replace pip install block with uv**

Replace:
```dockerfile
RUN python3.12 -m pip install --no-cache-dir \
    virtualenv \
    pipenv \
    poetry \
    black \
    ruff \
    mypy \
    pytest \
    pytest-cov \
    ipython \
    requests \
    httpx \
    pydantic \
    python-dotenv \
    fastapi \
    uvicorn
```

With:
```dockerfile
# Common Python dev libraries (available in uv-managed 3.12 environment)
RUN uv pip install --python 3.12 --system \
    virtualenv \
    pipenv \
    poetry \
    black \
    ruff \
    mypy \
    pytest \
    pytest-cov \
    ipython \
    requests \
    httpx \
    pydantic \
    python-dotenv \
    fastapi \
    uvicorn
```

**Step 5: Verify the Dockerfile builds**

```bash
podman build -t python-next:test .
```

Expected: successful build, no errors. If `uv python install` fails, check that the uv version supports managed Python installs (any uv >= 0.3.0 does).

**Step 6: Smoke-test the image**

```bash
podman run --rm python-next:test uv python list
```

Expected output includes lines for `3.12.x`, `3.13.x`, and `3.14.x`.

**Step 7: Commit**

```bash
git add Dockerfile
git commit -m "feat: replace DNF python3.12 with uv-managed 3.12/3.13/3.14"
```

---

### Task 2: Write README.md

**Files:**
- Create: `README.md`

**Step 1: Write the README**

Create `README.md` with the following content:

````markdown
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

### Interactive shell

```bash
podman run --rm -it \
  --userns=keep-id \
  -v "$HOME/src/dotfiles:/home/dev/.dotfiles:ro,z" \
  -v "$(pwd):/workspace:z" \
  -e DOTFILES_ROOT=/home/dev/.dotfiles \
  python-next
```

`--userns=keep-id` maps your host UID to the `dev` user inside the container so volume-mounted files have the right ownership.

The `:z` label on volume mounts sets the SELinux context correctly on Fedora/RHEL hosts. Use `:Z` instead if the directory should not be shared between containers.

### With a specific project directory

```bash
export PROJECT_DIR=/path/to/your/project

podman run --rm -it \
  --userns=keep-id \
  -v "$HOME/src/dotfiles:/home/dev/.dotfiles:ro,z" \
  -v "$PROJECT_DIR:/workspace:z" \
  -e DOTFILES_ROOT=/home/dev/.dotfiles \
  python-next
```

## Using with VS Code Dev Containers

The `devcontainer.json` uses `$PROJECT_DIR` and `$HOME/src/dotfiles` as bind mounts.

### Point VS Code at Podman

In your VS Code `settings.json`:

```json
{
  "dev.containers.dockerPath": "podman"
}
```

Or set the environment variable before launching VS Code:

```bash
DOCKER_HOST=unix:///run/user/$(id -u)/podman/podman.sock code .
```

### Open the container

1. Set `PROJECT_DIR` in your environment.
2. Open the repo in VS Code.
3. When prompted, click **Reopen in Container** (or run `Dev Containers: Reopen in Container` from the command palette).

The `postCreateCommand` will run `setup-dotfiles.sh` to symlink your dotfiles.

## Environment Variables

| Variable | Default | Description |
|---|---|---|
| `PROJECT_DIR` | (required) | Host path mounted as `/workspace` |
| `DOTFILES_ROOT` | `/home/dev/.dotfiles` | Path to dotfiles inside the container |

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

**Python:** uv, virtualenv, pipenv, poetry, black, ruff, mypy, pytest, pytest-cov, ipython, requests, httpx, pydantic, python-dotenv, fastapi, uvicorn

**Node.js:** yarn, pnpm, typescript, eslint, prettier, create-next-app

**CLI:** Claude Code, OpenAI Codex, git, zsh (Prezto), vim, neovim, tmux, ripgrep, fd, jq, htop
````

**Step 2: Verify README renders correctly**

```bash
# Quick check - look for any obvious formatting issues
cat README.md | head -60
```

Expected: clean markdown with no broken code fences.

**Step 3: Commit**

```bash
git add README.md
git commit -m "docs: add Podman-focused README with Python version usage"
```

---

### Task 3: Commit design docs

**Files:**
- Add: `docs/plans/2026-02-27-python-versions-readme-design.md`
- Add: `docs/plans/2026-02-27-python-versions-readme.md`

**Step 1: Commit**

```bash
git add docs/
git commit -m "docs: add design doc and implementation plan"
```
