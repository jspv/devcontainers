FROM registry.fedoraproject.org/fedora:latest

# Enable manpages (Fedora base image strips docs by default)
RUN sed -i '/^tsflags=nodocs/d' /etc/dnf/dnf.conf

# Node.js LTS via NodeSource
RUN dnf install -y \
    nodejs \
    npm \
    && dnf clean all

# Core dev tools
RUN dnf install -y \
    glibc-langpack-en \
    git \
    git-lfs \
    zsh \
    curl \
    wget \
    vim \
    neovim \
    tmux \
    gcc \
    gcc-c++ \
    make \
    cmake \
    openssl-devel \
    libffi-devel \
    zlib-devel \
    bzip2-devel \
    readline-devel \
    sqlite-devel \
    xz-devel \
    openssh-clients \
    jq \
    ripgrep \
    fd-find \
    fzf \
    htop \
    procps-ng \
    sudo \
    unzip \
    zip \
    tar \
    gzip \
    xz \
    patch \
    diffutils \
    less \
    file \
    tree \
    which \
    hostname \
    iputils \
    iproute \
    bind-utils \
    net-tools \
    lsof \
    strace \
    man-db \
    man-pages \
    bash-completion \
    cowsay \
    perl-Time-HiRes \
    && dnf clean all

# Shared libraries Chromium needs to launch (Playwright-downloaded browsers).
# Playwright's --with-deps only supports apt, so install the Fedora equivalents
# here. The browser itself is downloaded per project (its version is tied to
# the project's @playwright/test version): npx playwright install chromium
RUN dnf install -y \
    alsa-lib \
    atk \
    at-spi2-atk \
    at-spi2-core \
    dbus-libs \
    mesa-libgbm \
    nspr \
    nss \
    libXcomposite \
    libXdamage \
    libXext \
    libXfixes \
    libXrandr \
    cairo \
    cups-libs \
    pango \
    libxkbcommon \
    && dnf clean all

# GitHub CLI
RUN dnf install -y gh && dnf clean all

# AWS CLI v2
RUN dnf install -y awscli2 && dnf clean all

# Podman CLI inside the devcontainer. Installing it does not by itself make
# nested containers work: with the default `--userns=keep-id` launch they fail
# (no /dev/fuse or /dev/net/tun, and `crun: mount proc: Permission denied`).
# Adding subuid/subgid ranges makes it worse under keep-id (newuidmap is not
# permitted), so none are configured. Use it as a client for a remote Podman
# (podman --remote / CONTAINER_HOST), or relax the container's launch options.
RUN dnf install -y podman && dnf clean all

# uv (fast Python package manager)
COPY --from=ghcr.io/astral-sh/uv:latest /uv /uvx /usr/local/bin/

# Install Python 3.12, 3.13, and 3.14 via uv into a shared directory
ENV UV_PYTHON_INSTALL_DIR=/opt/uv/python
RUN uv python install 3.12 3.13 3.14

# Global Node tooling for Next.js dev
RUN npm install -g \
    yarn \
    pnpm \
    typescript \
    eslint \
    prettier \
    create-next-app \
    diff-so-fancy \
    aws-cdk


# OAuth2 forwarder — proxies browser-based OAuth flows from inside the container
# to the host browser. Set BROWSER=o2f-browser and run o2f-server on the host.
RUN npm install -g oauth2-forwarder

# Set up a non-root dev user
RUN useradd -m -s /bin/zsh -u 501 dev \
    && echo 'dev ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/dev \
    && chmod 0440 /etc/sudoers.d/dev

# ~/.ssh exists, dev-owned and private, so devcontainer-persist can link known_hosts into it
# (a new home volume copies it up from the image).
RUN mkdir -p /home/dev/.ssh \
    && chmod 700 /home/dev/.ssh \
    && chown dev:dev /home/dev/.ssh

# Create dotfiles directory (cloned at runtime by setup-dotfiles.sh)
RUN mkdir -p /opt/dotfiles && chown dev:dev /opt/dotfiles

# Rust toolchain + cargo binaries live outside /home/dev (the home volume would
# hide anything baked there). Owned by dev so `rustup update` / `cargo install`
# work at runtime.
RUN mkdir -p /opt/cargo /opt/rustup && chown dev:dev /opt/cargo /opt/rustup

# Install dotfiles setup + entrypoint scripts to a fixed location outside
# the home volume so they're always available regardless of volume state
COPY setup-dotfiles.sh /usr/local/bin/setup-dotfiles.sh
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY postCreate.sh /usr/local/bin/postCreate.sh
COPY install-tools.sh /usr/local/bin/install-tools.sh
COPY update-tools.sh /usr/local/bin/update-tools
COPY workspaces-guard.sh /usr/local/bin/workspaces-guard
COPY add-workspaces-rule.sh /usr/local/bin/add-workspaces-rule.sh
COPY devcontainer-persist.sh /usr/local/bin/devcontainer-persist
COPY devcontainer-persist.conf /etc/devcontainer-persist.conf
RUN chmod +rx /usr/local/bin/setup-dotfiles.sh /usr/local/bin/entrypoint.sh \
    /usr/local/bin/postCreate.sh /usr/local/bin/install-tools.sh /usr/local/bin/update-tools \
    /usr/local/bin/workspaces-guard /usr/local/bin/add-workspaces-rule.sh \
    /usr/local/bin/devcontainer-persist \
    && chmod 644 /etc/devcontainer-persist.conf

# Interactive shells only (agents' non-interactive commands never see either):
# - warn about anything under /workspaces that is not a host mount (lost on a rebuild);
# - re-link kept items a tool replaced, and pick up new ones (devcontainer-persist).
RUN printf '\n# Warn about project data outside host mounts\n[[ -o interactive ]] && /usr/local/bin/workspaces-guard\n' >> /etc/zshrc \
    && printf '\n# Keep the listed home items on the host\n[[ -o interactive ]] && DEVCONTAINER_PERSIST_NOWAIT=1 /usr/local/bin/devcontainer-persist adopt\n' >> /etc/zshrc

# Pre-install gitstatusd so it's baked into the image and doesn't conflict
# when multiple containers share the same home volume
RUN ARCH=$(uname -m) && \
    curl -fsSL "https://github.com/romkatv/gitstatus/releases/download/v1.5.4/gitstatusd-linux-${ARCH}.tar.gz" \
    | tar xz -C /usr/local/bin/ && \
    mv /usr/local/bin/gitstatusd-linux-${ARCH} /usr/local/bin/gitstatusd
ENV GITSTATUS_DAEMON=/usr/local/bin/gitstatusd

ENV LANG=en_US.UTF-8
ENV SHELL=/bin/zsh
ENV BROWSER=o2f-browser

USER dev

# User-local npm prefix so per-user npm globals (codex, etc.) land in
# the persistent dev-homedir volume rather than the read-only image layer.
ENV NPM_CONFIG_PREFIX=/home/dev/.npm-global
ENV PATH="/home/dev/.npm-global/bin:${PATH}"

# Rust (rustup, minimal profile) + cargo-installed tools, baked into the image.
# --no-modify-path: don't touch shell profiles (they're symlinks into the
# dotfiles repo); PATH is set here instead so non-interactive shells see it.
# clauth and rtk are intentionally unpinned: a fresh build gets the latest of
# each (clauth from crates.io, rtk from the repo's default branch). rtk must be
# installed from git (the crates.io "rtk" is an unrelated crate), and the
# trailing `rtk` selects the binary since the repo has more than one.
# This layer is cached, so use `podman build --no-cache` (or `update-tools`
# inside a running container) to pick up newer releases.
ENV RUSTUP_HOME=/opt/rustup
ENV CARGO_HOME=/opt/cargo
ENV PATH="/opt/cargo/bin:${PATH}"
RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
        | sh -s -- -y --profile minimal --no-modify-path \
    && cargo install clauth --locked \
    && cargo install --git https://github.com/rtk-ai/rtk --locked rtk \
    && rm -rf /opt/cargo/registry /opt/cargo/git

WORKDIR /workspaces

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["/bin/zsh"]
