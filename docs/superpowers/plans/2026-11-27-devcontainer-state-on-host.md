# Devcontainer State on the Host: Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Keep everything irreplaceable from a devcontainer in Mac folders that Time Machine backs up, so the Podman VM disk becomes disposable and can be excluded from Time Machine.

**Architecture:** The home volume stays in the VM for speed. Five items are bind-mounted from `$HOME/devcontainer-homes/<home-volume>/` on the Mac into `/home/dev/` in the container. `initializeCommand` creates them on the Mac before a container starts. The template and `devcontainer-init` produce this for new projects, glidepath is migrated by hand, and a guard warns about project data outside mounts.

**Tech Stack:** Podman 5.8.10 (libkrun, virtio-fs), VS Code Dev Containers `devcontainer.json`, bash, zsh with prezto, PowerShell (`devcontainer-init.ps1`), clauth, Claude Code, macOS `tmutil`.

**Spec:** `docs/superpowers/specs/2026-11-27-devcontainer-state-on-host-design.md` (this repo). Executors read both.

## Global Constraints

- Mac paths: `$HOME/devcontainer-homes/<home-volume>/...` (written `${localEnv:HOME}/...` in `devcontainer.json`). Container paths: `/home/dev/...`. Never touch the Mac's own `$HOME/.claude`.
- The five mounts, exactly: `claude/` -> `/home/dev/.claude`, `clauth/` -> `/home/dev/.clauth`, `gh/` -> `/home/dev/.config/gh`, `history/` -> `/home/dev/.history`, `known_hosts` (file) -> `/home/dev/.ssh/known_hosts`.
- `containerEnv`, not `remoteEnv`: `HISTFILE=/home/dev/.history/zsh_history`. **Never set `CLAUDE_CONFIG_DIR`** (clauth owns it).
- `/home/dev/.claude.json` is handled only as Task 1 decides. Never as a symlink.
- Nothing bulky or high-churn goes through a bind mount. Caches and installed tools stay in the volume.
- Claude Code's 30-day transcript cleanup stays at its default. No AWS state is mounted, shared or backed up.
- `devcontainer-init` and `devcontainer-init.ps1` stay in sync, and every `.ps1` file is ASCII only.
- The Podman VM is shared: never run `podman ... prune`, `rm -f $(podman ps -aq)` or `--all` removals. Remove only containers and volumes you created, by exact name.
- Commits: no AI author and no `Co-Authored-By`. In glidepath, the message is `V_6.5: <summary>` plus bullets. Push only with the owner's OK.
- Scope: the `python-next` template and glidepath only (glidepath's home volume is the legacy `python-next-home`). mchat and nemoclaw are out of scope.

## Review Focus

- **The first start on a new machine or project**, when no Mac folders exist yet, must not fail. `initializeCommand` creates them, so the container starts with empty but writable mounts. Tested by `test-template-config.sh` (Task 3, "First start").
- **Two containers sharing one home volume, running at once**, take clauth and Claude locks on the same Mac files. Locks must still exclude across containers. Tested in Task 1, Step 3.
- **Shells opened with `podman exec`** (`devcontainer-connect`), not just VS Code terminals, must use `HISTFILE` on the mount. Tested in Task 1, Step 4 and Task 6, Step 7.
- **Files on the Mac side (including after a Time Machine restore)** must be owned by the Mac user, and writable as `dev` in the container. Tested by `test-template-config.sh` (Task 3, "Mounts work") and Task 6, Step 7.
- **Agents' non-interactive shells** must never print the guard's warning, because it would pollute command output. Tested by `test-workspaces-guard.sh` (Task 2).

---

### Task 1: Verification spikes (decide `.claude.json`; prove locks, the single-file mount and env)

Nothing here changes a project. Use only throwaway containers named `spike-*` and the Mac folder `$HOME/devcontainer-homes/_spike/`, and remove both at the end. Never run a real Claude session or `clauth list`/`daemon`/`switch` against copied credentials: they can rotate the live OAuth tokens.

**Files:**
- Create: `docs/superpowers/specs/2026-11-27-devcontainer-state-spikes.md` (the findings)

**Interfaces:**
- Produces: in the findings file, the line `CLAUDE_JSON_APPROACH: env <NAME>=<value>` or `CLAUDE_JSON_APPROACH: file-mount` or `CLAUDE_JSON_APPROACH: stop`. Tasks 4 and 6 read it.

- [ ] **Step 1: How is `/home/dev/.claude.json` written?** In the running glidepath container, record `stat -c '%i %s %Y' /home/dev/.claude.json` twice, at least 15 minutes apart, while sessions are active. Do the same for one runtime copy, `/home/dev/.clauth/profiles/*/runtime-*/.claude.json`. Expected: if the inode changes, the file is written by rename and a single-file mount is ruled out. If the inode is the same and the modification time changed, it's written in place.
- [ ] **Step 2: Does clauth let the global file live elsewhere?** Search `clauth --help`, `clauth start --help`, `profiles.toml` and the clauth README (crates.io / repository) for a setting or environment variable naming the global store or `.claude.json` path. In a throwaway container with a *copy* of `/home/dev` (`$HOME/Backups/podman/volumes/python-next-home` mounted at `/home/dev`), run `clauth info <a session id>` with and without the candidate variable, and compare the reported storage path. Only read-only clauth commands are allowed.
- [ ] **Step 3: Locks and writes through virtio-fs.** Start two containers, `spike-a` and `spike-b`, from `python-next`, both with `-v $HOME/devcontainer-homes/_spike/claude:/home/dev/.claude`. Check:
  - **Cross-container lock:** `flock` held in `spike-a` blocks `flock -n` in `spike-b` (exit 1).
  - **Byte-range lock:** a `python3 fcntl.lockf` exclusive lock behaves the same way.
  - **Concurrent appends:** each container appends 20,000 numbered lines to the same file at once, with no lines lost or interleaved mid-line and no `Bad file descriptor`.
  - **Rename:** writing a temp file and `mv` over a file inside the mounted folder succeeds.
  - **Unix socket:** creating one in the mounted folder (`python3 -c "import socket;socket.socket(socket.AF_UNIX).bind('/home/dev/.claude/s')"`) is recorded, pass or fail.
- [ ] **Step 4: Single-file mount and env.** Run `spike-c` with `-v $HOME/devcontainer-homes/_spike/known_hosts:/home/dev/.ssh/known_hosts -e HISTFILE=/home/dev/.history/zsh_history`. Then:
  - **known_hosts:** `ssh -o StrictHostKeyChecking=accept-new -T git@github.com` appends a GitHub key that is visible in the Mac file.
  - **HISTFILE:** `podman exec spike-c printenv HISTFILE` prints the path.
- [ ] **Step 5: Decide and record.** Write the findings file with each result. The `CLAUDE_JSON_APPROACH` line follows these rules:
  - **`env`:** Step 2 found a working setting.
  - **`file-mount`:** Step 1 showed every writer edits in place.
  - **`stop`:** otherwise. Then stop the plan and bring the results to the owner.
  - **Any Step 3 or 4 failure** also means stop and report.
- [ ] **Step 6: Clean up and commit.** `podman rm -f spike-a spike-b spike-c` (by exact name), `rm -rf "$HOME/devcontainer-homes/_spike"`, then:

```bash
git add docs/superpowers/specs/2026-11-27-devcontainer-state-spikes.md
git commit -m "Spikes: devcontainer state on the host"
```

### Task 2: Guard against project data outside a mount

**Files:**
- Create: `python-next/workspaces-guard.sh`, installed in the image as `/usr/local/bin/workspaces-guard`
- Create: `python-next/add-workspaces-rule.sh`, installed as `/usr/local/bin/add-workspaces-rule.sh`
- Create: `python-next/tests/test-workspaces-guard.sh`
- Modify: `python-next/Dockerfile` (COPY both scripts next to the existing script COPYs, and add them to the `chmod`; append to `/etc/zshrc`: `[[ -o interactive ]] && /usr/local/bin/workspaces-guard`)
- Modify: `python-next/postCreate.sh` (call `/usr/local/bin/add-workspaces-rule.sh` after `install-tools.sh`)

**Interfaces:**
- Produces: `workspaces-guard` takes no arguments and prints one line per offending entry, `warning: /workspaces/<name> is not a host mount; it lives only in this container and is lost on a rebuild`, then exits 0. It reads mount points from `/proc/self/mountinfo` (field 5), and skips entries that are a mount point or contain one. It never runs `du` or walks a mount.
- Produces: `add-workspaces-rule.sh` appends this block to `$HOME/.claude/CLAUDE.md` unless the marker line is already there, creating the file if missing:

```
<!-- workspaces-rule -->
Never create project folders under /workspaces unless they are bind mounts from the host; anything else is lost when the container is rebuilt. Ask the user first.
```

- [ ] **Step 1: Write the failing test** `python-next/tests/test-workspaces-guard.sh`. It uses the `python-next` image and asserts:
  - With `-v "$tmp/proj":/workspaces/proj`, plus `mkdir /workspaces/stray && touch /workspaces/stray/f` run as root, `zsh -i -c true` prints exactly one warning, naming `/workspaces/stray`.
  - `zsh -c true` prints nothing.
  - With no stray folder, `zsh -i -c true` prints no warning.
  - Running `add-workspaces-rule.sh` twice with `HOME=$tmp/home` leaves the marker exactly once in `$tmp/home/.claude/CLAUDE.md`.
  - The script exits non-zero on the first failed assertion.
- [ ] **Step 2: Run it to verify it fails.** Run `bash python-next/tests/test-workspaces-guard.sh`. Expected: FAIL (`workspaces-guard: command not found` or no warning printed).
- [ ] **Step 3: Implement** both scripts and the Dockerfile and `postCreate.sh` changes. Rebuild with `make -C python-next`.
- [ ] **Step 4: Run it to verify it passes.** Run `bash python-next/tests/test-workspaces-guard.sh`. Expected: `PASS` for every assertion, exit 0.
- [ ] **Step 5: Commit.**

```bash
git add python-next/workspaces-guard.sh python-next/add-workspaces-rule.sh python-next/tests/test-workspaces-guard.sh python-next/Dockerfile python-next/postCreate.sh
git commit -m "python-next: warn about project data outside host mounts"
```

### Task 3: Template `devcontainer.json`

**Files:**
- Modify: `python-next/.devcontainer/devcontainer.json`
- Create: `python-next/tests/test-template-config.sh`
- Modify: `python-next/README.md` (new section "Where your data lives": the five mounts, the Mac folder, what's not kept (tools, caches, scratchpads, AWS), Claude's 30-day cleanup, how to grant AWS access in one container (`aws login --remote`; config goes to `/home/dev/.aws-local/config`), and "Recovering after a VM loss": recreate the machine, `make`, reopen the devcontainer)

**Interfaces:**
- Consumes: `CLAUDE_JSON_APPROACH` from Task 1.
- Produces, for the volume `home-python-next`:
  - **Five `mounts` entries,** strings of the form `type=bind,source=${localEnv:HOME}/devcontainer-homes/home-python-next/claude,target=/home/dev/.claude`. The `known_hosts` mount is a file.
  - **`"containerEnv": {"HISTFILE": "/home/dev/.history/zsh_history", "AWS_CONFIG_FILE": "/home/dev/.aws-local/config"}`,** plus the variable from Task 1 if `CLAUDE_JSON_APPROACH` is `env`. `AWS_CONFIG_FILE` keeps any AWS config written when access is granted out of the dotfiles clone (spec, AWS section). It isn't mounted: it stays in the volume, holds no credentials, and the login tokens still live in the container's dotfiles clone, so a rebuild still removes AWS access.
  - **An `initializeCommand` string** that creates `claude`, `clauth`, `gh` and `history` under `$HOME/devcontainer-homes/home-python-next` and touches `known_hosts` there. With `file-mount` it also touches `claude.json` and adds a sixth mount: file `claude.json` -> `/home/dev/.claude.json`. Write the paths out explicitly, with no brace expansion, because macOS `/bin/sh` runs it.
  - Every Mac path contains the literal `devcontainer-homes/home-python-next/`, which Task 4 rewrites.

- [ ] **Step 1: Write the failing test** `python-next/tests/test-template-config.sh`:
  - **Config shape:** parse the JSONC (strip `//` comments) with `python3`. Assert the target set is exactly `{/home/dev/.claude, /home/dev/.clauth, /home/dev/.config/gh, /home/dev/.history, /home/dev/.ssh/known_hosts}`, plus `/home/dev/.claude.json` if Task 1 chose `file-mount`. Assert every bind source starts with `${localEnv:HOME}/devcontainer-homes/home-python-next/`, `containerEnv.HISTFILE == "/home/dev/.history/zsh_history"`, `containerEnv.AWS_CONFIG_FILE == "/home/dev/.aws-local/config"`, no mount targets anything under `/home/dev/.aws`, and no `CLAUDE_CONFIG_DIR` anywhere.
  - **First start:** run the `initializeCommand` with `HOME=$tmp`, then assert the folders and file exist.
  - **Mounts work:** run `podman run --rm --userns=keep-id` with the equivalent `-v` options (sources under `$tmp`) and `-e HISTFILE=...`. As `dev`, write a file into each mounted folder and append to `known_hosts`. Assert they appear on the Mac side, owned by the Mac user.
- [ ] **Step 2: Run it to verify it fails.** Run `bash python-next/tests/test-template-config.sh`. Expected: FAIL on the mount target set.
- [ ] **Step 3: Implement** the `devcontainer.json` changes and the README section.
- [ ] **Step 4: Run it to verify it passes.** Same command. Expected: every assertion `PASS`, exit 0.
- [ ] **Step 5: Commit.**

```bash
git add python-next/.devcontainer/devcontainer.json python-next/tests/test-template-config.sh python-next/README.md
git commit -m "python-next: keep Claude, clauth, gh, ssh and history on the host"
```

### Task 4: `devcontainer-init` and `devcontainer-init.ps1` rewrite the state paths

**Files:**
- Modify: `devcontainer-init` (both `sed` blocks, around lines 235-237 and 252-254)
- Modify: `devcontainer-init.ps1` (the matching `-replace` block, around lines 244-250)
- Create: `tests/test-devcontainer-init.sh`
- Modify: `CLAUDE.md` (repo): document the `devcontainer-homes/<home-volume>` layout and that both init scripts rewrite it

**Interfaces:**
- Consumes: the template strings from Task 3 (`devcontainer-homes/home-python-next/`).
- Produces: in the generated `devcontainer.json`, every `devcontainer-homes/home-python-next/` becomes `devcontainer-homes/<chosen volume>/`, in the mounts and in `initializeCommand`. In `.ps1`, `${localEnv:HOME}` becomes `${localEnv:USERPROFILE}`, and `initializeCommand` becomes a `powershell -NoProfile -Command` equivalent (`New-Item -ItemType Directory -Force`; create `known_hosts` if missing).

- [ ] **Step 1: Write the failing test** `tests/test-devcontainer-init.sh`:
  - **Run:** `devcontainer-init` on a new temp project directory, with answers piped to stdin for config `python-next`, image mode, the default hostname, the default workspace, and a new home volume `home-plantest`.
  - **Assert:** the generated `.devcontainer/devcontainer.json` contains `devcontainer-homes/home-plantest/claude`, `devcontainer-homes/home-plantest/known_hosts` and `"source": "home-plantest"`, and does not contain `home-python-next`.
  - **ps1 ASCII check:** `LC_ALL=C grep -n '[^ -~[:space:]]' devcontainer-init.ps1` prints nothing.
  - **ps1 behaviour:** if `pwsh` is installed, run `devcontainer-init.ps1` the same way and apply the same assertions with `USERPROFILE`. Otherwise print `SKIP ps1 run (no pwsh)`.
  - Never create the `home-plantest` volume: answer "no" to the build prompt.
- [ ] **Step 2: Run it to verify it fails.** Run `bash tests/test-devcontainer-init.sh`. Expected: FAIL (the output still contains `home-python-next`).
- [ ] **Step 3: Implement** the rewrites in both scripts and the `CLAUDE.md` note.
- [ ] **Step 4: Run it to verify it passes.** Same command. Expected: `PASS` lines, with at most `SKIP ps1 run`, exit 0.
- [ ] **Step 5: Commit.**

```bash
git add devcontainer-init devcontainer-init.ps1 tests/test-devcontainer-init.sh CLAUDE.md
git commit -m "devcontainer-init: rewrite devcontainer-homes paths for the chosen volume"
```

### Task 5: Rebuild the image

**Files:** none (uses Tasks 2 and 3).

- [ ] **Step 1:** `make -C python-next` builds `localhost/python-next:latest`. Expected: `Successfully tagged localhost/python-next:latest`.
- [ ] **Step 2:** Run all three test scripts again. Expected: all pass.
- [ ] **Step 3:** Remove only the `<none>` images this build left behind, by exact ID (`podman rmi <id>`), never with `prune`.

### Task 6: Migrate glidepath

The owner must stop the glidepath devcontainer (no agents running) before Step 2, and rebuild it in VS Code at Step 6. Ask, and wait for confirmation, at both points.

**Files:**
- Modify: `/Users/jspv/src/glidepath/.devcontainer/devcontainer.json`
- Create (Mac data, not in git): `$HOME/devcontainer-homes/python-next-home/{claude,clauth,gh,history}/` and `known_hosts` (plus `claude.json` with `file-mount`)

**Interfaces:**
- Consumes: the mount, `containerEnv` and `initializeCommand` shape from Task 3, with the volume `python-next-home`. `CLAUDE_JSON_APPROACH` from Task 1.

- [ ] **Step 1: Confirm with the owner that glidepath is stopped.** Check `podman ps --filter label=devcontainer.local_folder=/Users/jspv/src/glidepath`. Expected: no rows.
- [ ] **Step 2: Copy the data out.** Start a throwaway container, `--rm --user 0:0 -v python-next-home:/v:ro`, that runs `tar -C /v -cf - .claude .clauth .config/gh .ssh/known_hosts .zsh_history .claude.json`. Stream it to the Mac and unpack into a staging folder there. Then move each item into place under `$HOME/devcontainer-homes/python-next-home/`:
  - `.claude` -> `claude/`
  - `.clauth` -> `clauth/`
  - `.config/gh` -> `gh/`
  - `.zsh_history` -> `history/zsh_history`
  - `.ssh/known_hosts` -> `known_hosts`
  - `.claude.json` -> `claude/.claude.json` with `env`, or -> `claude.json` with `file-mount`

  Nothing goes through a bind mount from inside the VM.
- [ ] **Step 3: Verify the copy.** Expected: these all match the volume.
  - The count of `.jsonl` files under `claude/projects`.
  - The total byte count of `claude/`.
  - The size of `.claude.json`.
  - The line count of `zsh_history`.
- [ ] **Step 4: Edit glidepath's `devcontainer.json`.** Add the mounts, `containerEnv` and `initializeCommand` from Task 3 with `python-next-home` in place of `home-python-next`. Keep its existing mounts (`/etc/localtime`, `tax-reference-data`, `us-tax-reference-data`, the `python-next-home` volume).
- [ ] **Step 5: Commit in glidepath.**

```bash
cd /Users/jspv/src/glidepath
git add .devcontainer/devcontainer.json
git commit -m "V_6.5: devcontainer: keep Claude, clauth, gh, ssh and history on the host" -m "- Bind-mount them from ~/devcontainer-homes/python-next-home so Time Machine backs them up
- HISTFILE on the mount; initializeCommand creates the host folders"
```

- [ ] **Step 6: The owner rebuilds the container.** Ask the owner to run "Dev Containers: Rebuild Container" for glidepath in VS Code, and wait for confirmation.
- [ ] **Step 7: Verify inside the new container.** Expected: every check passes.
  - **Sessions:** `csess "" 5` lists the same newest sessions as before.
  - **clauth:** `clauth which` prints the profile.
  - **GitHub:** `gh auth status` is logged in.
  - **History:** `podman exec -it <c> zsh -i -c 'fc -l -1'` shows old history, and `printenv HISTFILE` is the mount path.
  - **Guard:** `workspaces-guard` prints nothing.
  - **Ownership:** `ls -ln` on each mount shows uid 501, and `dev` can write a file there.
  - **`.claude.json`:** it updates on the Mac after a session, so its modification time changes.
- [ ] **Step 8: Rollback if Step 7 fails.** `git revert` the Step 5 commit and have the owner rebuild. The data is still in the volume, untouched. Report what failed.

### Task 7: Time Machine exclusion

- [ ] **Step 1: Check nothing else in the VM is the only copy.** Run `podman volume ls`. Expected: only `python-next-home` and `vscode`, or any others explained to the owner. Images are all rebuildable from `~/src/devcontainers`. Every running container's `workspaces-guard` prints nothing.
- [ ] **Step 2: Exclude the VM disk.** `tmutil addexclusion "$HOME/.local/share/containers/podman/machine"`, then `tmutil isexcluded` on it. Expected: `[Excluded]`. `tmutil isexcluded "$HOME/devcontainer-homes"`. Expected: `[Included]`.
- [ ] **Step 3: Tell the owner** that the next Time Machine backup will no longer copy the VM disk, and that the local snapshots holding it expire within about 24 hours.

### Task 8: Cleanup

- [ ] **Step 1: Remove the backup script.** Delete the uncommitted `/Users/jspv/src/dotfiles/bin/podman-backup`. `git -C /Users/jspv/src/dotfiles status --short` must show nothing for it afterwards.
- [ ] **Step 2: Ask before deleting the old copies.** Ask the owner whether to delete `$HOME/Backups/podman` and `$HOME/podman-rescue`. Delete only on a yes.
- [ ] **Step 3: Record the follow-up.** Add a note to the spikes file: after 2026-12-04, remove the hidden in-volume copies (`.claude`, `.clauth`, `.config/gh`, `.ssh/known_hosts`, `.zsh_history`, `.claude.json`) from `python-next-home` with a throwaway container. Commit.

```bash
git add docs/superpowers/specs/2026-11-27-devcontainer-state-spikes.md
git commit -m "Spikes: note the follow-up removal of in-volume copies"
```
