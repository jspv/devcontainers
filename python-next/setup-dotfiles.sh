#!/usr/bin/env bash
#
# setup-dotfiles.sh
# Clones the dotfiles repo (if not already present) and runs its bootstrap.

set -e

DOTFILES_ROOT="${DOTFILES_ROOT:-/opt/dotfiles}"
DOTFILES_REPO="${DOTFILES_REPO:-https://github.com/jspv/dotfiles.git}"

# Prevent git from blocking on credential prompts — fail fast instead of hanging
export GIT_TERMINAL_PROMPT=0

# ── Clone dotfiles if not present ────────────────────────────────────
if [ ! -d "$DOTFILES_ROOT/.git" ]; then
  echo "Cloning dotfiles from $DOTFILES_REPO"
  git clone --recursive "$DOTFILES_REPO" "$DOTFILES_ROOT"
fi

# ── Run the dotfiles bootstrap (force mode, non-interactive) ─────────
# Redirect stdin from /dev/null so installers that check [ -t 0 ] see a
# non-TTY and skip interactive prompts (e.g. git identity setup).
# Individual installer failures are non-fatal — don't prevent reaching the shell.
cd "$DOTFILES_ROOT"
"$DOTFILES_ROOT/script/bootstrap" -f < /dev/null || echo "warning: dotfiles bootstrap exited with errors (some tools may be unavailable)"
