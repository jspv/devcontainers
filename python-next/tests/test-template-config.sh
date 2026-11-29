#!/usr/bin/env bash
# Tests for python-next/.devcontainer/devcontainer.json: the host-state mounts, HISTFILE and the
# initializeCommand that creates the host folders. Needs podman and the built python-next image.
#   bash python-next/tests/test-template-config.sh          (IMAGE=<tag> to test another image)
# Exits non-zero at the first failed assertion.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
CONFIG=${CONFIG:-$HERE/../.devcontainer/devcontainer.json}
IMAGE=${IMAGE:-python-next:latest}
VOLUME=${VOLUME:-home-python-next}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass() { echo "PASS $1"; }
fail() {
    echo "FAIL $1"; shift
    [ $# -gt 0 ] && printf '%s\n' "$@" | sed 's/^/     /'
    exit 1
}

# cfg <what> [home]: read the JSONC config and print one fact about it.
cfg() {
    python3 -I - "$CONFIG" "$1" "${2:-}" <<'PY'
import json, sys
path, what, home = sys.argv[1:4]
text = "\n".join(l for l in open(path).read().splitlines() if not l.lstrip().startswith("//"))
c = json.loads(text)

def mounts():
    for m in c.get("mounts", []):
        if isinstance(m, str):
            m = dict(kv.split("=", 1) if "=" in kv else (kv, "") for kv in m.split(","))
        yield m

host = [m for m in mounts() if "devcontainer-homes" in m.get("source", "")]
if what == "targets":
    print("\n".join(sorted(m["target"] for m in host)))
elif what == "bad-sources":
    import os
    prefix = "${localEnv:HOME}/devcontainer-homes/" + os.environ["VOLUME"] + "/"
    for m in mounts():
        s = m.get("source", "")
        if m.get("type") == "bind" and s != "/etc/localtime" and not s.startswith(prefix):
            print(s)
elif what == "histfile":
    print(c.get("containerEnv", {}).get("HISTFILE", ""))
elif what == "aws":
    print(sum(".aws" in json.dumps(m) for m in mounts()))
elif what == "init":
    print(c.get("initializeCommand", ""))
elif what == "vopts":
    for m in host:
        print(m["source"].replace("${localEnv:HOME}", home) + ":" + m["target"])
PY
}

# 1. Config shape.
want=$'/home/dev/.claude\n/home/dev/.clauth\n/home/dev/.config/gh\n/home/dev/.history\n/home/dev/.ssh/known_hosts'
got=$(cfg targets)
[ "$got" = "$want" ] || fail "host-state mount targets are wrong" "want:" "$want" "got:" "$got"
pass "exactly the five host-state mounts"

bad=$(VOLUME=$VOLUME cfg bad-sources)
[ -z "$bad" ] || fail "every host bind source must start with \${localEnv:HOME}/devcontainer-homes/$VOLUME/" "$bad"
pass "host sources live under devcontainer-homes/$VOLUME"

[ "$(cfg histfile)" = "/home/dev/.history/zsh_history" ] || fail "containerEnv.HISTFILE is wrong" "$(cfg histfile)"
pass "HISTFILE points into the history mount"

[ "$(cfg aws)" = "0" ] || fail "no mount may involve AWS"
pass "no AWS mounts"

n=$(grep -c 'CLAUDE_CONFIG_DIR' "$CONFIG")
[ "$n" -eq 0 ] || fail "CLAUDE_CONFIG_DIR must not appear in the config (clauth owns it)"
pass "CLAUDE_CONFIG_DIR is not set"

# 2. First start: the initializeCommand creates every host folder, and is safe to run again.
init=$(cfg init)
[ -n "$init" ] || fail "initializeCommand is missing"
base="$tmp/h/devcontainer-homes/$VOLUME"
mkdir -p "$tmp/h"
HOME="$tmp/h" sh -c "$init" || fail "initializeCommand failed on a first start" "$init"
for d in claude clauth gh history; do
    [ -d "$base/$d" ] || fail "initializeCommand did not create $base/$d"
done
[ -f "$base/known_hosts" ] || fail "initializeCommand did not create $base/known_hosts"
echo "github.com ssh-ed25519 KEEPME" > "$base/known_hosts"
HOME="$tmp/h" sh -c "$init" || fail "initializeCommand failed when run a second time"
grep -q KEEPME "$base/known_hosts" || fail "initializeCommand must not truncate an existing known_hosts"
pass "initializeCommand creates the host folders and is idempotent"

# 3. The mounts work: dev can write through every one, parents stay usable, files are owned by the Mac user.
args=()
while IFS= read -r s; do args+=(-v "$s"); done < <(cfg vopts "$tmp/h")
out=$(podman run --rm --userns=keep-id --network none --entrypoint sh -e HISTFILE="$(cfg histfile)" "${args[@]}" "$IMAGE" -c '
    set -e
    for d in .claude .clauth .config/gh .history; do echo ok > /home/dev/$d/probe; done
    echo "github.com ssh-ed25519 APPENDED" >> /home/dev/.ssh/known_hosts
    touch /home/dev/.config/other /home/dev/.ssh/other || echo "PARENT-NOT-WRITABLE"
    printenv HISTFILE' 2>&1)
printf '%s\n' "$out" | grep -q 'PARENT-NOT-WRITABLE' &&
    fail "dev cannot write to /home/dev/.config or /home/dev/.ssh (parents of nested mounts must be dev-owned)" "$out"
[ "$(printf '%s\n' "$out" | tail -1)" = "/home/dev/.history/zsh_history" ] || fail "HISTFILE is not visible in the container" "$out"
me=$(id -u)
for f in claude/probe clauth/probe gh/probe history/probe known_hosts; do
    [ -e "$base/$f" ] || fail "$f did not reach the Mac side" "$out"
    [ "$(python3 -I -c 'import os,sys;print(os.stat(sys.argv[1]).st_uid)' "$base/$f")" = "$me" ] ||
        fail "$f is not owned by the Mac user" "$out"
done
grep -q APPENDED "$base/known_hosts" || fail "the known_hosts append did not reach the Mac side"
pass "every mount is writable from the container, and its files reach the Mac owned by the Mac user"

echo "ALL PASS"
