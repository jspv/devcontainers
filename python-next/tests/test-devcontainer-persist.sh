#!/usr/bin/env bash
# Tests for devcontainer-persist: the items named in the lists are kept in the state mount
# (/home/dev/.devcontainer-state/home/...) and linked back into home.
#   bash python-next/tests/test-devcontainer-persist.sh     (IMAGE=<tag> to test another image)
# Each case runs in a fresh container from the image, with a fresh state folder from the Mac
# mounted on /home/dev/.devcontainer-state. Exits non-zero at the first failed assertion.
set -u
IMAGE=${IMAGE:-python-next:latest}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
me=$(id -u)

pass() { echo "PASS $1"; }
fail() {
    echo "FAIL $1"; shift
    [ $# -gt 0 ] && printf '%s\n' "$@" | sed 's/^/     /'
    exit 1
}

# Shell prelude for every case: P runs the script; bad() records a failed check.
PRELUDE='
S=/home/dev/.devcontainer-state
P=/usr/local/bin/devcontainer-persist
bad() { echo "BAD $*"; }
islink() { [ -L "$1" ] && [ "$(readlink "$1")" = "$2" ] || bad "$1 is not a link to $2 ($(ls -ld "$1" 2>&1))"; }
'

# case_run <name> <script>: run the script as dev in a new container with $tmp/<name> as the state.
# Leaves the script's output in $out; the case fails if any line starts with BAD.
out=
case_run() {
    local name=$1 script=$2
    mkdir -p "$tmp/$name"
    out=$(podman run --rm --userns=keep-id --network none --entrypoint bash \
        -v "$tmp/$name:/home/dev/.devcontainer-state" "$IMAGE" -c "$PRELUDE$script" 2>&1)
    if printf '%s\n' "$out" | grep -q '^BAD'; then
        fail "$name" "$out"
    fi
}

owner() { python3 -I -c 'import os,sys;print(os.lstat(sys.argv[1]).st_uid)' "$1"; }

# The script must exist at all (otherwise every case below would fail in a confusing way).
podman run --rm --entrypoint test "$IMAGE" -x /usr/local/bin/devcontainer-persist ||
    fail "/usr/local/bin/devcontainer-persist is not in the image"

# 1. restore on a fresh state: every listed folder is linked and created empty in the store. A listed
#    file is not created (an empty ~/.claude.json would read as corrupt); it is kept once it exists.
case_run fresh '
$P restore 2>/dev/null
for d in .claude .clauth .config; do islink ~/$d $S/home/$d; [ -d $S/home/$d ] || bad "no store folder $d"; done
{ [ -e ~/.ssh/known_hosts ] || [ -L ~/.ssh/known_hosts ] || [ -e $S/home/.ssh/known_hosts ]; } && bad "a missing listed file was created"
echo k > ~/.ssh/known_hosts
$P adopt 2>/dev/null
islink ~/.ssh/known_hosts $S/home/.ssh/known_hosts
'
for f in home/.claude home/.clauth home/.config home/.ssh/known_hosts; do
    [ -e "$tmp/fresh/$f" ] || fail "fresh: $f did not reach the Mac"
    [ "$(owner "$tmp/fresh/$f")" = "$me" ] || fail "fresh: $f is not owned by the Mac user"
done
pass "restore links listed folders (created empty); a listed file is kept once it exists"

# 2. restore: the saved copy of a file wins; the file found in home is set aside.
mkdir -p "$tmp/saved/home"
echo SAVED > "$tmp/saved/home/.zshrc.local"
case_run saved '
echo SKEL > ~/.zshrc.local
$P restore 2>/dev/null
islink ~/.zshrc.local $S/home/.zshrc.local
[ "$(cat ~/.zshrc.local)" = SAVED ] || bad "content is $(cat ~/.zshrc.local)"
'
grep -qx SKEL "$tmp"/saved/.replaced/.zshrc.local.* 2>/dev/null || fail "saved: the home copy was not set aside in .replaced/"
pass "restore: the saved file wins and the one in home is kept in .replaced/"

# 3. restore, with saved copies of both folders: an empty folder in home is replaced quietly; a
#    non-empty one is set aside in the volume. (With no saved copy, a home folder simply moves in.)
mkdir -p "$tmp/folders/home/.config" "$tmp/folders/home/.clauth"
echo saved > "$tmp/folders/home/.clauth/s"
case_run folders '
mkdir -p ~/.config ~/.clauth && echo x > ~/.clauth/x
$P restore 2>&1
islink ~/.config $S/home/.config
islink ~/.clauth $S/home/.clauth
c=$(ls -d ~/.clauth.conflict-* 2>/dev/null)
[ -n "$c" ] && [ "$(cat "$c/x")" = x ] || bad "~/.clauth was not set aside with its contents"
ls -d ~/.config.conflict-* >/dev/null 2>&1 && bad "an empty folder must not be set aside"
[ "$(cat ~/.clauth/s)" = saved ] || bad "~/.clauth does not show the saved copy"
true
'
printf '%s\n' "$out" | grep -q 'clauth.*conflict' || fail "folders: no warning about ~/.clauth" "$out"
pass "restore: empty home folders are replaced, non-empty ones are set aside with a warning"

# 4. adopt: new matches of a glob, file or folder, move into the store and are linked back.
case_run glob '
$P restore 2>/dev/null
echo n > ~/.new.local
mkdir ~/.dir.local && echo b > ~/.dir.local/b
$P adopt 2>/dev/null
islink ~/.new.local $S/home/.new.local
islink ~/.dir.local $S/home/.dir.local
[ "$(cat ~/.dir.local/b)" = b ] || bad "folder content lost"
'
[ -f "$tmp/glob/home/.new.local" ] && [ -f "$tmp/glob/home/.dir.local/b" ] || fail "glob: items did not reach the Mac"
pass "adopt moves new glob matches (files and folders) into the store and links them"

# 5. adopt: a file whose link was replaced by a rename-save is the newer edit and wins.
mkdir -p "$tmp/renamed/home/.ssh"
echo OLD > "$tmp/renamed/home/.ssh/known_hosts"
case_run renamed '
$P restore 2>/dev/null
rm ~/.ssh/known_hosts && echo NEW > ~/.ssh/known_hosts
o=$($P adopt 2>&1)
[ -z "$o" ] || bad "re-saving a renamed file is routine and must be quiet: $o"
islink ~/.ssh/known_hosts $S/home/.ssh/known_hosts
[ "$(cat ~/.ssh/known_hosts)" = NEW ] || bad "content is $(cat ~/.ssh/known_hosts)"
'
[ "$(cat "$tmp/renamed/home/.ssh/known_hosts")" = NEW ] || fail "renamed: the store does not hold the new edit"
grep -qx OLD "$tmp"/renamed/.replaced/.ssh/known_hosts.* 2>/dev/null || fail "renamed: the old copy was not kept in .replaced/"
pass "adopt: a file replaced by a rename-save wins (quietly), the old copy is kept in .replaced/"

# 6. adopt: dangling glob links are removed; a listed folder deleted from the store is recreated.
case_run dangling '
$P restore 2>/dev/null
ln -s $S/home/.gone.local ~/.gone.local
rm -rf $S/home/.clauth
echo g > ~/.gitconfig; $P adopt 2>/dev/null; rm $S/home/.gitconfig
$P adopt 2>/dev/null
{ [ -e ~/.gitconfig ] || [ -L ~/.gitconfig ]; } && bad "dangling ~/.gitconfig link was not removed"
{ [ -e ~/.gone.local ] || [ -L ~/.gone.local ]; } && bad "dangling ~/.gone.local was not removed"
islink ~/.clauth $S/home/.clauth
[ -d $S/home/.clauth ] || bad "store folder .clauth was not recreated"
true
'
pass "adopt removes dangling file links and recreates deleted listed folders"

# 6b. .replaced/ keeps only the newest 5 copies of each item.
mkdir -p "$tmp/prune/home/.ssh" "$tmp/prune/.replaced/.ssh"
echo OLD > "$tmp/prune/home/.ssh/known_hosts"
for i in 1 2 3 4 5 6 7; do echo "v$i" > "$tmp/prune/.replaced/.ssh/known_hosts.2026010${i}T000000"; done
echo other > "$tmp/prune/.replaced/.ssh/known_hosts_other.20260101T000000"
case_run prune '
$P restore 2>/dev/null
rm ~/.ssh/known_hosts && echo NEW > ~/.ssh/known_hosts
$P adopt 2>/dev/null
'
n=$(ls "$tmp/prune/.replaced/.ssh" | grep -c '^known_hosts\.')
[ "$n" -eq 5 ] || fail "prune: expected 5 copies of known_hosts in .replaced/, found $n" "$(ls "$tmp/prune/.replaced/.ssh")"
grep -qx OLD "$tmp"/prune/.replaced/.ssh/known_hosts.2026[1-9]* || fail "prune: the newest copy was not kept"
[ -e "$tmp/prune/.replaced/.ssh/known_hosts.20260101T000000" ] && fail "prune: the oldest copy was kept"
[ -e "$tmp/prune/.replaced/.ssh/known_hosts_other.20260101T000000" ] || fail "prune: another item's copy was removed"
pass ".replaced/ keeps the newest 5 copies of each item"

# 6c. Copies from the last 7 days survive pruning (the newest of each day), beyond the newest 5.
mkdir -p "$tmp/daily/home/.ssh"
echo OLD > "$tmp/daily/home/.ssh/known_hosts"
case_run daily '
R=$S/.replaced/.ssh; mkdir -p $R
for d in 1 2 3 4 5 6 7 8 9; do echo "d$d" > $R/known_hosts.$(date -d "$d days ago" +%Y%m%d)T120000; done
for n in 1 2 3 4 5 6; do echo "t$n" > $R/known_hosts.$(date +%Y%m%d)T00000$n; done
$P restore 2>/dev/null
rm ~/.ssh/known_hosts && echo NEW > ~/.ssh/known_hosts
$P adopt 2>/dev/null
for d in 1 2 3 4 5 6 7; do ls $R/known_hosts.$(date -d "$d days ago" +%Y%m%d)T* >/dev/null 2>&1 || bad "the copy from $d days ago was removed"; done
for d in 8 9; do ls $R/known_hosts.$(date -d "$d days ago" +%Y%m%d)T* >/dev/null 2>&1 && bad "the copy from $d days ago was kept"; done
n=$(ls $R | grep -c "^known_hosts\.$(date +%Y%m%d)T")
[ "$n" -eq 5 ] || bad "expected the newest 5 copies from today, found $n"
true
'
pass ".replaced/ also keeps the newest copy of each of the last 7 days"

# 6d. An empty saved folder does not beat a full one in home: the home folder moves in.
mkdir -p "$tmp/emptystore/home/.config"
case_run emptystore '
mkdir -p ~/.config/app && echo x > ~/.config/app/f
o=$($P adopt 2>&1)
islink ~/.config $S/home/.config
[ "$(cat ~/.config/app/f 2>/dev/null)" = x ] || bad "the home folder content is not in the store"
ls -d ~/.config.conflict-* >/dev/null 2>&1 && bad "a conflict folder was made for an empty saved folder"
case "$o" in *conflict*) bad "warned about a conflict: $o" ;; esac
true
'
[ -f "$tmp/emptystore/home/.config/app/f" ] || fail "emptystore: the home folder did not reach the Mac"
pass "an empty saved folder is replaced by the full folder from home"

# 6e. Many adopt runs at once, while a tool keeps saving a kept file by rename over its link:
#     the file is never missing, no run fails, and the last write ends up saved.
case_run race '
$P restore 2>/dev/null
echo v0 > ~/.claude.json; $P adopt 2>/dev/null
: > /tmp/errs
( for i in $(seq 1 300); do echo "v$i" > ~/.cj.tmp; mv ~/.cj.tmp ~/.claude.json; done; touch /tmp/writer.done ) &
for a in 1 2 3 4 5 6; do
  ( while [ ! -e /tmp/writer.done ]; do $P adopt 2>>/tmp/errs || echo "adopt exited $?" >> /tmp/errs; done ) &
done
miss=0
while [ ! -e /tmp/writer.done ]; do [ -e ~/.claude.json ] || miss=$((miss+1)); done
wait
$P adopt 2>>/tmp/errs || echo "final adopt exited $?" >> /tmp/errs
[ "$miss" -eq 0 ] || bad "~/.claude.json was missing $miss times while adopt ran"
[ -s /tmp/errs ] && bad "adopt reported errors: $(sort /tmp/errs | uniq -c | head -5)"
islink ~/.claude.json $S/home/.claude.json
[ "$(cat $S/home/.claude.json)" = v300 ] || bad "the last write was lost: the store holds $(cat $S/home/.claude.json)"
true
'
pass "concurrent adopt runs never lose a write, never leave the file missing, never fail"

# 7. A project list adds items; a missing list file is skipped quietly.
case_run project '
printf "# glidepath\n.claude-api/\n" > /tmp/p.conf
DEVCONTAINER_PERSIST_CONF=/tmp/p.conf:/tmp/missing.conf $P restore 2>&1
islink ~/.claude-api $S/home/.claude-api
'
printf '%s\n' "$out" | grep -q missing && fail "project: a missing list file must be skipped quietly" "$out"
pass "a project list (DEVCONTAINER_PERSIST_CONF) adds items; missing list files are skipped"

# 8. Unsafe entries are refused with a warning and nothing is done for them.
case_run refused '
printf "/etc/x\n../x\n.devcontainer-state/x\n.local/\n" > /tmp/bad.conf
DEVCONTAINER_PERSIST_SYSTEM_CONF=/tmp/bad.conf $P restore 2>&1
[ -e /etc/x ] && bad "/etc/x was created"
[ -L ~/.local ] && bad "~/.local was linked"
[ -e $S/home/.local ] && bad "~/.local reached the store"
true
'
n=$(printf '%s\n' "$out" | grep -c 'refus')
[ "$n" -eq 4 ] || fail "refused: expected 4 warnings, got $n" "$out"
pass "absolute paths, .., the state folder and ~/.local are refused"

# 9. Things not on the lists are left alone.
case_run alone '
mkdir -p ~/.local/keep && echo f > ~/.local/keep/f
ln -s /tmp/x ~/.other.local
$P restore 2>/dev/null; $P adopt 2>/dev/null
[ -L ~/.local ] && bad "~/.local was linked"
[ "$(cat ~/.local/keep/f)" = f ] || bad "~/.local content changed"
[ -L ~/.zshrc ] && bad "~/.zshrc was linked"
[ "$(readlink ~/.other.local)" = /tmp/x ] || bad "~/.other.local was changed"
true
'
pass "~/.local, ~/.zshrc and links pointing elsewhere are left alone"

# 10. Running again changes nothing and prints nothing.
case_run again '
echo z > ~/.zshrc.local
$P restore 2>/dev/null; $P adopt 2>/dev/null
snap() { find ~ -maxdepth 2 -not -path "*/.devcontainer-state/*" -printf "%p %y %l\n" | sort; find $S -printf "%p %y %s %T@\n" | sort; }
before=$(snap)
o=$($P restore 2>&1; $P adopt 2>&1)
[ -z "$o" ] || bad "second run printed: $o"
[ "$before" = "$(snap)" ] || bad "second run changed something"
true
'
pass "a second restore and adopt change nothing and print nothing"

# 11b. A state folder that is only an empty directory (left as a mount point in the volume, but not
#      mounted now): silent no-op, nothing is created or linked.
out=$(podman run --rm --userns=keep-id --network none --entrypoint bash "$IMAGE" -c '
mkdir -p ~/.devcontainer-state
/usr/local/bin/devcontainer-persist restore; r1=$?
/usr/local/bin/devcontainer-persist adopt; r2=$?
echo "rc=$r1$r2"
[ -z "$(ls -A ~/.devcontainer-state)" ] || echo "created: $(ls -A ~/.devcontainer-state)"
[ -L ~/.claude ] && echo "linked ~/.claude"
true' 2>&1)
[ "$out" = "rc=00" ] || fail "unmounted state: expected silence and exit 0" "$out"
pass "a state folder that is not mounted is ignored, silently"

# 11. No state folder (plain podman run without the mount): silent no-op.
out=$(podman run --rm --userns=keep-id --network none --entrypoint bash "$IMAGE" -c '
DEVCONTAINER_STATE_DIR=/nonexistent /usr/local/bin/devcontainer-persist adopt; echo "rc=$?"' 2>&1)
[ "$out" = "rc=0" ] || fail "no state: expected silence and exit 0" "$out"
pass "without a state folder it does nothing, silently"

# 12. Interactive zsh adopts; non-interactive zsh prints nothing.
case_run hook '
$P restore 2>/dev/null
echo h > ~/.hook.local
zsh -i -c true >/dev/null 2>&1
islink ~/.hook.local $S/home/.hook.local
echo q > ~/.quiet.local
o=$(zsh -c true 2>&1)
[ -z "$o" ] || bad "non-interactive zsh printed: $o"
[ -L ~/.quiet.local ] && bad "non-interactive zsh must not adopt"
true
'
pass "interactive zsh adopts, non-interactive zsh stays silent"

echo "ALL PASS"
