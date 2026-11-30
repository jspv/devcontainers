#!/usr/bin/env bash
set -e

# Link the kept home items (Claude, logins, config, .local files...) from the host state folder
# first, so the dotfiles and tool installs below find them and write to the host.
/usr/local/bin/devcontainer-persist restore

# Dotfiles
/usr/local/bin/setup-dotfiles.sh

# Shared tool installs (Claude Code, Codex, Playwright)
/usr/local/bin/install-tools.sh

# Tell Claude never to create project folders outside host mounts
/usr/local/bin/add-workspaces-rule.sh

# Again after the installs: the saved copies win over files an installer rewrote (those go to
# .replaced/ with a message), and new matches (e.g. a new ~/.zshrc.local) are picked up.
/usr/local/bin/devcontainer-persist restore
