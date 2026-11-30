#!/usr/bin/env bash
# Tests that devcontainer-init (and devcontainer-init.ps1) point the state mount at the home
# volume chosen for a project: ~/devcontainer-homes/<home-volume>, not the template's.
#   bash tests/test-devcontainer-init.sh
# Exits non-zero at the first failed assertion. Never touches real podman: a stand-in is put on
# PATH (no volumes listed, every image "present"), so nothing is built or created.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
VOL=home-plantest
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass() { echo "PASS $1"; }
fail() {
    echo "FAIL $1"; shift
    [ $# -gt 0 ] && printf '%s\n' "$@" | sed 's/^/     /'
    exit 1
}

mkdir -p "$tmp/bin"
printf '#!/bin/sh\nexit 0\n' > "$tmp/bin/podman"
chmod +x "$tmp/bin/podman"

# check_json <file> <home variable> <label>
check_json() {
    local f=$1 homevar=$2 label=$3
    [ -f "$f" ] || fail "$label: $f was not written"
    for want in \
        "source=$homevar/devcontainer-homes/$VOL,target=/home/dev/.devcontainer-state" \
        "devcontainer-homes/$VOL/history" \
        "\"source\": \"$VOL\""; do
        grep -qF -- "$want" "$f" || fail "$label: generated config lacks: $want" "$(cat "$f")"
    done
    if grep -q 'home-python-next' "$f"; then
        fail "$label: generated config still mentions home-python-next" "$(grep -n 'home-python-next' "$f")"
    fi
    # the initializeCommand must create the chosen volume's folders too
    grep '"initializeCommand"' "$f" | grep -qF "$VOL" || fail "$label: initializeCommand does not use $VOL"
}

# run_bash <mode number: 1 image, 2 copy> <project dir>
run_bash() {
    mkdir -p "$2"
    printf '%s\n' "$1" "" "" "$VOL" |
        PATH="$tmp/bin:$PATH" bash "$REPO/devcontainer-init" -d "$REPO" "$2" > "$tmp/out.txt" 2>&1 ||
        fail "devcontainer-init exited non-zero (mode $1)" "$(cat "$tmp/out.txt")"
}

# 1. image mode
run_bash 1 "$tmp/p-image"
check_json "$tmp/p-image/.devcontainer/devcontainer.json" '${localEnv:HOME}' "bash, image mode"
pass "devcontainer-init (image mode) uses devcontainer-homes/$VOL"

# 2. copy mode (the second rewrite block)
run_bash 2 "$tmp/p-copy"
check_json "$tmp/p-copy/.devcontainer/devcontainer.json" '${localEnv:HOME}' "bash, copy mode"
pass "devcontainer-init (copy mode) uses devcontainer-homes/$VOL"

# 3. devcontainer-init.ps1: ASCII only, and it carries the same rewrite
python3 -I -c "
import sys
bad = [i for i, b in enumerate(open(sys.argv[1], 'rb').read()) if b > 127]
sys.exit(1 if bad else 0)" "$REPO/devcontainer-init.ps1" || fail "devcontainer-init.ps1 must be ASCII only"
pass "devcontainer-init.ps1 is ASCII only"

for want in 'devcontainer-homes' 'USERPROFILE' 'powershell -NoProfile'; do
    grep -qF -- "$want" "$REPO/devcontainer-init.ps1" || fail "devcontainer-init.ps1 lacks the rewrite for: $want"
done
pass "devcontainer-init.ps1 rewrites the state paths (static check)"

grep -qF "devcontainer-homes/@@VOLUME@@/history" "$REPO/devcontainer-init.ps1" ||
    fail "devcontainer-init.ps1 initializeCommand must create devcontainer-homes/<volume>/history like the template"
grep -qE "'claude'|'clauth'|known_hosts" "$REPO/devcontainer-init.ps1" &&
    fail "devcontainer-init.ps1 still creates per-item host folders (the list replaced them)"
pass "devcontainer-init.ps1 creates the same host folder as the template (static check)"

# 4. run the ps1 for real when PowerShell is available
if command -v pwsh >/dev/null 2>&1; then
    mkdir -p "$tmp/p-ps1"
    printf '%s\n' 1 "" "" "$VOL" |
        PATH="$tmp/bin:$PATH" pwsh -NoProfile -File "$REPO/devcontainer-init.ps1" -d "$REPO" "$tmp/p-ps1" > "$tmp/out.txt" 2>&1 ||
        fail "devcontainer-init.ps1 exited non-zero" "$(cat "$tmp/out.txt")"
    check_json "$tmp/p-ps1/.devcontainer/devcontainer.json" '${localEnv:USERPROFILE}' "ps1, image mode"
    grep '"initializeCommand"' "$tmp/p-ps1/.devcontainer/devcontainer.json" | grep -qF 'powershell -NoProfile' ||
        fail "ps1: initializeCommand must be a powershell command"
    pass "devcontainer-init.ps1 (image mode) uses devcontainer-homes/$VOL with USERPROFILE"
else
    echo "SKIP ps1 run (no pwsh)"
fi

echo "ALL PASS"
