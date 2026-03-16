# devcontainer-init Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Create `~/src/dotfiles/bin/devcontainer-init`, a bash script that scaffolds a `.devcontainer/devcontainer.json` (and optional supporting files) for any project by prompting the user to pick a config from `~/src/devcontainers/`.

**Architecture:** Single self-contained bash script. Discovers configs by listing subdirectories of `~/src/devcontainers/`. Uses bash `select` for interactive menus. Uses `git diff --no-index` for colored diff display (avoids BSD `diff` color limitations on macOS). Writes files directly; no temp dependencies beyond git, bash, and optionally podman.

**Tech Stack:** bash, git (diff), podman (optional, for build check)

---

### Task 1: Scaffold the script with usage/help

**Files:**
- Create: `~/src/dotfiles/bin/devcontainer-init`

**Step 1: Create the script with shebang, header comment, and usage function**

```bash
#!/usr/bin/env bash
#
# devcontainer-init
#
# Scaffolds a .devcontainer/ setup for any project by picking a config
# from ~/src/devcontainers/.
#
# USAGE:
#
#   $ devcontainer-init
#   # => sets up devcontainer in current directory
#
#   $ devcontainer-init /path/to/project
#   # => sets up devcontainer in the given directory

set -e

DEVCONTAINERS_DIR="$HOME/src/devcontainers"

# ── helpers ──────────────────────────────────────────────────────────────────

die() {
  echo "error: $*" >&2
  exit 1
}

usage() {
  echo "Usage: devcontainer-init [path]"
  echo ""
  echo "Scaffolds .devcontainer/ for a project using a config from"
  echo "$DEVCONTAINERS_DIR."
  echo ""
  echo "Options:"
  echo "  -h, --help    Show this help message and exit"
  exit 0
}

# ── arg parsing ───────────────────────────────────────────────────────────────

TARGET_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage ;;
    -*) die "unknown option: $1" ;;
    *)
      [[ -n "$TARGET_DIR" ]] && die "too many arguments"
      TARGET_DIR="$1"
      ;;
  esac
  shift
done

TARGET_DIR="${TARGET_DIR:-$PWD}"
[[ -d "$TARGET_DIR" ]] || die "directory not found: $TARGET_DIR"
TARGET_DIR="$(cd "$TARGET_DIR" && pwd)"   # absolute path
```

**Step 2: Make it executable**

```bash
chmod +x ~/src/dotfiles/bin/devcontainer-init
```

**Step 3: Verify help flag works**

```bash
devcontainer-init --help
```

Expected: prints usage and exits 0.

```bash
devcontainer-init /nonexistent
```

Expected: `error: directory not found: /nonexistent` on stderr, exits non-zero.

**Step 4: Commit**

```bash
cd ~/src/dotfiles
git add bin/devcontainer-init
git commit -m "feat: add devcontainer-init scaffold with usage/help"
```

---

### Task 2: Config discovery and selection

**Files:**
- Modify: `~/src/dotfiles/bin/devcontainer-init` (append after arg parsing)

**Step 1: Add config discovery**

Append to the script after the arg-parsing block:

```bash
# ── pick config ───────────────────────────────────────────────────────────────

[[ -d "$DEVCONTAINERS_DIR" ]] || die "devcontainers directory not found: $DEVCONTAINERS_DIR"

mapfile -t configs < <(find "$DEVCONTAINERS_DIR" -mindepth 1 -maxdepth 1 -type d -exec basename {} \; | sort)

[[ ${#configs[@]} -gt 0 ]] || die "no configs found in $DEVCONTAINERS_DIR"

if [[ ${#configs[@]} -eq 1 ]]; then
  CONFIG_NAME="${configs[0]}"
  echo "Using config: $CONFIG_NAME"
else
  echo "Select a devcontainer config:"
  PS3="Config: "
  select CONFIG_NAME in "${configs[@]}"; do
    [[ -n "$CONFIG_NAME" ]] && break
    echo "Invalid selection."
  done
fi

CONFIG_DIR="$DEVCONTAINERS_DIR/$CONFIG_NAME"
```

**Step 2: Verify config selection**

Create a dummy config to test multi-option selection:

```bash
mkdir -p ~/src/devcontainers/test-dummy
devcontainer-init /tmp
```

Expected: presents a numbered `select` menu with `python-next` and `test-dummy`. Picking a number sets `CONFIG_NAME`.

```bash
rmdir ~/src/devcontainers/test-dummy
```

Re-run with only one config:

```bash
devcontainer-init /tmp
```

Expected: prints `Using config: python-next` and continues (or exits early since we haven't added the next steps yet — that's fine, it will just fall through).

**Step 3: Commit**

```bash
cd ~/src/dotfiles
git add bin/devcontainer-init
git commit -m "feat: devcontainer-init discovers and selects configs"
```

---

### Task 3: Mode selection (image vs copy)

**Files:**
- Modify: `~/src/dotfiles/bin/devcontainer-init` (append after config selection)

**Step 1: Add mode selection**

```bash
# ── pick mode ─────────────────────────────────────────────────────────────────

echo ""
echo "Select setup mode:"
PS3="Mode: "
select MODE in "image (reference pre-built image)" "copy (copy Dockerfile + scripts)"; do
  case "$REPLY" in
    1) MODE="image"; break ;;
    2) MODE="copy";  break ;;
    *) echo "Invalid selection." ;;
  esac
done
```

**Step 2: Verify mode selection**

```bash
devcontainer-init /tmp
```

Expected: after picking a config, shows a mode menu. Selecting `1` or `2` sets `MODE` to `image` or `copy` respectively and the script continues (falls through, no-op for now).

**Step 3: Commit**

```bash
cd ~/src/dotfiles
git add bin/devcontainer-init
git commit -m "feat: devcontainer-init adds mode selection"
```

---

### Task 4: Existing config check with colored diff

**Files:**
- Modify: `~/src/dotfiles/bin/devcontainer-init` (append after mode selection)

**Step 1: Add a helper to diff a proposed string against an existing file**

Add this to the helpers section (near the top, after `die`):

```bash
# Show a colored diff of $2 (proposed content string) vs $1 (existing file path).
# Returns 0 if they differ (or file doesn't exist), 1 if identical.
show_diff() {
  local existing_file="$1"
  local proposed_content="$2"
  local proposed_tmp
  proposed_tmp="$(mktemp)"
  printf '%s' "$proposed_content" > "$proposed_tmp"

  if [[ ! -f "$existing_file" ]]; then
    git diff --no-index --color=always -- /dev/null "$proposed_tmp" \
      | sed "1s|--- /dev/null|--- (new file)|;2s|+++ $proposed_tmp|+++ $existing_file|" \
      || true   # git diff exits 1 when files differ
    rm -f "$proposed_tmp"
    return 0
  fi

  if diff -q "$existing_file" "$proposed_tmp" > /dev/null 2>&1; then
    rm -f "$proposed_tmp"
    return 1   # identical
  fi

  git diff --no-index --color=always -- "$existing_file" "$proposed_tmp" \
    | sed "2s|+++ $proposed_tmp|+++ $existing_file (proposed)|" \
    || true
  rm -f "$proposed_tmp"
  return 0
}
```

**Step 2: Add the existing-config check flow**

Append after mode selection:

```bash
# ── existing config check ─────────────────────────────────────────────────────

DEVCONTAINER_DIR="$TARGET_DIR/.devcontainer"
DEVCONTAINER_JSON="$DEVCONTAINER_DIR/devcontainer.json"

# Build the proposed devcontainer.json content now so we can diff it.
PROJECT_NAME="$(basename "$TARGET_DIR")"

if [[ "$MODE" == "image" ]]; then
  PROPOSED_JSON="$(cat <<JSON
{
  "name": "$PROJECT_NAME",
  "image": "$CONFIG_NAME:latest",
  "remoteUser": "dev",
  "runArgs": ["--userns=keep-id"],
  "mounts": [
    {
      "source": "\${localEnv:HOME}/src/dotfiles",
      "target": "/home/dev/.dotfiles",
      "type": "bind",
      "readonly": true
    },
    {
      "source": "$CONFIG_NAME-home",
      "target": "/home/dev",
      "type": "volume"
    }
  ],
  "forwardPorts": [9222],
  "postCreateCommand": "/usr/local/bin/postCreate.sh",
  "remoteEnv": { "DOTFILES_ROOT": "/home/dev/.dotfiles" }
}
JSON
)"
fi

if [[ -d "$DEVCONTAINER_DIR" ]]; then
  echo ""
  echo "⚠  .devcontainer/ already exists in $TARGET_DIR"
  echo ""

  HAS_DIFF=0

  if [[ "$MODE" == "image" ]]; then
    if show_diff "$DEVCONTAINER_JSON" "$PROPOSED_JSON"; then
      HAS_DIFF=1
    fi
  else
    # copy mode: diff each file that would be written
    for src_file in "$CONFIG_DIR/Dockerfile" "$CONFIG_DIR/postCreate.sh" \
                    "$CONFIG_DIR/setup-dotfiles.sh" "$CONFIG_DIR/update-tools.sh" \
                    "$CONFIG_DIR/entrypoint.sh"; do
      [[ -f "$src_file" ]] || continue
      dest="$TARGET_DIR/$(basename "$src_file")"
      content="$(cat "$src_file")"
      if show_diff "$dest" "$content"; then
        HAS_DIFF=1
      fi
    done
    src_json="$CONFIG_DIR/.devcontainer/devcontainer.json"
    if [[ -f "$src_json" ]]; then
      content="$(cat "$src_json")"
      if show_diff "$DEVCONTAINER_JSON" "$content"; then
        HAS_DIFF=1
      fi
    fi
  fi

  if [[ $HAS_DIFF -eq 0 ]]; then
    echo "No changes — .devcontainer/ is already up to date."
    exit 0
  fi

  echo ""
  read -r -p "Overwrite? [y/N] " answer
  [[ "$answer" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }
fi
```

**Step 3: Verify the diff path**

Set up a temporary test project with an existing devcontainer.json:

```bash
mkdir -p /tmp/test-proj/.devcontainer
echo '{"name":"old"}' > /tmp/test-proj/.devcontainer/devcontainer.json
devcontainer-init /tmp/test-proj
```

Expected:
- After picking config + mode, shows a colored diff between `{"name":"old"}` and the new JSON
- Prompts `Overwrite? [y/N]`
- Typing `n` prints `Aborted.` and exits 0
- Typing `y` continues

Also test the "no changes" path by running twice in a row after a successful write (Task 5 will add the write step; for now just verify the diff display).

**Step 4: Commit**

```bash
cd ~/src/dotfiles
git add bin/devcontainer-init
git commit -m "feat: devcontainer-init shows colored diff for existing configs"
```

---

### Task 5: Write files

**Files:**
- Modify: `~/src/dotfiles/bin/devcontainer-init` (append after existing-config check)

**Step 1: Add the write step**

```bash
# ── write files ───────────────────────────────────────────────────────────────

mkdir -p "$DEVCONTAINER_DIR"

if [[ "$MODE" == "image" ]]; then
  printf '%s\n' "$PROPOSED_JSON" > "$DEVCONTAINER_JSON"
  echo "✓ Wrote $DEVCONTAINER_JSON"
else
  # copy mode
  for src_file in "$CONFIG_DIR/Dockerfile" "$CONFIG_DIR/postCreate.sh" \
                  "$CONFIG_DIR/setup-dotfiles.sh" "$CONFIG_DIR/update-tools.sh" \
                  "$CONFIG_DIR/entrypoint.sh"; do
    [[ -f "$src_file" ]] || continue
    dest="$TARGET_DIR/$(basename "$src_file")"
    cp "$src_file" "$dest"
    chmod --reference="$src_file" "$dest" 2>/dev/null || true
    echo "✓ Copied $(basename "$src_file")"
  done
  src_json="$CONFIG_DIR/.devcontainer/devcontainer.json"
  if [[ -f "$src_json" ]]; then
    cp "$src_json" "$DEVCONTAINER_JSON"
    echo "✓ Copied .devcontainer/devcontainer.json"
  fi
fi
```

**Step 2: Verify image mode**

```bash
mkdir -p /tmp/test-img-proj
devcontainer-init /tmp/test-img-proj
# pick python-next, pick image mode
```

Expected:
- Prints `✓ Wrote /tmp/test-img-proj/.devcontainer/devcontainer.json`
- `cat /tmp/test-img-proj/.devcontainer/devcontainer.json` contains `"image": "python-next:latest"` and `"name": "test-img-proj"`

**Step 3: Verify copy mode**

```bash
mkdir -p /tmp/test-copy-proj
devcontainer-init /tmp/test-copy-proj
# pick python-next, pick copy mode
```

Expected:
- Prints `✓ Copied Dockerfile`, `✓ Copied postCreate.sh`, etc.
- `ls /tmp/test-copy-proj/` shows `Dockerfile`, `postCreate.sh`, `setup-dotfiles.sh`, `.devcontainer/`

**Step 4: Verify re-run "no changes" path**

```bash
devcontainer-init /tmp/test-img-proj
# pick same config + mode
```

Expected: `No changes — .devcontainer/ is already up to date.`

**Step 5: Commit**

```bash
cd ~/src/dotfiles
git add bin/devcontainer-init
git commit -m "feat: devcontainer-init writes devcontainer files"
```

---

### Task 6: Build check (image mode)

**Files:**
- Modify: `~/src/dotfiles/bin/devcontainer-init` (append after write step)

**Step 1: Add build check**

```bash
# ── build check (image mode only) ────────────────────────────────────────────

if [[ "$MODE" == "image" ]]; then
  if ! command -v podman &>/dev/null; then
    echo ""
    echo "Note: podman not found — skipping image build check."
  elif ! podman image exists "$CONFIG_NAME:latest" 2>/dev/null; then
    echo ""
    echo "Image $CONFIG_NAME:latest is not present locally."
    read -r -p "Build it now? [Y/n] " answer
    if [[ -z "$answer" || "$answer" =~ ^[Yy]$ ]]; then
      echo "Building $CONFIG_NAME:latest..."
      (cd "$CONFIG_DIR" && podman build -t "$CONFIG_NAME:latest" .)
      echo "✓ Built $CONFIG_NAME:latest"
    else
      echo "Skipped. Build it later with:"
      echo "  cd $CONFIG_DIR && podman build -t $CONFIG_NAME:latest ."
    fi
  else
    echo "✓ Image $CONFIG_NAME:latest already present."
  fi
fi

echo ""
echo "Done. Open $TARGET_DIR in VS Code and choose 'Reopen in Container'."
```

**Step 2: Verify build check when image is missing**

```bash
podman rmi python-next:latest 2>/dev/null || true   # remove if present
mkdir -p /tmp/test-build-check
devcontainer-init /tmp/test-build-check
# pick python-next, image mode
```

Expected: after writing the file, shows `Image python-next:latest is not present locally. Build it now? [Y/n]`.
- Typing `n`: prints the manual build command and exits
- Typing `y`: runs `podman build` (takes a while)

**Step 3: Verify build check when image exists**

After a successful build:

```bash
devcontainer-init /tmp/test-build-check2
# pick python-next, image mode (y to overwrite if needed)
```

Expected: `✓ Image python-next:latest already present.`

**Step 4: Commit**

```bash
cd ~/src/dotfiles
git add bin/devcontainer-init
git commit -m "feat: devcontainer-init offers to build image when missing"
```

---

### Task 7: End-to-end smoke test and cleanup

**Step 1: Full happy-path test (image mode)**

```bash
rm -rf /tmp/e2e-test-proj
mkdir /tmp/e2e-test-proj
devcontainer-init /tmp/e2e-test-proj
```

Walk through: pick `python-next` → `image` → (no existing dir) → writes file → build check.

Verify:

```bash
cat /tmp/e2e-test-proj/.devcontainer/devcontainer.json
```

Must contain:
- `"name": "e2e-test-proj"`
- `"image": "python-next:latest"`
- `"remoteUser": "dev"`
- `"runArgs": ["--userns=keep-id"]`
- mounts for dotfiles + home volume
- `"forwardPorts": [9222]`

**Step 2: Full happy-path test (copy mode)**

```bash
rm -rf /tmp/e2e-copy-proj
mkdir /tmp/e2e-copy-proj
devcontainer-init /tmp/e2e-copy-proj
# pick python-next → copy
```

Verify:

```bash
ls /tmp/e2e-copy-proj/
ls /tmp/e2e-copy-proj/.devcontainer/
```

Must have `Dockerfile`, `postCreate.sh`, `setup-dotfiles.sh`, `.devcontainer/devcontainer.json`.

**Step 3: Clean up temp dirs**

```bash
rm -rf /tmp/e2e-test-proj /tmp/e2e-copy-proj /tmp/test-proj /tmp/test-img-proj /tmp/test-copy-proj /tmp/test-build-check /tmp/test-build-check2
```

**Step 4: Final commit with README note**

Update `~/src/devcontainers/python-next/README.md` to add a "Quick setup" section near the "Using this container in a new project" heading:

```markdown
### Quick setup with devcontainer-init

If you have the dotfiles installed, use the `devcontainer-init` command from
any project directory:

```bash
cd ~/src/myproject
devcontainer-init
```

It will prompt you to choose a config and mode (image reference or full copy).
```

```bash
cd ~/src/dotfiles
git add bin/devcontainer-init
# (README update is in devcontainers repo, commit separately)
git commit -m "feat: devcontainer-init complete"
```

```bash
cd ~/src/devcontainers/python-next
git add README.md
git commit -m "docs: add devcontainer-init quick setup section"
```
