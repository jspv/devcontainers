# Devcontainer state on the host: design

Date: 2026-11-27. Repos touched: `/Users/jspv/src/devcontainers` (template + `devcontainer-init`),
`/Users/jspv/src/glidepath` (one existing project to migrate). Status: design, for approval.

**Paths in this document.** Mac paths are written in full under `/Users/jspv/` (the template uses
the Mac's `$HOME`, so it works for any user). Container paths are written in full under
`/home/dev/`. The Mac's own `/Users/jspv/.claude` (the Mac's Claude Code) is never touched.

## Why

The Podman VM disk was corrupted once (2026-11-17) and the VM was stopped twice more by a
krunkit bug (fixed by the Podman 5.8.10 upgrade). Recovering took a day because the only copy
of Claude Code sessions, credentials and two repos was inside the VM. Time Machine does back
up the VM disk, but as one 99 GB file that changes constantly: every backup re-copies it, the
hourly local snapshots pinned hundreds of GB on the Mac, and a copy taken while the VM runs is
crash-inconsistent (restoring it can reproduce exactly the XFS damage we hit).

Goal: **the VM is disposable.** Everything that cannot be rebuilt lives in plain folders on
the Mac, which Time Machine backs up file by file with history. Recovery after a VM loss is:
recreate the machine, build the image, reopen the devcontainer; nothing of value is lost.

## Goals

- After a VM loss, these survive with no extra step: Claude Code sessions, memory, settings,
  prompt history; Claude login profiles (`/home/dev/.clauth`); all of `/home/dev/.config` (GitHub
  CLI auth, app config and API keys, owner 2026-11-30); `/home/dev/.ssh/known_hosts`; zsh history;
  the shell override files `/home/dev/.*.local` (owner 2026-11-30). Code already survives (bind mounts).
- Works for every future project created from the `python-next` template, including several
  devcontainers at once, and projects that share a home volume (an existing, deliberate
  feature of this repo) share their state folder too.
- glidepath is migrated with no loss of its current sessions or logins.
- The VM disk can then be excluded from Time Machine.

## Non-goals

- Keeping installed tools (Claude Code, Codex, npm globals, uv tools, cargo bins): `postCreate`
  reinstalls them. Keeping caches (numba, uv, npm, venvs, `.cache`): they rebuild.
- The global `/home/dev/.claude.json` (folder trust, MCP servers, per-project settings,
  onboarding state): **deferred** (owner, 2026-11-29). clauth ignores a user-set
  `CLAUDE_CONFIG_DIR` and replaces the file by rename, so no mount, symlink or setting can place
  it on the Mac (see the spike findings); a bug report is being filed with clauth. It stays in
  the VM volume. After a VM loss, redo trust prompts and MCP setup. Revisit when clauth is fixed.
- Session scratchpads (`/tmp/claude-<uid>`): they stay in the container and are lost on a
  rebuild, as today. They hold gigabytes of bulk.
- AWS credentials and login caches: by design not kept or shared (see AWS below).
- mchat and nemoclaw: old, not migrated. Windows hosts: `devcontainer-init.ps1` must stay in
  sync with `devcontainer-init` (repo rule) but is not tested on Windows here.

## Anti-goals (a failure even if it "works")

- Bulky or high-churn data going through the shared folder (virtio-fs): we have seen
  `Bad file descriptor` on heavy writes and `virtio_fs_enqueue_req() failed -12` in the VM log.
- The container failing to start because a host folder is missing.
- Any data from the existing glidepath volume lost during migration.

## Approaches considered

- **A. Mount only the important folders from the Mac (chosen).** Home stays a VM volume
  (fast, disposable); a short list of folders is bind-mounted from the Mac. Cost: anything new
  that matters must be added to the list.
- **B. Whole home from the Mac, caches mounted over it from the VM.** New things kept by
  default, but anything bulky not on the cache list (e.g. glidepath's 4 GB `/home/dev/build` release
  checkouts) silently lands on the shared folder. Rejected: violates the first anti-goal.
- **C. Keep everything in the VM and copy it out hourly** (`podman-backup`, built and tested
  2026-11-21, never committed). Rejected by the owner in favour of A: a scheduled job to keep
  alive, copies up to an hour stale.

## Design

### Host layout

One folder per **home volume** (not per project), so projects sharing a volume share state:

```
Mac (source)                                   container (target)
/Users/jspv/devcontainer-homes/<home-volume>/
    claude/              -> /home/dev/.claude            (dir mount)
    clauth/              -> /home/dev/.clauth            (dir mount)
    config/              -> /home/dev/.config            (dir mount; was gh/ only until 2026-11-30)
    history/             -> /home/dev/.history           (dir mount; zsh history file inside)
    known_hosts          -> /home/dev/.ssh/known_hosts   (single-file mount)
    local/               -> /home/dev/.devcontainer-local (dir mount; the real .local files, see below)
```

glidepath alone also mounts `claude-api/ -> /home/dev/.claude-api` (its `scripts/claude_api.sh`
wrapper's config dir: API-run transcripts and `costs.tsv`). It is glidepath's convention, not
Claude's, so it lives in glidepath's `devcontainer.json`, not the template.

The rest of `/home/dev` stays the existing named volume.

### Container settings (in each project's `devcontainer.json`)

- `mounts`: the six bind mounts above, sources written as
  `${localEnv:HOME}/devcontainer-homes/<home-volume>/...` (exact Windows-safe form is the
  builder's call, keeping `devcontainer-init.ps1` working).
- `containerEnv` (not `remoteEnv`, so `podman exec` shells from `devcontainer-connect` get it
  too): `HISTFILE=/home/dev/.history/zsh_history` (prezto's history module honours a preset
  `HISTFILE`). **Do not set `CLAUDE_CONFIG_DIR`:** clauth owns it (see below).
- `initializeCommand` (runs on the Mac before the container is created): create the folders and
  touch `known_hosts`, so a missing source never blocks startup.

### How Claude Code is launched (clauth), found 2026-11-27

The owner starts Claude through `clauth start <profile> ...`. For each session clauth creates
`/home/dev/.clauth/profiles/<profile>/runtime-<pid>-<n>/`, sets `CLAUDE_CONFIG_DIR` to it, and fills it
with symlinks into `/home/dev/.claude` (`projects`, `history.jsonl`, `plugins`, `CLAUDE.md`,
`sessions`, `file-history`, ...) plus `.credentials.json -> /home/dev/.clauth/profiles/<p>/credentials.json`.
The only real file in a runtime is `.claude.json`, which clauth keeps in sync with the global
`/home/dev/.claude.json` (lock: `/home/dev/.clauth/.claude-json-sync.lock`). Runtimes are removed when the
session ends. So: transcripts land in `/home/dev/.claude/projects` through the symlinks (the
`/home/dev/.claude` mount covers them); `/home/dev/.clauth` (4.3 MB) holds credentials and per-session runtimes;
the global `/home/dev/.claude.json` is the one item a directory mount does not cover (deferred, see Non-goals).

Sizes (glidepath, 2026-11-21): `/home/dev/.claude` 3.0 GB, of which `projects` (transcripts) is 3.0 GB;
everything else is under 40 MB. Mounting all of `/home/dev/.claude` is therefore not bulk.

### Shell `.local` files (owner, 2026-11-30)

The dotfiles repo (`/Users/jspv/src/dotfiles`) loads per-machine overrides from `~/.zshrc.local`,
`~/.zprofile.local`, `~/.zshenv.local`, `~/.aliases.local`, `~/.bash_profile.local` and others,
always with an existence test that follows symlinks (`[[ -f ~/.zshrc.local ]] && source ...`).
In the container these hold real fixes (for example the 2026-11-30 `CLAUDECODE` alias fix in
`~/.zshrc.local`) and new ones will appear, so a fixed list of file mounts does not fit. Scope:
files **and folders** matching `/home/dev/.*.local` at the top level of home, as dotfiles' `link_file`
links both (`aws.symlink/` -> `~/.aws`). Never `/home/dev/.local` (XDG tools and caches, 13 GB): the
pattern does not match it, and the script excludes it by name as well.

Approach, borrowed from the dotfiles `link_file`: the real files live in the `local/` mount; each
`/home/dev/.<name>.local` is a symlink to `/home/dev/.devcontainer-local/.<name>.local`. A script in
the image, `persist-local`, keeps it that way and is idempotent and silent when nothing changes:

- `persist-local restore`, run by `postCreate.sh` (and `entrypoint.sh` on first run) **before**
  the dotfiles bootstrap: link every file in the mount into home. The mount copy wins; a plain
  file already in home is moved to `local/.replaced/<name>.<timestamp>` first. The bootstrap then
  finds the saved `.local` files instead of creating fresh ones.
- `persist-local adopt`, run by `postStartCommand` (every start) and at each new interactive zsh
  (next to the `/workspaces` guard): move every `/home/dev/.*.local` file or folder that is not a
  link into the mount and link it back (a linked folder is never broken by rename-saves, since tools
  write inside it). If the mount already has that name, the home file is a newer edit (a tool saved by
  rename and replaced the link: `sed -i`, editors, Claude's edits), so it wins and the old mount
  copy goes to `local/.replaced/`. A link into the mount whose target is gone (deleted on the Mac)
  is removed.

Known gap: an edit that replaces a link stays only in the volume until the next start or new
interactive shell. Rejected: changing the dotfiles to read `.local` files from another folder (edits
a repo shared with other machines, and misses tools that write `~/.x.local` directly); one file
mount per file (needs the list in advance, and a rename onto a mounted file fails).

### Claude Code settings

Unchanged. Claude Code's default 30-day transcript cleanup stays (owner's decision,
2026-11-27): sessions on the Mac follow Claude's normal retention, and Time Machine keeps older
copies for as long as its history reaches back.

### Guard against project data outside a mount

The tax repos were created by an agent with `sudo mkdir` under `/workspaces`, in the
container's own layer. Two cheap guards:

1. At each new **interactive** zsh in the container, list `/workspaces/*` entries that are not
   mount points (compare with `/proc/self/mountinfo`; never size or walk mounts) and print a
   warning if any exist. Non-interactive shells (agents' commands) must print nothing.
2. A line in the container's global Claude instructions (`/home/dev/.claude/CLAUDE.md`, now on the
   Mac): never create project folders under `/workspaces` unless they are bind mounts; ask.

### Template and `devcontainer-init`

- `python-next/.devcontainer/devcontainer.json` gets the mounts, `containerEnv` and
  `initializeCommand` for its default volume `home-python-next`.
- `devcontainer-init` (and `devcontainer-init.ps1`, kept in sync, ASCII only) already rewrites
  the home volume name; it must also rewrite the `devcontainer-homes/<volume>` paths.
- The image gains the interactive-shell guard; README and
  the repo `CLAUDE.md` document the layout. Rebuild and publish the image as usual.

### glidepath migration (home volume `python-next-home`, a legacy name kept as is)

1. Stop the glidepath container (no agents running).
2. Copy the items (the template's six, plus `/home/dev/.claude-api`; the `.local` files go into `local/`) from the volume into `/Users/jspv/devcontainer-homes/python-next-home/` with a
   throwaway container (read-only volume mount, stream to the Mac; do not write through the
   shared folder from inside the VM).
3. Verify counts against the volume (e.g. session `.jsonl` count, total bytes of `claude/`).
4. Edit glidepath's `devcontainer.json` (mounts, `containerEnv`, `initializeCommand`), rebuild
   the container, and check: `claude --resume` lists old sessions, `clauth` profiles work,
   `gh auth status` works, history is there, the `/workspaces` guard is quiet.
5. Leave the now-hidden copies in the volume for a week as a fallback; remove later.

### Time Machine and cleanup

After the migration is verified, check that nothing else in the VM is the only copy of
something: list volumes (today `python-next-home`, regenerable `vscode`), images (all rebuildable
from `/Users/jspv/src/devcontainers`), and running containers' `/workspaces` (the guard). Only glidepath
uses `python-next-home`; mchat and nemoclaw use their own volumes, which no longer exist. Then:
`tmutil addexclusion /Users/jspv/.local/share/containers/podman/machine`
(sticky, covers a recreated machine). Then remove the uncommitted `podman-backup` script and,
with the owner's OK, `/Users/jspv/Backups/podman` and `/Users/jspv/podman-rescue`.

## Verification before building (spikes, in a throwaway container)

1. **Done 2026-11-27/29 (see the spikes file):** `/home/dev/.claude.json` cannot be placed on the Mac
   (rename-written; clauth ignores `CLAUDE_CONFIG_DIR`; a symlink is replaced by clauth). Deferred.
2. **Sessions and clauth through virtio-fs.** With `/home/dev/.claude` and `/home/dev/.clauth` both bind-mounted:
   `clauth start` two sessions at once, write, resume one, `clauth switch` and `clauth daemon`;
   check that clauth's lock files (`.lock`, `.claude-json-sync.lock`, `rotation-locks/`,
   `usage-fetch.lock`) and Claude Code's own locks behave (no stuck or ignored locks), and no
   `Bad file descriptor` errors.
3. Single-file mount of `known_hosts`: `ssh` can append a new host.
4. `HISTFILE` from `containerEnv` is honoured by zsh in both VS Code terminals and
   `devcontainer-connect` (`podman exec`) shells.

## AWS (decided by the owner, 2026-11-27)

AWS credentials must never be made available to, or shared between, containers. Access is
granted per container, only when that container needs it (for example `aws login --remote`
inside it). This design therefore mounts, copies and backs up no AWS state of any kind, and
nothing in it may change that.

## Left to the builder

Exact mount syntax and Windows handling; the guard's implementation and wording; the
`settings.json` merge; how the image change is rolled out; README and `CLAUDE.md` wording;
the copy commands for the migration.
