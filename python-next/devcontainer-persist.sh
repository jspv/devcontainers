#!/usr/bin/env bash
# devcontainer-persist restore|adopt
#
# Keeps chosen items of the home folder on the host. The container has one bind mount from the
# host, the state folder (default ~/.devcontainer-state); each kept item lives in its home/
# subfolder at the same path relative to home, and home holds a symlink to it:
#     ~/.claude  ->  ~/.devcontainer-state/home/.claude
#
# What is kept is a list, one entry per line, a path relative to home ('#' starts a comment):
#     .claude/            a folder (trailing /)
#     .ssh/known_hosts    a file
#     .?*.local           a glob in the last part: whatever matches, file or folder
# Lists: /etc/devcontainer-persist.conf (the image's), then each file in DEVCONTAINER_PERSIST_CONF
# (colon-separated; a project sets it to its .devcontainer/persist.conf). Missing lists are skipped.
# Adding an item is one line in a list; nothing else changes.
#
#   restore  At container creation: link every item; postCreate runs it before the dotfiles and
#            tool installs, and again after them. A listed folder with no saved copy is created
#            empty in the store, so tools write to the host from the start. A listed file is not
#            created (an empty file can read as corrupt, e.g. ~/.claude.json); it is kept once it
#            exists. A file found in home is set aside in .replaced/ (the saved copy wins).
#   adopt    At every start and new interactive shell: re-link anything that became a real item
#            again. A file is a newer edit (a tool saved by rename over the link), so it wins,
#            quietly (routine for ~/.claude.json), and the old saved copy goes to .replaced/. New
#            files and glob matches move into the store. A file link whose saved copy is gone is
#            removed; a listed folder whose saved copy is gone is recreated empty.
#   Folders, both modes: a home folder moves into the store when the saved one is missing or
#            empty; an empty home folder gives way to the saved one; otherwise the home folder is
#            renamed <path>.conflict-<time> in place (in the volume) with a warning.
#   .replaced/ keeps the newest 5 copies of each item, plus the newest copy of each of the last
#            7 days.
#
# Safe to run several times at once, from several containers: runs take a lock in the state folder
# (DEVCONTAINER_PERSIST_NOWAIT=1, used by the interactive-shell hook, skips the run if it is busy).
# A home path is only ever replaced by an atomic swap, so it is never missing; a write a tool makes
# to it during a run is kept (the newer file wins).
#
# Silent when nothing changes; one "devcontainer-persist: ..." line on stderr per action. Without a
# mounted state folder (e.g. a plain `podman run` without the mount, even if the empty mount point
# is left in the volume) it does nothing. Exit status is 1 if any action failed, 2 for bad usage.
#
# Environment (mainly for tests): DEVCONTAINER_STATE_DIR, DEVCONTAINER_PERSIST_SYSTEM_CONF,
# DEVCONTAINER_PERSIST_CONF, DEVCONTAINER_PERSIST_NOWAIT.
set -u
shopt -s nullglob

MODE=${1:-}
case "$MODE" in
    restore|adopt) ;;
    *) echo "usage: devcontainer-persist restore|adopt" >&2; exit 2 ;;
esac

STATE=${DEVCONTAINER_STATE_DIR:-$HOME/.devcontainer-state}
SYSTEM_CONF=${DEVCONTAINER_PERSIST_SYSTEM_CONF:-/etc/devcontainer-persist.conf}
STORE=$STATE/home
REPLACED=$STATE/.replaced
KEEP_NEWEST=5
KEEP_DAYS=7
TMP_TAG=.devcontainer-persist.$$
# The state folder's path relative to home, if it is inside home: never a kept item itself.
STATE_REL=
case "$STATE" in "$HOME"/*) STATE_REL=${STATE#"$HOME"/} ;; esac

# Only a mounted state folder holds state: an empty directory left behind as a mount point must not.
[ -d "$STATE" ] && mountpoint -q "$STATE" || exit 0

status=0
say() { echo "devcontainer-persist: $*" >&2; }
failed() { say "error: $*"; status=1; }
stamp() { date +%Y%m%dT%H%M%S; }

exec 9>>"$STATE/.lock" || { say "error: cannot open $STATE/.lock"; exit 1; }
if [ -n "${DEVCONTAINER_PERSIST_NOWAIT:-}" ]; then
    flock -n 9 || exit 0
else
    flock -w 120 9 || { say "error: another devcontainer-persist run is still busy"; exit 1; }
fi

# The list entries, comments and blank lines removed, in list order.
list_entries() {
    local conf line
    local -a confs=("$SYSTEM_CONF")
    if [ -n "${DEVCONTAINER_PERSIST_CONF:-}" ]; then
        local IFS=:
        # shellcheck disable=SC2206
        confs+=($DEVCONTAINER_PERSIST_CONF)
    fi
    for conf in "${confs[@]}"; do
        [ -f "$conf" ] || continue
        while IFS= read -r line || [ -n "$line" ]; do
            line=${line%%#*}
            line=${line#"${line%%[![:space:]]*}"}
            line=${line%"${line##*[![:space:]]}"}
            [ -n "$line" ] && printf '%s\n' "$line"
        done < "$conf"
    done
}

# check_entry <entry>: 0 if safe to act on; otherwise warn and return 1.
check_entry() {
    local entry=$1 path=${1%/} why=
    case "$entry" in
        /*) why="it is an absolute path" ;;
    esac
    case "/$path/" in
        */../*|*/./*|//) why="it contains . or .. or is empty" ;;
    esac
    if [ -z "$why" ] && [ "$path" = .local ]; then
        why="~/.local holds installed tools and caches"
    fi
    if [ -z "$why" ] && [ -n "$STATE_REL" ]; then
        case "$path" in "$STATE_REL"|"$STATE_REL"/*) why="it is inside the state folder" ;; esac
    fi
    if [ -z "$why" ]; then
        case "$(dirname "$path")" in *[\*\?\[]*) why="a glob is only allowed in the last part" ;; esac
    fi
    if [ -n "$why" ]; then
        say "refused list entry '$entry': $why"
        return 1
    fi
}

# set_aside <path> <rel>: move a file (or a store copy) to .replaced/<rel>.<time>, then prune the
# copies of <rel>: keep the newest $KEEP_NEWEST and the newest of each of the last $KEEP_DAYS days.
set_aside() {
    local dest="$REPLACED/$2.$(stamp)" c day cutoff i n seen=" "
    local -a copies
    [ -e "$dest" ] && dest="$dest.$$"
    mkdir -p "$(dirname "$dest")" && mv -- "$1" "$dest" || return 1
    copies=("$REPLACED/$2".[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9]*)
    n=${#copies[@]}
    cutoff=$(date -d "$KEEP_DAYS days ago" +%Y%m%d)
    for ((i = n - 1; i >= 0; i--)); do        # newest first (the names sort by time)
        c=${copies[i]}
        day=${c#"$REPLACED/$2".}
        day=${day:0:8}
        if [ $((n - 1 - i)) -lt $KEEP_NEWEST ] ||
            { [ "$day" -ge "$cutoff" ] && [ "${seen#* "$day" }" = "$seen" ]; }; then
            seen+="$day "
        else
            rm -rf -- "$c"
        fi
    done
    return 0
}

# link_in <home path> <store path>: make the home path a link to the store path, by an atomic swap
# if something is there, so the path is never missing. What it replaced is left at $SWAPPED.
link_in() {
    local h=$1 s=$2 tmp="$1$TMP_TAG"
    SWAPPED=
    mkdir -p "$(dirname "$h")" || return 1
    ln -sT -- "$s" "$h" 2>/dev/null && return 0
    rm -rf -- "$tmp"
    ln -sT -- "$s" "$tmp" && mv -T --exchange -- "$tmp" "$h" || { rm -f -- "$tmp"; return 1; }
    SWAPPED=$tmp
}

# store_file <file> <store path> <rel>: copy the file into the store; an existing saved copy is
# swapped out atomically (the store path is never missing) and set aside.
store_file() {
    local f=$1 s=$2 new="$2$TMP_TAG"
    mkdir -p "$(dirname "$s")" && cp -p -- "$f" "$new" || { rm -f -- "$new"; return 1; }
    if [ -e "$s" ] || [ -L "$s" ]; then
        mv -T --exchange -- "$new" "$s" || { rm -f -- "$new"; return 1; }
        set_aside "$new" "$3"
    else
        mv -T -- "$new" "$s"
    fi
}

# settle <home path> <store path> <rel>: deal with what link_in swapped out. A file with the same
# content as the saved copy is dropped; a different file (a tool wrote during the run) is the newer
# version and is saved; anything else is kept beside the link as <path>.conflict-<time>.
settle() {
    local h=$1 s=$2 rel=$3 c
    [ -n "$SWAPPED" ] || return 0
    if [ -f "$SWAPPED" ] && [ ! -L "$SWAPPED" ] && cmp -s -- "$SWAPPED" "$s"; then
        rm -f -- "$SWAPPED"
    elif [ -f "$SWAPPED" ] && [ ! -L "$SWAPPED" ]; then
        store_file "$SWAPPED" "$s" "$rel" && rm -f -- "$SWAPPED"
    else
        c="$h.conflict-$(stamp)"
        [ -e "$c" ] && c="$c.$$"
        mv -- "$SWAPPED" "$c" && say "warning: kept what replaced ~/$rel as ~/${c#"$HOME"/}"
    fi
}

# save_home_file <home path> <store path> <rel>: the home file is the newest version: save it,
# link it, and keep any write that landed meanwhile.
save_home_file() {
    store_file "$1" "$2" "$3" && link_in "$1" "$2" && settle "$1" "$2" "$3"
}

# move_dir_in <home path> <store path>: copy a home folder into the store (replacing a missing or
# empty saved one), link it, and bring over files created in home during the copy.
move_dir_in() {
    local h=$1 s=$2 new="$2$TMP_TAG"
    mkdir -p "$(dirname "$s")" && cp -a -- "$h" "$new" || { rm -rf -- "$new"; return 1; }
    if [ -d "$s" ]; then rmdir -- "$s" || { rm -rf -- "$new"; return 1; }; fi
    mv -T -- "$new" "$s" && link_in "$h" "$s" || return 1
    if [ -n "$SWAPPED" ]; then
        cp -a --update=none -- "$SWAPPED"/. "$s"/ 2>/dev/null
        rm -rf -- "$SWAPPED"
    fi
}

empty_dir() { [ -d "$1" ] && [ -z "$(ls -A -- "$1")" ]; }

# keep <rel> <kind: dir|file|glob>: make ~/<rel> a link to the store, by the rules above.
keep() {
    local rel=$1 kind=$2 h="$HOME/$1" s="$STORE/$1" c
    local listed=1
    [ "$kind" = glob ] && listed=0

    if [ -L "$h" ]; then
        if [ "$(readlink "$h")" != "$s" ]; then
            [ $listed = 1 ] && say "warning: ~/$rel links to $(readlink "$h"), not the state folder; it is not kept"
            return 0
        fi
        [ -e "$s" ] && return 0
        if [ $listed = 1 ] && [ "$kind" = dir ]; then
            mkdir -p "$s" && say "recreated ~/$rel (its saved copy was gone)" || failed "cannot recreate $s"
        else
            rm -f "$h" && say "removed ~/$rel (its saved copy was deleted)" || failed "cannot remove ~/$rel"
        fi
        return 0
    fi

    if [ -d "$h" ]; then
        if [ ! -e "$s" ] || empty_dir "$s"; then
            move_dir_in "$h" "$s" && say "moved ~/$rel to the state folder" ||
                failed "cannot move ~/$rel to the state folder"
        elif empty_dir "$h"; then
            link_in "$h" "$s" && rmdir -- "$SWAPPED" || failed "cannot link ~/$rel"
        else
            c="$h.conflict-$(stamp)"
            [ -e "$c" ] && c="$c.$$"
            if link_in "$h" "$s" && mv -- "$SWAPPED" "$c"; then
                say "warning: ~/$rel was a separate folder; kept it as ~/${c#"$HOME"/} and linked the saved one (conflict)"
            else
                failed "cannot set aside ~/$rel"
            fi
        fi
        return 0
    fi

    if [ -e "$h" ]; then
        if [ ! -e "$s" ] && [ ! -L "$s" ]; then
            save_home_file "$h" "$s" "$rel" && say "moved ~/$rel to the state folder" ||
                failed "cannot move ~/$rel to the state folder"
        elif [ "$MODE" = restore ]; then
            if link_in "$h" "$s" && set_aside "$SWAPPED" "$rel"; then
                say "restored the saved ~/$rel; the one found in home is in .replaced/"
            else
                failed "cannot restore ~/$rel"
            fi
        else
            save_home_file "$h" "$s" "$rel" || failed "cannot save the newer ~/$rel"
        fi
        return 0
    fi

    if [ ! -e "$s" ]; then
        [ $listed = 1 ] && [ "$kind" = dir ] || return 0
        mkdir -p "$s" || { failed "cannot create $s"; return 0; }
    fi
    link_in "$h" "$s" && settle "$h" "$s" "$rel" && say "linked ~/$rel" || failed "cannot link ~/$rel"
}

# keep_glob <entry>: keep every match of the glob, in home or in the store.
keep_glob() {
    local dir pat rel name m seen=$'\n'
    dir=$(dirname "$1")
    pat=$(basename "$1")
    for m in "$HOME/$dir"/$pat "$STORE/$dir"/$pat; do
        name=$(basename "$m")
        [ "$dir" = . ] && rel=$name || rel=$dir/$name
        case "$seen" in *$'\n'"$rel"$'\n'*) continue ;; esac
        seen+=$rel$'\n'
        [ "$rel" = .local ] && continue
        [ -n "$STATE_REL" ] && [ "$rel" = "$STATE_REL" ] && continue
        # a link pointing somewhere else is not ours
        if [ -L "$HOME/$rel" ] && [ "$(readlink "$HOME/$rel")" != "$STORE/$rel" ]; then
            continue
        fi
        keep "$rel" glob
    done
}

mkdir -p "$STORE" || { say "error: cannot create $STORE"; exit 1; }

while IFS= read -r entry; do
    check_entry "$entry" || continue
    case "$(basename "$entry")" in
        *[\*\?\[]*) keep_glob "$entry" ;;
        *)
            if [ "${entry%/}" != "$entry" ]; then keep "${entry%/}" dir; else keep "$entry" file; fi
            ;;
    esac
done < <(list_entries)

exit $status
