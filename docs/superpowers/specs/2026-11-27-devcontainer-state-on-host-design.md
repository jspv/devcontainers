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
  the shell override files `/home/dev/.*.local` (owner 2026-11-30); and whatever later lines in
  the list add, with no other change. Code already survives (bind mounts).
- Adding a kept item is one line in a list (image-wide or per project).
- Works for every future project created from the `python-next` template, including several
  devcontainers at once. Each project has its own state folder (owner, 2026-11-30); projects that
  share a home volume (an existing feature of this repo) share installed tools, not kept items.
- glidepath is migrated with no loss of its current sessions or logins.
- The VM disk can then be excluded from Time Machine.

## Non-goals

- Keeping installed tools (Claude Code, Codex, npm globals, uv tools, cargo bins): `postCreate`
  reinstalls them. Keeping caches (numba, uv, npm, venvs, `.cache`): they rebuild.
- Keeping the global `/home/dev/.claude.json` live on the Mac. clauth ignores a user-set
  `CLAUDE_CONFIG_DIR` and replaces the file by rename (see the spike findings). It was deferred
  (owner, 2026-11-29), then listed as a kept file "for now" (owner, 2026-11-30): `adopt` re-links
  it after each rename, so the Mac copy is as new as the last new shell or container start.
  Revisit when clauth is fixed.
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

### One mount and a list (owner, 2026-11-30)

Things to keep get added over time, so adding one must be a one-line change, not edits to every
project's mounts, the init scripts and their tests. So each container has **one** bind mount, fixed
for good, and **a list** says what in home lives there.

```
Mac (source)                                       container
/Users/jspv/devcontainer-homes/<project>/      ->  /home/dev/.devcontainer-state   (the one bind mount)
    home/          the kept items, at their paths relative to home (home/.claude/, home/.ssh/known_hosts, ...)
    history/       zsh_history (HISTFILE points here directly)
    .replaced/     older copies set aside by the script (files only), same relative paths + a timestamp
```

One folder per **project**, named after the project folder (`${localWorkspaceFolderBasename}`, filled
in by the devcontainer tooling) (owner, 2026-11-30; it was one per home volume, but a volume name such
as `python-next-home` reads as the image, and the owner expects one folder per devcontainer). The rest
of `/home/dev` stays the existing named volume. Two projects sharing a volume see the same links
(`~/.claude -> /home/dev/.devcontainer-state/home/.claude`), each resolved through its own mount; a
kept file present in only one project's folder is unlinked in the other until it exists there.

**The list.** One entry per line, a path relative to home; `#` comments and blank lines ignored.
A trailing `/` means a folder, a glob (`*`, `?`, `[`) in the last component means "whatever matches,
file or folder", anything else is a file. The image ships `/etc/devcontainer-persist.conf`:

```
.claude/
.clauth/
.config/            # whole directory: gh login, app config and API keys (owner, 2026-11-30)
.ssh/known_hosts
.gitconfig          # git identity (owner, 2026-11-30)
.claude.json        # for now, see Non-goals (owner, 2026-11-30)
saved/              # loose files to keep, e.g. notes (owner, 2026-11-30)
.?*.local           # dotfiles' per-machine overrides, files or folders (owner, 2026-11-30)
```

A project adds its own items in `<workspace>/.devcontainer/persist.conf` (found through
`DEVCONTAINER_PERSIST_CONF`; a missing file is fine). glidepath's has `.claude-api/` (its
`scripts/claude_api.sh` wrapper's config dir: API-run transcripts and `costs.tsv`), which is
glidepath's convention, not Claude's. Refused entries, with a warning: absolute paths, `..`,
anything inside `.devcontainer-state`, and `.local` itself (XDG tools and caches, 13 GB).

**The script, `devcontainer-persist restore|adopt`**, in the image. Each kept item in home is a
symlink to `/home/dev/.devcontainer-state/home/<path>`, in the style of the dotfiles' `link_file`.
Idempotent, and silent when nothing changes; one stderr line per action.

- `restore`, run by `postCreate.sh` (and `entrypoint.sh` on first run) **before** the dotfiles
  bootstrap and tool installs, and again **after** them (final review, 2026-11-30: a final `adopt`
  let an installer's fresh file silently beat the saved one): for every item, make the link. A listed folder with no saved
  copy is created empty in the store first, so tools write to the Mac from the start. A listed file
  is not created (an empty `.claude.json` reads as corrupt); it is kept once it exists. If home already
  has a real item: a file is moved to `.replaced/` (the saved copy wins); a folder follows the folder
  rule below.
- `adopt`, run by `postStartCommand` (every start) and at each new interactive zsh (next to the
  `/workspaces` guard): re-link anything that is a real item again. A file is a newer edit (a tool
  saved by rename and replaced the link: `sed -i`, `ssh-keygen -R`, editors, Claude's edits), so it
  wins, quietly, and the old store copy goes to `.replaced/`. A folder follows the folder rule. New matches of a glob are moved into the store and linked. A file link (listed or
  glob) into the store with no target (deleted on the Mac) is removed; a listed folder's missing target
  is recreated empty. Links that point anywhere else are left alone (a listed item linked elsewhere
  gets a warning).

- Folders, both modes: a home folder moves into the store when the saved one is missing or
  **empty** (final review: an empty store folder used to win, which is how the `.config` incident
  ended up in the volume); an empty home folder gives way to the saved one; otherwise the home folder
  is renamed `<path>.conflict-<timestamp>` **in the volume** (a cheap rename) with a warning.
- `.replaced/` keeps the newest 5 copies of each item plus the newest copy of each of the last 7 days
  (`.claude.json` is re-saved in almost every shell, so 5 alone could age out the real copy in a day).
- Concurrency (final review): runs take `flock` on `.devcontainer-state/.lock` (works across
  containers, spike 3); the interactive-shell hook skips a busy run instead of waiting. A home path
  is only ever replaced by `mv -T --exchange` (an atomic swap), never deleted and re-created, and the
  store copy is swapped the same way, so neither is ever missing; whatever the swap took out of home
  is compared with the saved copy and, if different (a tool wrote meanwhile), saved as the newer one.
- Only a mounted state folder counts (`mountpoint -q`): an empty mount-point folder left in the
  volume by a run without the mount must not collect state.

Known gap: an edit that replaces a file's link stays only in the volume until the next start or new
interactive shell.

### Container settings (in each project's `devcontainer.json`, identical for every project)

- `mounts`: the home volume, plus
  `type=bind,source=${localEnv:HOME}/devcontainer-homes/${localWorkspaceFolderBasename},target=/home/dev/.devcontainer-state`.
- `containerEnv` (not `remoteEnv`, so `podman exec` shells from `devcontainer-connect` get it
  too): `HISTFILE=/home/dev/.devcontainer-state/history/zsh_history` (prezto's history module honours
  a preset `HISTFILE`; zsh may rewrite it by rename, so it is not a symlinked item) and
  `DEVCONTAINER_PERSIST_CONF=${containerWorkspaceFolder}/.devcontainer/persist.conf`.
  **Do not set `CLAUDE_CONFIG_DIR`:** clauth owns it (see below).
- `initializeCommand` (runs on the Mac before the container is created): `mkdir -p` the
  `history/` folder (which creates the state folder), so a missing source never blocks startup.
- `postStartCommand`: `/usr/local/bin/devcontainer-persist adopt`.

Approaches for this part: **one mount and a list (chosen)**; one bind mount per item (the first
build, 2026-11-27..30: every new item meant edits in each project's mounts, both init scripts and
their tests); generating per-item mounts from a list in `devcontainer-init` (existing projects
would still need regenerating for each new item). Cost of the choice: `.claude`, `.clauth` and
`.config` are symlinks rather than mount points; a tool that refuses a symlinked folder would show
up in the glidepath checks.

### How Claude Code is launched (clauth), found 2026-11-27

The owner starts Claude through `clauth start <profile> ...`. For each session clauth creates
`/home/dev/.clauth/profiles/<profile>/runtime-<pid>-<n>/`, sets `CLAUDE_CONFIG_DIR` to it, and fills it
with symlinks into `/home/dev/.claude` (`projects`, `history.jsonl`, `plugins`, `CLAUDE.md`,
`sessions`, `file-history`, ...) plus `.credentials.json -> /home/dev/.clauth/profiles/<p>/credentials.json`.
The only real file in a runtime is `.claude.json`, which clauth keeps in sync with the global
`/home/dev/.claude.json` (lock: `/home/dev/.clauth/.claude-json-sync.lock`). Runtimes are removed when the
session ends. So: transcripts land in `/home/dev/.claude/projects` through the symlinks (the
`/home/dev/.claude` mount covers them); `/home/dev/.clauth` (4.3 MB) holds credentials and per-session runtimes;
the global `/home/dev/.claude.json` is the one item a directory mount does not cover (a listed file, see Non-goals).

Sizes (glidepath, 2026-11-21): `/home/dev/.claude` 3.0 GB, of which `projects` (transcripts) is 3.0 GB;
everything else is under 40 MB. Mounting all of `/home/dev/.claude` is therefore not bulk.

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

- `python-next/.devcontainer/devcontainer.json` gets the mount, `containerEnv`,
  `initializeCommand` and `postStartCommand`, all per project through `${localWorkspaceFolderBasename}`.
- `devcontainer-init` (and `devcontainer-init.ps1`, kept in sync, ASCII only) already rewrites
  the home volume name; it leaves the per-project state path alone (the `.ps1` switches it to
  `${localEnv:USERPROFILE}` and makes `initializeCommand` a PowerShell command).
- The image gains the interactive-shell guard; README and
  the repo `CLAUDE.md` document the layout. Rebuild and publish the image as usual.

### glidepath migration (home volume `python-next-home`, a legacy name kept as is)

Done 2026-11-30 into `devcontainer-homes/python-next-home`, then renamed to
`devcontainer-homes/glidepath` when folders became per project (owner, same day).

1. Stop the glidepath container (no agents running).
2. Copy the listed items (the image's list plus `/home/dev/.claude-api`) from the volume into
   `/Users/jspv/devcontainer-homes/python-next-home/home/` at the same relative paths, and
   `.zsh_history` into `history/zsh_history`, with a
   throwaway container (read-only volume mount, stream to the Mac; do not write through the
   shared folder from inside the VM).
3. Verify counts against the volume (e.g. session `.jsonl` count, total bytes of `claude/`).
4. Edit glidepath's `devcontainer.json` (as the template) and add `.devcontainer/persist.conf`
   with `.claude-api/`, rebuild
   the container, and check: `claude --resume` lists old sessions, `clauth` profiles work,
   `gh auth status` works, history is there, the `/workspaces` guard is quiet.
5. On that first start, `restore` renames the old real folders in the volume to
   `<path>.conflict-<timestamp>` and files go to `.replaced/`: that is the week-long fallback;
   remove later.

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
