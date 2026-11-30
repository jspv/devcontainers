# AGENTS.md

This file provides guidance to AI Agents when working with code in this repository.

## What This Repo Is

A library of self-contained devcontainer images for local development with Podman and VS Code Dev Containers. Currently contains one config (`python-next`); the structure supports adding more as sibling directories.

## Architecture

```
devcontainers/
├── devcontainer-init          # Host utility: scaffolds .devcontainer/ in any project
├── python-next/
│   ├── .devcontainer/
│   │   └── devcontainer.json  # VS Code Dev Containers config
│   ├── Dockerfile             # Fedora-based image (Python 3.12/3.13/3.14 + Node.js)
│   ├── entrypoint.sh          # Container entrypoint (first-run setup for podman run)
│   ├── postCreate.sh          # VS Code lifecycle hook (runs setup-dotfiles + install-tools)
│   ├── setup-dotfiles.sh      # Clones $DOTFILES_REPO to /opt/dotfiles, runs bootstrap
│   ├── install-tools.sh       # Installs Claude Code, Codex, Playwright if missing
│   ├── update-tools.sh        # Updates dotfiles, Claude Code, Codex, Playwright
│   ├── Makefile               # Build helper (podman build)
│   └── docs/plans/            # Historical design documents
```

### Key Design Decisions

- **Persistent home volume**: `/home/dev` is a named volume following the `home-<hostname>` convention (e.g., `home-python-next`), so user-installed tools (npm globals, uv tools) survive container recreation. The Dockerfile must not put anything in `/home/dev` that needs to persist — the volume overlay hides it. Home volumes are shared across projects when you want a consistent environment.
- **Dotfiles cloned at runtime**: `setup-dotfiles.sh` clones `$DOTFILES_REPO` to `/opt/dotfiles` (owned by `dev` user, created in Dockerfile). The dotfiles repo's own `script/bootstrap -f` handles all symlinking. This keeps dotfiles fresh without baking them into the image.
- **Two entry paths**: `postCreate.sh` runs for VS Code Dev Containers; `entrypoint.sh` runs for `podman run`. Both call the same setup scripts, but entrypoint gates on first-run detection.
- **Scripts live in `/usr/local/bin/`**: All scripts are COPY'd into the image at `/usr/local/bin/` so they're available regardless of volume state.
- **Workdir is `/workspaces`** (plural): Matches VS Code Dev Containers convention. All `podman run` examples mount projects there too.
- **State that must survive a lost VM lives on the host** (design: `docs/superpowers/specs/2026-11-27-devcontainer-state-on-host-design.md`). The Podman VM disk is disposable. Each container has **one** state mount, `$HOME/devcontainer-homes/${localWorkspaceFolderBasename}` -> `/home/dev/.devcontainer-state` (one folder per project, named after the project folder; projects sharing a home volume share tools, not kept items), and **a list** says what in home lives there: `python-next/devcontainer-persist.conf` (installed as `/etc/devcontainer-persist.conf`) plus a project's `.devcontainer/persist.conf` (via `DEVCONTAINER_PERSIST_CONF`). `devcontainer-persist restore|adopt` links each item from `.devcontainer-state/home/<path>` into home (`restore` in `postCreate.sh` before the dotfiles and again after the installs, so saved copies beat files an installer rewrote; `adopt` in `postStartCommand` and interactive zsh). Runs take a lock in the state folder and replace home paths only by atomic swaps (`mv -T --exchange`), so concurrent runs and tools saving by rename lose nothing. **To keep something new, add a line to a list; do not add mounts or per-item code.** `HISTFILE` points straight into `.devcontainer-state/history/`. `initializeCommand` creates the state folder. Everything else in `/home/dev` (tools, caches) stays in the volume. `devcontainer-init` and `devcontainer-init.ps1` leave the per-project state path as it is (the `.ps1` swaps `${localEnv:HOME}` for `${localEnv:USERPROFILE}` and `initializeCommand` for a PowerShell equivalent); keep them in sync. Never list, mount or share AWS credentials. `/home/dev/.claude.json` is kept as a listed file: clauth and Claude Code replace it by rename, and `adopt` re-links it (the Mac copy is as new as the last shell or start). Listed files are never created empty. `~/saved/` is the place for loose files to keep.
- **`/home/dev/.ssh` is created in the image**, `dev`-owned and private, so `known_hosts` can be linked into it.
- **`workspaces-guard`** warns in interactive zsh about anything under `/workspaces` that is not a host mount (it would be lost on a rebuild); `add-workspaces-rule.sh` adds the matching rule to the container's `~/.claude/CLAUDE.md` from `postCreate.sh`.

## Build

```bash
cd python-next
make            # or: make build
make TAG=dev    # override tag
```

## Key Paths Inside the Container

| Path | Purpose |
|---|---|
| `/opt/dotfiles` | Dotfiles repo (cloned at runtime, writable) |
| `/opt/uv/python` | uv-managed Python installations (baked into image) |
| `/home/dev` | Persistent volume — npm globals, tool configs, shell history |
| `/home/dev/.npm-global` | NPM_CONFIG_PREFIX for user-global npm packages |
| `/workspaces` | Project mount point |

## devcontainer-init

The `devcontainer-init` script runs on the **host** (not inside the container). It discovers configs in `~/src/devcontainers/`, prompts for image-ref vs copy mode, shows colored diffs for existing configs, and optionally triggers a build.

## devcontainer-connect

The `devcontainer-connect` script (and its PowerShell equivalent `devcontainer-connect.ps1`) runs on the **host** to attach a terminal to the already-running container for the current (or specified) directory. It reads `.devcontainer/devcontainer.json` to identify the container, trying four strategies in order: VS Code label, bind-mount source matching the project path, workspaceMount source from the JSON, and hostname from runArgs. Execs `zsh` as the `remoteUser` (defaults to `dev`). Both files must be kept in sync.

A PowerShell equivalent (`devcontainer-init.ps1`) exists for Windows. **`devcontainer-init` and `devcontainer-init.ps1` must be kept in sync** — any feature added to one must be added to both. **All `.ps1` files must use ASCII-only characters.** Windows PowerShell 5.1 reads `.ps1` files without a BOM using the system default encoding (CP1252), which misinterprets UTF-8 characters — for example, em-dashes and box-drawing characters get decoded as CP1252 sequences that include smart quotes, which PowerShell treats as string delimiters and cause parse errors.
