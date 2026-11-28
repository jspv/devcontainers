# Devcontainer state on the host: spike findings (2026-11-27)

Plan: `docs/superpowers/plans/2026-11-27-devcontainer-state-on-host.md`, Task 1. Throwaway
containers only (`spike-*`, `spike-info`), removed afterwards. No real Claude session and no
token-refreshing clauth command was run.

CLAUDE_JSON_APPROACH: stop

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

## Decision

Neither (a) a clauth setting nor (b) a single-file mount can put `/home/dev/.claude.json` on
the Mac. Plan stopped after Task 1 for the owner's decision on `.claude.json`.
