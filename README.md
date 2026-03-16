# devcontainers

A library of dev container images for local development with [Podman](https://podman.io/) and [VS Code Dev Containers](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-containers).

Each image is self-contained: build it once, use it across multiple projects.

## Available Images

### `python-next`

Fedora-based image for Python (3.12, 3.13, 3.14) and Next.js development.

**Includes:** uv (Python version + package manager), Node.js, yarn, pnpm, TypeScript, ESLint, Prettier, create-next-app, Claude Code, OpenAI Codex, oauth2-forwarder, git, zsh (Prezto + Powerlevel10k), vim, neovim, tmux, ripgrep, fd, jq, htop

**Build:**

```bash
cd python-next
podman build -t python-next:latest .
```

See [python-next/README.md](python-next/README.md) for full usage, VS Code setup, and how to use this image in a new project.

## Quick Start

1. Build an image (see above)
2. Configure VS Code to use Podman (one-time):
   ```json
   { "dev.containers.dockerPath": "podman" }
   ```
3. Open a project folder in VS Code → "Reopen in Container"

See each image's README for detailed setup instructions.

## Troubleshooting

### `sysctl 'fs.inotify.max_user_watches' is not allowed`

Podman on macOS doesn't allow containers to set sysctl values. Remove `--sysctl=fs.inotify.max_user_watches=524288` from `runArgs` in your `devcontainer.json`.

If you hit file-watcher limits inside the container (common with large Node.js projects), set the value on the Podman VM instead:

```bash
# Temporary (until next VM restart)
podman machine ssh "sudo sysctl -w fs.inotify.max_user_watches=524288"

# Permanent (persists across VM restarts, applies to all containers)
podman machine ssh "echo 'fs.inotify.max_user_watches=524288' | sudo tee /etc/sysctl.d/99-inotify.conf && sudo sysctl --system"
```
