#!/usr/bin/env bash
#
# workspaces-guard
# Warn about anything under /workspaces that is not a host mount.
#
# A bind mount keeps a project on the host, where Time Machine backs it up. Anything else
# created under /workspaces lives only in this container's own layer and is lost on a
# rebuild or a VM loss. Called from /etc/zshrc for interactive shells only, so agents'
# commands never see the output. Prints one line per offending entry. Never sizes or walks
# a mount. Always exits 0.

shopt -s nullglob dotglob

[ -d /workspaces ] || exit 0

# Mount points: /proc/self/mountinfo field 5 (a space in a path is escaped as \040).
mapfile -t mounts < <(awk '{print $5}' /proc/self/mountinfo | sed 's/\\040/ /g')

# If /workspaces itself is a host mount, everything in it is on the host.
for m in "${mounts[@]}"; do
    [ "$m" = /workspaces ] && exit 0
done

# True when $1 is a mount point, or a folder that contains one.
is_mount_or_holds_one() {
    local entry=$1 m
    for m in "${mounts[@]}"; do
        [[ $m == "$entry" || $m == "$entry"/* ]] && return 0
    done
    return 1
}

for entry in /workspaces/*; do
    is_mount_or_holds_one "$entry" && continue
    echo "warning: $entry is not a host mount; it lives only in this container and is lost on a rebuild"
done
exit 0
