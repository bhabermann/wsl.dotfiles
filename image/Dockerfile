# syntax=docker/dockerfile:1.7
# Builds the complete OS layer of the WSL distro. The final stage is exported as a
# rootfs tarball (see build.sh) and imported with `wsl --import`; it is never run
# as a container in daily use.
ARG DEBIAN_IMAGE=debian:13-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0

FROM ${DEBIAN_IMAGE} AS rootfs
ARG IMAGE_VERSION=dev
ARG IMAGE_REVISION=unknown
ARG DOCKER_KEY_FPR=9DC858229FC7DD38854AE2D88D81803C0EBFCD88
ARG GH_KEY_FPR=2C6106201985B60E6C7AC87323F3D4EA75716059
ARG MISE_KEY_FPR=24853EC9F655CE80B48E6C3A8B81C9D17413A06D
ENV DEBIAN_FRONTEND=noninteractive
SHELL ["/bin/bash", "-euo", "pipefail", "-c"]

COPY packages.txt /tmp/packages.txt

# `extra-ca` is an optional BuildKit secret for networks that inspect TLS. It is
# trusted only while this layer builds and is not part of the exported image.
# Debian mirrors use plain HTTP with signed indexes, so this first install works
# before the extra CA is trusted.
RUN --mount=type=secret,id=extra-ca,required=false \
    apt-get update; \
    apt-get install -y --no-install-recommends ca-certificates curl gnupg; \
    if [[ -s /run/secrets/extra-ca ]]; then \
      install -m 0644 /run/secrets/extra-ca /usr/local/share/ca-certificates/build-extra-ca.crt; \
    fi; \
    update-ca-certificates; \
    install -m 0755 -d /etc/apt/keyrings; \
    add_key() { \
      local name="$1" url="$2" fpr="$3" tmp; tmp="$(mktemp)"; \
      curl -fsSL "$url" -o "$tmp"; \
      [[ "$(gpg --show-keys --with-colons "$tmp" | awk -F: '/^fpr/{print $10; exit}')" == "$fpr" ]] \
        || { echo "Unexpected signing key for $name" >&2; exit 1; }; \
      gpg --dearmor < "$tmp" > "/etc/apt/keyrings/$name.gpg" 2>/dev/null || cp "$tmp" "/etc/apt/keyrings/$name.gpg"; \
      chmod 0644 "/etc/apt/keyrings/$name.gpg"; rm -f "$tmp"; \
    }; \
    add_key docker https://download.docker.com/linux/debian/gpg "$DOCKER_KEY_FPR"; \
    add_key github-cli https://cli.github.com/packages/githubcli-archive-keyring.gpg "$GH_KEY_FPR"; \
    add_key mise https://mise.jdx.dev/gpg-key.pub "$MISE_KEY_FPR"; \
    arch="$(dpkg --print-architecture)"; \
    echo "deb [arch=$arch signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian trixie stable" > /etc/apt/sources.list.d/docker.list; \
    echo "deb [arch=$arch signed-by=/etc/apt/keyrings/github-cli.gpg] https://cli.github.com/packages stable main" > /etc/apt/sources.list.d/github-cli.list; \
    echo "deb [arch=$arch signed-by=/etc/apt/keyrings/mise.gpg] https://mise.jdx.dev/deb stable main" > /etc/apt/sources.list.d/mise.list; \
    apt-get update; \
    grep -Ev '^[[:space:]]*(#|$)' /tmp/packages.txt | xargs apt-get install -y --no-install-recommends; \
    # The mise package ships an unstripped binary (~200 MB).
    strip --strip-unneeded /usr/bin/mise; \
    rm -f /usr/local/share/ca-certificates/build-extra-ca.crt; \
    update-ca-certificates --fresh >/dev/null; \
    apt-get clean; \
    rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/* /var/log/*.log /var/cache/debconf/*-old

# Stage the overlay and install it with explicit modes: a checkout on a Windows
# drive reports every file and directory as 0777, and COPY would carry that onto
# /etc and /usr.
COPY rootfs/ /tmp/rootfs/
RUN cd /tmp/rootfs; \
    find . -mindepth 1 -type d -printf '%P\0' | xargs -0 -I{} install -d -m 0755 -o root -g root "/{}"; \
    find . -type f -printf '%P\0' | while IFS= read -r -d '' f; do \
      case "$f" in usr/local/bin/*|usr/local/lib/dotfiles/*) mode=0755 ;; *) mode=0644 ;; esac; \
      install -m "$mode" -o root -g root "$f" "/$f"; \
    done; \
    rm -rf /tmp/rootfs

# The slim base blocks service start-up in containers; a WSL distro needs it.
RUN rm -f /usr/sbin/policy-rc.d; \
    sed -i 's/^# *en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen; \
    locale-gen >/dev/null; \
    update-locale LANG=en_US.UTF-8; \
    systemctl enable docker.service containerd.service >/dev/null; \
    : > /etc/machine-id; rm -f /var/lib/dbus/machine-id; \
    printf 'IMAGE_VERSION=%s\nIMAGE_REVISION=%s\nBASE=%s\n' "$IMAGE_VERSION" "$IMAGE_REVISION" "debian-13-slim" > /etc/dotfiles/image-release
