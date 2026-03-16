#!/usr/bin/env bash
set -e
DOTFILES_ROOT="${DOTFILES_ROOT:-/opt/dotfiles}"
echo "Updating dotfiles..."
git -C "$DOTFILES_ROOT" pull --recurse-submodules
echo "Updating Claude Code..."
npm install -g @anthropic-ai/claude-code@latest
echo "Updating OpenAI Codex..."
npm install -g @openai/codex@latest
echo "Updating Playwright..."
uv tool install --upgrade playwright
echo "Done."
