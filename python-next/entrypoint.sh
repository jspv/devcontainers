#!/usr/bin/env bash
#
# entrypoint.sh
# On first run, sets up dotfiles and installs tools (for podman run;
# VS Code Dev Containers uses postCreate.sh instead).
# Then execs the requested command (default: zsh).
# devcontainer-persist does nothing unless the state folder is mounted.

if [ ! -d "${DOTFILES_ROOT:-/opt/dotfiles}/.git" ] || [ ! -L "$HOME/.zshrc" ]; then
    /usr/local/bin/devcontainer-persist restore
    /usr/local/bin/setup-dotfiles.sh
    /usr/local/bin/install-tools.sh
    # saved copies win over files the installs rewrote (as in postCreate.sh)
    /usr/local/bin/devcontainer-persist restore
else
    /usr/local/bin/devcontainer-persist adopt
fi

exec "$@"
