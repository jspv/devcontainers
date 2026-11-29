#!/usr/bin/env bash
set -e

# Dotfiles
/usr/local/bin/setup-dotfiles.sh

# Shared tool installs (Claude Code, Codex, Playwright)
/usr/local/bin/install-tools.sh

# Tell Claude never to create project folders outside host mounts
/usr/local/bin/add-workspaces-rule.sh
