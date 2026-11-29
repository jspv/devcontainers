#!/usr/bin/env bash
#
# add-workspaces-rule.sh
# Add the "no project folders outside host mounts" rule to the container's global Claude
# instructions ($HOME/.claude/CLAUDE.md). Idempotent; keeps whatever is already there.
# Called by postCreate.sh.

set -eu

file="$HOME/.claude/CLAUDE.md"
marker='<!-- workspaces-rule -->'

mkdir -p "$(dirname "$file")"
if [ -f "$file" ] && grep -qF "$marker" "$file"; then
    exit 0
fi
{
    [ -s "$file" ] && printf '\n'
    printf '%s\n%s\n' "$marker" \
        'Never create project folders under /workspaces unless they are bind mounts from the host; anything else is lost when the container is rebuilt. Ask the user first.'
} >> "$file"
