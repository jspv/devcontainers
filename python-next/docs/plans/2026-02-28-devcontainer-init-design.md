# devcontainer-init Design

**Date:** 2026-02-28
**Status:** Approved

## Overview

`devcontainer-init` is a bash script installed in `~/bin` that wires up a VS Code
devcontainer for any project. Run it from the project directory (or pass a path as
`$1`). It prompts for which devcontainer config to use (from `~/src/devcontainers/`)
and which setup mode to apply, then writes the necessary files.

## Invocation

```
devcontainer-init [path]
```

- No args: operates on `$PWD`
- Optional `$1`: path to the target project directory
- `-h` / `--help`: print usage and exit

## Step-by-Step Flow

```
1. Pick config  →  2. Pick mode  →  3. Existing check (diff + confirm)
  →  4. Write files  →  5. Offer to build (image mode only)
```

### Step 1 — Pick a config

`select` lists all subdirectory names under `~/src/devcontainers/`. User picks one.
Error and exit if no configs are found.

### Step 2 — Pick mode

`select` offers two options:

| Mode    | Description |
|---------|-------------|
| `image` | Option A — write `devcontainer.json` referencing the pre-built local image |
| `copy`  | Option B — copy Dockerfile + scripts + `devcontainer.json` into the project |

### Step 3 — Existing config check

If `.devcontainer/` already exists at the target path:
- Compute the files that would be written
- Show `diff --color` for each affected file
- Prompt `Overwrite? [y/N]` — default is **abort**

### Step 4 — Write files

**`image` mode** — create `.devcontainer/devcontainer.json`:

```json
{
  "name": "<project-dir-name>",
  "image": "<config-name>:latest",
  "remoteUser": "dev",
  "runArgs": ["--userns=keep-id"],
  "mounts": [
    {
      "source": "${localEnv:HOME}/src/dotfiles",
      "target": "/home/dev/.dotfiles",
      "type": "bind",
      "readonly": true
    },
    {
      "source": "<config-name>-home",
      "target": "/home/dev",
      "type": "volume"
    }
  ],
  "forwardPorts": [9222],
  "postCreateCommand": "/usr/local/bin/postCreate.sh",
  "remoteEnv": { "DOTFILES_ROOT": "/home/dev/.dotfiles" }
}
```

**`copy` mode** — copy from `~/src/devcontainers/<name>/`:
- `.devcontainer/devcontainer.json`
- `Dockerfile`
- `postCreate.sh`
- `setup-dotfiles.sh`
- `update-tools.sh` (if present)
- `entrypoint.sh` (if present)

### Step 5 — Build check (image mode only)

Run `podman image exists <config-name>:latest`. If missing:

```
Image python-next:latest not found. Build it now? [Y/n]
```

If yes: `cd ~/src/devcontainers/<name> && podman build -t <name>:latest .`

## Error Handling

| Condition | Behavior |
|-----------|----------|
| No configs in `~/src/devcontainers/` | Exit with error message |
| Target path does not exist | Exit with error; do not create it |
| `podman` not in PATH | Skip build check; print a note |
| Build fails | Exit non-zero; show build output |
| `.devcontainer/` exists and user aborts diff | Exit cleanly |

## Implementation Details

- **Language:** bash (`#!/usr/bin/env bash`)
- **Location:** `~/bin/devcontainer-init`
- **Dependencies:** coreutils `diff --color`, bash `select`, `podman` (optional)
- **Permissions:** `chmod +x`
- **Style:** consistent with existing `~/bin` scripts (header comment, `set -e`,
  `displayUsageAndExit` pattern)
