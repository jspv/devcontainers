#!/usr/bin/env bash
# Tests for python-next/.devcontainer/devcontainer.json and the image's list of kept items: the one
# state mount, its environment, the lifecycle hooks, and that kept data reaches the Mac.
# Needs podman and the built python-next image.
#   bash python-next/tests/test-template-config.sh          (IMAGE=<tag> to test another image)
# Exits non-zero at the first failed assertion.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
CONFIG=${CONFIG:-$HERE/../.devcontainer/devcontainer.json}
POSTCREATE=$HERE/../postCreate.sh
IMAGE=${IMAGE:-python-next:latest}
# One state folder per project, named after the project folder (devcontainer tooling fills it in).
STATE_SRC='${localEnv:HOME}/devcontainer-homes/${localWorkspaceFolderBasename}'
PROJECT=myproj
STATE=/home/dev/.devcontainer-state
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass() { echo "PASS $1"; }
fail() {
    echo "FAIL $1"; shift
    [ $# -gt 0 ] && printf '%s\n' "$@" | sed 's/^/     /'
    exit 1
}

# cfg <what>: read the JSONC config and print one fact about it.
cfg() {
    python3 -I - "$CONFIG" "$1" <<'PY'
import json, sys
path, what = sys.argv[1:3]
text = "\n".join(l for l in open(path).read().splitlines() if not l.lstrip().startswith("//"))
c = json.loads(text)

def mounts():
    for m in c.get("mounts", []):
        if isinstance(m, str):
            m = dict(kv.split("=", 1) if "=" in kv else (kv, "") for kv in m.split(","))
        yield m

if what == "binds":
    for m in mounts():
        if m.get("type") == "bind" and m.get("source") != "/etc/localtime":
            print(m["source"] + " -> " + m["target"])
elif what == "aws":
    print(sum(".aws" in json.dumps(m) for m in mounts()))
elif what.startswith("env:"):
    print(c.get("containerEnv", {}).get(what[4:], ""))
else:
    print(c.get(what, ""))
PY
}

# 1. Config shape: one state mount, its environment and hooks.
got=$(cfg binds)
[ "$got" = "$STATE_SRC -> $STATE" ] || fail "expected exactly one state bind mount" "want: $STATE_SRC -> $STATE" "got:" "$got"
pass "exactly one state mount: devcontainer-homes/<project folder> -> $STATE"

[ "$(cfg env:HISTFILE)" = "$STATE/history/zsh_history" ] || fail "containerEnv.HISTFILE is wrong" "$(cfg env:HISTFILE)"
[ "$(cfg env:DEVCONTAINER_PERSIST_CONF)" = '${containerWorkspaceFolder}/.devcontainer/persist.conf' ] ||
    fail "containerEnv.DEVCONTAINER_PERSIST_CONF is wrong" "$(cfg env:DEVCONTAINER_PERSIST_CONF)"
pass "HISTFILE and DEVCONTAINER_PERSIST_CONF are set in containerEnv"

[ "$(cfg postStartCommand)" = "/usr/local/bin/devcontainer-persist adopt" ] || fail "postStartCommand is wrong" "$(cfg postStartCommand)"
r=$(grep -n 'devcontainer-persist restore' "$POSTCREATE" | head -1 | cut -d: -f1)
d=$(grep -n 'setup-dotfiles' "$POSTCREATE" | head -1 | cut -d: -f1)
[ -n "$r" ] && [ -n "$d" ] && [ "$r" -lt "$d" ] || fail "postCreate.sh must run 'devcontainer-persist restore' before setup-dotfiles"
last=$(grep -o 'devcontainer-persist [a-z]*' "$POSTCREATE" | tail -1)
[ "$last" = "devcontainer-persist restore" ] ||
    fail "postCreate.sh must end with 'devcontainer-persist restore' (saved copies beat files an installer rewrote)" "last: $last"
pass "restore runs at creation before the dotfiles and again at the end; adopt runs at every start"

[ "$(cfg aws)" = "0" ] || fail "no mount may involve AWS"
grep -q 'CLAUDE_CONFIG_DIR' "$CONFIG" && fail "CLAUDE_CONFIG_DIR must not appear in the config (clauth owns it)"
pass "no AWS mounts and no CLAUDE_CONFIG_DIR"

# 2. First start: initializeCommand creates the state folder, and is safe to run again.
init=$(cfg initializeCommand)
[ -n "$init" ] || fail "initializeCommand is missing"
mkdir -p "$tmp/h"
# the devcontainer tooling substitutes ${localWorkspaceFolderBasename} before running it
init=$(printf '%s' "$init" | sed 's/\${localWorkspaceFolderBasename}/'"$PROJECT"'/g')
HOME="$tmp/h" sh -c "$init" || fail "initializeCommand failed on a first start" "$init"
base="$tmp/h/devcontainer-homes/$PROJECT"
[ -d "$base/history" ] || fail "initializeCommand did not create $base/history"
echo keep > "$base/history/zsh_history"
HOME="$tmp/h" sh -c "$init" || fail "initializeCommand failed when run a second time"
grep -q keep "$base/history/zsh_history" || fail "initializeCommand must not touch existing data"
pass "initializeCommand creates the state folder and is idempotent"

# 3. The image's default list.
list=$(podman run --rm --entrypoint cat "$IMAGE" /etc/devcontainer-persist.conf | sed 's/#.*//; s/[[:space:]]*$//' | grep -v '^$')
for want in .claude/ .clauth/ .config/ .ssh/known_hosts .gitconfig .claude.json saved/ '.?*.local'; do
    printf '%s\n' "$list" | grep -qxF -- "$want" || fail "/etc/devcontainer-persist.conf lacks $want" "$list"
done
pass "the image lists .claude/ .clauth/ .config/ .ssh/known_hosts .gitconfig .claude.json saved/ .?*.local"

# 4. Kept data reaches the Mac through the mount, owned by the Mac user; HISTFILE is visible.
out=$(podman run --rm --userns=keep-id --network none --entrypoint bash -e HISTFILE="$(cfg env:HISTFILE)" \
    -v "$base:$STATE" "$IMAGE" -c '
    set -e
    /usr/local/bin/devcontainer-persist restore 2>/dev/null
    echo ok > ~/.claude/probe
    echo ok > ~/.config/probe
    echo "github.com ssh-ed25519 APPENDED" >> ~/.ssh/known_hosts
    /usr/local/bin/devcontainer-persist adopt 2>/dev/null
    echo ": 1:0;echo hi" >> "$HISTFILE"
    printenv HISTFILE' 2>&1)
[ "$(printf '%s\n' "$out" | tail -1)" = "$STATE/history/zsh_history" ] || fail "HISTFILE is not visible in the container" "$out"
me=$(id -u)
for f in home/.claude/probe home/.config/probe home/.ssh/known_hosts history/zsh_history; do
    [ -e "$base/$f" ] || fail "$f did not reach the Mac side" "$out"
    [ "$(python3 -I -c 'import os,sys;print(os.stat(sys.argv[1]).st_uid)' "$base/$f")" = "$me" ] ||
        fail "$f is not owned by the Mac user" "$out"
done
grep -q APPENDED "$base/home/.ssh/known_hosts" || fail "the known_hosts append did not reach the Mac side"
pass "kept items and history reach the Mac through the one mount, owned by the Mac user"

echo "ALL PASS"
