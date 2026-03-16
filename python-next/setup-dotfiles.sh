#!/usr/bin/env bash
#
# setup-dotfiles.sh
# Clones the dotfiles repo (if not already present) and runs its bootstrap.

set -e

DOTFILES_ROOT="${DOTFILES_ROOT:-/opt/dotfiles}"
DOTFILES_REPO="${DOTFILES_REPO:-https://github.com/jspv/dotfiles.git}"

# ── Clone dotfiles if not present ────────────────────────────────────
if [ ! -d "$DOTFILES_ROOT/.git" ]; then
  echo "Cloning dotfiles from $DOTFILES_REPO"
  git clone --recursive "$DOTFILES_REPO" "$DOTFILES_ROOT"
fi

# ── Run the dotfiles bootstrap (force mode, no prompts) ──────────────
cd "$DOTFILES_ROOT"
"$DOTFILES_ROOT/script/bootstrap" -f
