#!/usr/bin/env bash
#
# install-tools.sh
# Installs Claude Code, Codex, and Playwright if not already present.
# Called by both entrypoint.sh (podman run) and postCreate.sh (VS Code).

# Claude Code (native binary — auto-updates in the background)
if ! command -v claude &>/dev/null; then
    echo "Installing Claude Code..."
    curl -fsSL https://claude.ai/install.sh | bash
fi

# Codex
if ! command -v codex &>/dev/null; then
    echo "Installing OpenAI Codex..."
    npm install -g @openai/codex@latest
fi

# TypeScript Language Server — LSP support for Claude Code
if ! command -v typescript-language-server &>/dev/null; then
    echo "Installing typescript-language-server..."
    npm install -g typescript-language-server
fi

# Python Language Server — LSP support for Claude Code
if ! uv tool list 2>/dev/null | grep -q "^pyright"; then
    echo "Installing pyright..."
    uv tool install pyright
fi

# Bash Language Server — LSP support for shell scripts
if ! command -v bash-language-server &>/dev/null; then
    echo "Installing bash-language-server..."
    npm install -g bash-language-server
fi

# Playwright — uv tool (no browser binaries; drives host browser via CDP)
if ! uv tool list 2>/dev/null | grep -q "^playwright"; then
    echo "Installing Playwright..."
    uv tool install playwright
fi
