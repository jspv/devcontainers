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
#   restore  At container creation, before tools install: link every item. A listed folder with no
#            saved copy is created empty in the store, so tools write to the host from the start. A
#            listed file is not created (an empty file can read as corrupt, e.g. ~/.claude.json); it
#            is kept once it exists.
#            Something already in home: an empty folder is removed, a file is set aside in
#            .replaced/ (the saved copy wins), a non-empty folder is renamed <path>.conflict-<time>
#            in place (a cheap rename in the volume, never copied to the host) with a warning.
#   adopt    At every start and new interactive shell: re-link anything that became a real item
#            again. A file is a newer edit (a tool saved by rename over the link), so it wins,
#            quietly (routine for ~/.claude.json), and the old saved copy goes to .replaced/, which
#            keeps the newest 5 copies of each item. Folders follow the restore rule. New files and
#            glob matches move into the store. A file link whose saved copy is gone is removed; a
#            listed folder whose saved copy is gone is recreated empty.
#
# Silent when nothing changes; one "devcontainer-persist: ..." line on stderr per action. Without a
# state folder (e.g. a plain `podman run` without the mount) it does nothing. Exit status is 1 if
# any action failed, 2 for bad usage.
#
# Environment (mainly for tests): DEVCONTAINER_STATE_DIR, DEVCONTAINER_PERSIST_SYSTEM_CONF,
# DEVCONTAINER_PERSIST_CONF.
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
# The state folder's path relative to home, if it is inside home: never a kept item itself.
STATE_REL=
case "$STATE" in "$HOME"/*) STATE_REL=${STATE#"$HOME"/} ;; esac

[ -d "$STATE" ] || exit 0

status=0
say() { echo "devcontainer-persist: $*" >&2; }
failed() { say "error: $*"; status=1; }
stamp() { date +%Y%m%dT%H%M%S; }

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

KEEP_REPLACED=5

# set_aside <path> <rel>: move a file (or the store's copy) into .replaced/<rel>.<time>, then
# remove all but the newest $KEEP_REPLACED copies of <rel> (the names sort by time).
set_aside() {
    local dest="$REPLACED/$2.$(stamp)" old
    local -a copies
    [ -e "$dest" ] && dest="$dest.$$"
    mkdir -p "$(dirname "$dest")" && mv "$1" "$dest" || return 1
    copies=("$REPLACED/$2".[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9]*)
    if [ ${#copies[@]} -gt $KEEP_REPLACED ]; then
        for old in "${copies[@]:0:${#copies[@]}-KEEP_REPLACED}"; do rm -rf "$old"; done
    fi
    return 0
}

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

    if [ -e "$h" ]; then
        if [ ! -e "$s" ] && [ ! -L "$s" ]; then
            mkdir -p "$(dirname "$s")" && mv "$h" "$s" && say "moved ~/$rel to the state folder" ||
                { failed "cannot move ~/$rel to the state folder"; return 0; }
        elif [ -d "$h" ]; then
            if [ -z "$(ls -A "$h")" ]; then
                rmdir "$h" || { failed "cannot remove empty ~/$rel"; return 0; }
            else
                c="$h.conflict-$(stamp)"
                mv "$h" "$c" || { failed "cannot set aside ~/$rel"; return 0; }
                say "warning: ~/$rel was a separate folder; kept it as ~/${c#"$HOME"/} and linked the saved one (conflict)"
            fi
        elif [ "$MODE" = restore ]; then
            set_aside "$h" "$rel" || { failed "cannot set aside ~/$rel"; return 0; }
            say "restored the saved ~/$rel; the one found in home is in .replaced/"
        else
            set_aside "$s" "$rel" && mv "$h" "$s" || { failed "cannot save the newer ~/$rel"; return 0; }
            ln -s "$s" "$h" || failed "cannot link ~/$rel"
            return 0
        fi
    elif [ ! -e "$s" ]; then
        [ $listed = 1 ] && [ "$kind" = dir ] || return 0
        mkdir -p "$s" || { failed "cannot create $s"; return 0; }
    fi

    mkdir -p "$(dirname "$h")" && ln -s "$s" "$h" && say "linked ~/$rel" || failed "cannot link ~/$rel"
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
