# Devcontainer state on the host: spike findings (2026-11-27)

Plan: `docs/superpowers/plans/2026-11-27-devcontainer-state-on-host.md`, Task 1. Throwaway
containers only (`spike-*`, `spike-info`), removed afterwards. No real Claude session and no
token-refreshing clauth command was run.

CLAUDE_JSON_APPROACH: deferred

## 1. How `/home/dev/.claude.json` is written

Watched in the running glidepath container (6 `claude` processes under clauth), 19:36-19:49:

| file | inode before | inode after |
|---|---|---|
| `/home/dev/.claude.json` (global) | 92527205 | 92472479 |
| `.clauth/profiles/apple/runtime-3016-0/.claude.json` | 63398655 | 63341187 |
| `.clauth/profiles/apple/runtime-4243-0/.claude.json` | 135350990 | 135350988 |
| `.clauth/profiles/apple/runtime-5306-0/.claude.json` | 197519804 | 197354616 |

All changed inode in the same second (mtime 1795826940): the files are replaced by rename
(write a temp file, rename over). **A single-file mount is ruled out** (a rename onto a file
mount point fails), and so is a symlink (the rename replaces it).

## 2. Can clauth keep the global file elsewhere?

No. `clauth --help`, `start/info/sessions/which --help`, `profiles.toml` and the per-profile
`config.toml` name no store or `.claude.json` location. The only environment variables in the
binary are `CLAUDE_CONFIG_DIR`, `CLAUDE_CODE_SUBAGENT_MODEL`, `CLAUTH_DELEGATE_SESSION_ID`,
`CLAUTH_MCP_DEPTH`, `CLAUTH_NO_UPDATE`. `clauth info <session>` reports the storage path
`/home/dev/.claude/projects/...` with `CLAUDE_CONFIG_DIR` unset, set to an empty folder, and set
to `/home/dev/.claude`: clauth's global store is fixed at `~/.claude` (and `~/.claude.json`).

## 3. Locks and writes through virtio-fs (two containers, one Mac folder): all pass

- `flock` held in `spike-a` makes `flock -n` in `spike-b` exit 1.
- `fcntl.lockf` exclusive lock in `spike-a` blocks `spike-b` (`BlockingIOError`).
- 20,000 appended lines from each container at once: 40,000 lines, 20,000 each, 0 malformed.
- Write temp + `mv` over a file inside the mounted folder works.
- A Unix socket can be created in the mounted folder.
- No `Bad file descriptor` in either container.

## 4. Single-file mount and env: pass, with one limitation

- `ssh -o StrictHostKeyChecking=accept-new` appended GitHub's key through the `known_hosts`
  file mount; it is visible in the Mac file.
- `HISTFILE` set at container creation is seen by `podman exec` shells.
- Limitation: `ssh-keygen -R <host>` cannot rewrite the mounted file (`mkstemp: Permission
  denied`; it rewrites by rename). It fails safely, file unchanged. Remove hosts on the Mac side.

## 5. Symlink `/home/dev/.claude.json` -> a file in the mounted folder (owner's suggestion, 2026-11-29)

Throwaway container, no network, the `~/.claude` folder mounted from the Mac, symlink
`/home/dev/.claude.json -> /home/dev/.claude/claude.json`:

- **Claude Code alone: works.** After `claude mcp add` and `claude mcp remove` the symlink was
  intact (same inode) and the file inside the mount was updated (3 -> 893 bytes). Claude
  resolves the link and does its write-and-rename next to the target.
- **Under clauth: fails.** `clauth start <profile> -- mcp add ...` (profile built from *fake*
  credentials) replaced the symlink with a regular 893-byte file at `/home/dev/.claude.json`,
  and the file inside the mount stayed at its original 3 bytes. clauth renames its temp file
  over the link itself. The owner launches Claude through clauth, so a symlink would silently
  stop saving `.claude.json` to the Mac.

## Decision

Not possible by (a) a clauth setting, (b) a single-file mount, or (c) a symlink. Owner decision
(2026-11-29): `.claude.json` is left out of this work and revisited when clauth honors
`CLAUDE_CONFIG_DIR`; a bug report is being filed with clauth. The plan continues without it.

Update (owner, 2026-11-30): `.claude.json` is now listed "for now". The symlink is still replaced
by clauth's rename, but `devcontainer-persist adopt` re-links it at each new shell and container
start (the newer file wins), so the Mac copy is at most that old. Revisit when clauth is fixed.

## Follow-up: remove the set-aside copies (after 2026-12-04)

The glidepath migration (2026-11-30) left copies to fall back on. Once the new setup has run for a
few days, remove them:

- In the `python-next-home` volume (from inside the glidepath container, or a throwaway container
  with the volume mounted): `/home/dev/.claude.conflict-20261130T174821`, `.clauth.conflict-…`,
  `.claude-api.conflict-…`, `.codegraphcontext.conflict-…`, both `.config.conflict-…` (about 4 GB),
  and the old `/home/dev/.zsh_history`. Also `/home/dev/.claude.json.bak-20261118` and the stale
  `/home/dev/.claude.json.tmp.*`.
- On the Mac: the files in `~/devcontainer-homes/python-next-home/.replaced/` dated 20261130T1748*.
- `~/podman-rescue` (3.9 GB, an earlier rescue copy) if the owner agrees; Time Machine has it.
