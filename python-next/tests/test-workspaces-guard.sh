#!/usr/bin/env bash
# Tests for workspaces-guard and add-workspaces-rule.sh, run against the built python-next image.
#   bash python-next/tests/test-workspaces-guard.sh          (IMAGE=<tag> to test another image)
# Exits non-zero at the first failed assertion.
set -u
IMAGE=${IMAGE:-python-next:latest}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/proj" "$tmp/nested"

pass() { echo "PASS $1"; }
fail() {
    echo "FAIL $1"; shift
    [ $# -gt 0 ] && printf '%s\n' "$@" | sed 's/^/     /'
    exit 1
}

# Run a shell snippet as root in a throwaway container. /workspaces/proj is a host mount, and
# /workspaces/parent holds nothing but a host mount (/workspaces/parent/child).
ctr() {
    podman run --rm --userns=keep-id --user 0 --network none --entrypoint sh \
        -v "$tmp/proj:/workspaces/proj" -v "$tmp/nested:/workspaces/parent/child" \
        "$IMAGE" -c "$1" 2>&1
}
warnings() { printf '%s\n' "$1" | grep -c '^warning: /workspaces/'; }

# 1. A stray folder is reported once, by name, in an interactive shell.
out=$(ctr 'mkdir -p /workspaces/stray && touch /workspaces/stray/f; sudo -u dev -H zsh -i -c true')
n=$(warnings "$out")
[ "$n" -eq 1 ] || fail "stray folder: want exactly 1 warning, got $n" "$out"
printf '%s\n' "$out" | grep -q '^warning: /workspaces/stray is not a host mount; it lives only in this container and is lost on a rebuild$' ||
    fail "stray folder: warning text is wrong" "$out"
pass "interactive shell warns once about a stray folder"

# 2. Mounts, and a folder that only contains a mount, are never reported (same output as above).
printf '%s\n' "$out" | grep -qE '^warning: /workspaces/(proj|parent)' &&
    fail "host mounts must not be reported" "$out"
pass "mount points and folders holding a mount are not reported"

# 3. A non-interactive shell (an agent's command) prints nothing.
out=$(ctr 'mkdir -p /workspaces/stray && touch /workspaces/stray/f; sudo -u dev -H zsh -c true')
[ -z "$out" ] || fail "non-interactive shell must print nothing" "$out"
pass "non-interactive shell prints nothing"

# 4. With nothing stray, an interactive shell prints no warning.
out=$(ctr 'sudo -u dev -H zsh -i -c true')
n=$(warnings "$out")
[ "$n" -eq 0 ] || fail "no stray folder: want 0 warnings, got $n" "$out"
pass "no warning when everything under /workspaces is a mount"

# 5. A hidden stray folder is reported too.
out=$(ctr 'mkdir -p /workspaces/.hidden-stray && touch /workspaces/.hidden-stray/f; sudo -u dev -H zsh -i -c true')
printf '%s\n' "$out" | grep -q '^warning: /workspaces/.hidden-stray is not a host mount' ||
    fail "hidden stray folder must be reported" "$out"
pass "hidden stray folder is reported"

# 6. add-workspaces-rule.sh creates the file, appends once, and keeps existing content.
out=$(ctr 'export HOME=/tmp/h; mkdir -p $HOME; add-workspaces-rule.sh; add-workspaces-rule.sh;
    grep -c "<!-- workspaces-rule -->" $HOME/.claude/CLAUDE.md;
    grep -c "Never create project folders under /workspaces" $HOME/.claude/CLAUDE.md')
[ "$(printf '%s\n' "$out" | tail -2 | tr '\n' ' ')" = "1 1 " ] || fail "rule: want the marker and the rule exactly once" "$out"
out=$(ctr 'export HOME=/tmp/h2; mkdir -p $HOME/.claude; echo "keep me" > $HOME/.claude/CLAUDE.md;
    add-workspaces-rule.sh; add-workspaces-rule.sh;
    grep -c "keep me" $HOME/.claude/CLAUDE.md; grep -c "<!-- workspaces-rule -->" $HOME/.claude/CLAUDE.md')
[ "$(printf '%s\n' "$out" | tail -2 | tr '\n' ' ')" = "1 1 " ] || fail "rule: existing content must be kept, marker added once" "$out"
pass "rule is added once and existing CLAUDE.md content is kept"

# 7. When /workspaces itself is a host mount, everything in it is on the host: report nothing.
mkdir -p "$tmp/whole/d" && touch "$tmp/whole/f"
out=$(podman run --rm --userns=keep-id --user 0 --network none --entrypoint sh \
    -v "$tmp/whole:/workspaces" "$IMAGE" -c 'sudo -u dev -H zsh -i -c true' 2>&1)
n=$(warnings "$out")
[ "$n" -eq 0 ] || fail "/workspaces is a host mount: want 0 warnings, got $n" "$out"
pass "nothing is reported when /workspaces itself is a host mount"

echo "ALL PASS"
