# Design: Add Python 3.13/3.14 via uv + Podman README

Date: 2026-02-27

## Problem

The devcontainer only ships Python 3.12 via DNF. We want 3.13 and 3.14 available, and a README focused on Podman workflows.

## Decision: uv-managed Python versions (baked in)

Use `uv python install 3.12 3.13 3.14` at image build time. This:
- Removes the DNF `python3.12` / `python3.12-devel` install and `alternatives` wiring
- Keeps all versions available offline once the image is built
- Allows per-project version selection via `uv venv --python 3.14` or `uv python run`

System build deps (openssl-devel, libffi-devel, etc.) are retained for compiled extension support.

## Dockerfile Changes

1. Remove DNF python3.12 / python3.12-devel packages
2. Remove `python3.12 -m ensurepip --upgrade`
3. Remove `alternatives` commands
4. After the `COPY --from=ghcr.io/astral-sh/uv` line, add:
   ```
   RUN uv python install 3.12 3.13 3.14
   ```
5. Replace `python3.12 -m pip install` with `uv pip install --python 3.12`

## README.md Sections

1. Overview — what the image provides
2. Prerequisites — Podman (rootless), VS Code with Dev Containers extension
3. Build — `podman build -t python-next .`
4. Run — `podman run` with `--userns=keep-id`, volume mounts for project + dotfiles
5. VS Code devcontainer (Podman backend) — setting `docker.path` or `DOCKER_HOST`
6. Environment variables — `PROJECT_DIR`, `DOTFILES_ROOT`
7. Python version usage — `uv python list`, `uv venv --python 3.13`, `uv python run 3.14 script.py`
