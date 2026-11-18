#!/usr/bin/env bash
set -e
DOTFILES_ROOT="${DOTFILES_ROOT:-/opt/dotfiles}"
echo "Updating dotfiles..."
git -C "$DOTFILES_ROOT" pull --recurse-submodules
echo "Skipping Claude Code — native binary auto-updates."
echo "Updating OpenAI Codex..."
npm install -g @openai/codex@latest
echo "Updating Playwright..."
uv tool install --upgrade playwright
echo "Updating Rust toolchain..."
rustup update stable
echo "Updating clauth..."
cargo install clauth --locked
echo "Updating rtk..."
cargo install --git https://github.com/rtk-ai/rtk --locked rtk
echo "Done."
