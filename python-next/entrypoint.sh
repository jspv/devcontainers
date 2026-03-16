#!/usr/bin/env bash
#
# entrypoint.sh
# On first run, sets up dotfiles and installs tools (for podman run;
# VS Code Dev Containers uses postCreate.sh instead).
# Then execs the requested command (default: zsh).

if [ ! -d "${DOTFILES_ROOT:-/opt/dotfiles}/.git" ] || [ ! -L "$HOME/.zshrc" ]; then
    /usr/local/bin/setup-dotfiles.sh
    /usr/local/bin/install-tools.sh
fi

exec "$@"
