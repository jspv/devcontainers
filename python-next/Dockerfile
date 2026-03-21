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

# GitHub CLI
RUN dnf install -y gh && dnf clean all

# AWS CLI v2
RUN dnf install -y awscli2 && dnf clean all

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

# Create dotfiles directory (cloned at runtime by setup-dotfiles.sh)
RUN mkdir -p /opt/dotfiles && chown dev:dev /opt/dotfiles

# Install dotfiles setup + entrypoint scripts to a fixed location outside
# the home volume so they're always available regardless of volume state
COPY setup-dotfiles.sh /usr/local/bin/setup-dotfiles.sh
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
COPY postCreate.sh /usr/local/bin/postCreate.sh
COPY install-tools.sh /usr/local/bin/install-tools.sh
COPY update-tools.sh /usr/local/bin/update-tools
RUN chmod +rx /usr/local/bin/setup-dotfiles.sh /usr/local/bin/entrypoint.sh \
    /usr/local/bin/postCreate.sh /usr/local/bin/install-tools.sh /usr/local/bin/update-tools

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

# User-local npm prefix so claude (and any other per-user npm globals) land in
# the persistent dev-homedir volume rather than the read-only image layer.
ENV NPM_CONFIG_PREFIX=/home/dev/.npm-global
ENV PATH="/home/dev/.npm-global/bin:${PATH}"

WORKDIR /workspaces

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["/bin/zsh"]
