#!/usr/bin/env bash
# Checks a built rootfs tarball in a throwaway container (no WSL needed):
# packages, image files, and that provision is idempotent.
# Usage: bash tests/image.sh [dist/wsl-dotfiles-*.tar.gz]
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
tarball="${1:-$(ls -t "$root"/dist/wsl-dotfiles-*.tar.gz 2>/dev/null | head -1)}"
[[ -f "$tarball" ]] || { echo "No image tarball; run image/build.sh first" >&2; exit 1; }
tag="wsl-dotfiles-test:$$"
if tar -tzf "$tarball" | grep -qxE "(\./)?\.dockerenv"; then echo "FAIL: /.dockerenv in rootfs" >&2; exit 1; fi
docker import "$tarball" "$tag" >/dev/null
trap 'docker image rm -f "$tag" >/dev/null 2>&1 || true' EXIT
docker run --rm -i --entrypoint /bin/bash "$tag" -s <<'EOF'
set -euo pipefail
fail() { echo "FAIL: $*" >&2; exit 1; }
. /etc/os-release; [[ "$ID" == debian && "$VERSION_ID" == 13 ]] || fail "not Debian 13"
for c in systemctl sudo zsh git gh mise docker dockerd containerd starship zoxide fzf rg fdfind batcat eza jq socat curl make gcc python3; do
  command -v "$c" >/dev/null || fail "missing $c"
done
docker compose version >/dev/null && docker buildx version >/dev/null || fail "compose/buildx"
[[ -u /usr/bin/sudo ]] || fail "sudo lost setuid"
[[ ! -s /etc/machine-id ]] || fail "image must ship an empty machine-id"
[[ ! -e /usr/sbin/policy-rc.d ]] || fail "policy-rc.d present"

grep -q '^appendWindowsPath = false' /etc/wsl.conf || fail "wsl.conf appendWindowsPath"
grep -q '^generateHosts = false' /etc/wsl.conf || fail "wsl.conf generateHosts"
grep -q '^systemd = true' /etc/wsl.conf || fail "wsl.conf systemd"
[[ -L /etc/systemd/system/multi-user.target.wants/docker.service ]] || fail "docker not enabled"
locale -a | grep -qi 'en_US.utf8' || fail "locale"
file /usr/bin/mise | grep -q "not stripped" && fail "mise not stripped" || true
[[ -z "$(ls /etc/apt/sources.list.d/ | grep -v -e docker -e github-cli -e mise -e debian.sources)" ]] || fail "unexpected apt sources"
[[ -z "$(ls /usr/local/share/ca-certificates/)" ]] || fail "build CA leaked into image"
# Overlay files must not inherit host modes (a Windows checkout reports 0777).
ww="$(find / -xdev \( -type d -perm -0002 ! -perm -1000 \) -o \( -type f -perm -0002 \) 2>/dev/null | head -5)"
[[ -z "$ww" ]] || fail "world-writable paths: $ww"
for d in /etc /usr /usr/local /usr/local/bin /etc/dotfiles; do [[ "$(stat -c %a "$d")" == 755 ]] || fail "mode of $d"; done
[[ "$(stat -c %a /etc/wsl.conf)" == 644 ]] || fail "mode of /etc/wsl.conf"

printf 'user=fixture\nhostname=fixture-host\nwin.SystemRoot=C:\\Windows\n' | /usr/local/lib/dotfiles/provision 2>&1 | tail -1
printf 'user=fixture\nhostname=fixture-host\n' | /usr/local/lib/dotfiles/provision >/dev/null 2>&1
id -nG fixture | grep -qw sudo && id -nG fixture | grep -qw docker || fail "groups"
[[ "$(getent passwd fixture | cut -d: -f7)" == /usr/bin/zsh ]] || fail "shell"
[[ "$(id -u fixture)" == 1000 ]] || fail "uid"
[[ "$(grep -c '^\[user\]' /etc/wsl.conf)" == 1 ]] || fail "wsl.conf [user] duplicated on rerun"
grep -q '^default = fixture' /etc/wsl.conf || fail "default user"
[[ "$(grep -c '^hostname = fixture-host' /etc/wsl.conf)" == 1 ]] || fail "hostname"
[[ "$(grep -c '# >>> dotfiles base >>>' /etc/hosts)" == 1 ]] || fail "hosts block duplicated"
grep -qP '^127\.0\.1\.1\tfixture-host$' /etc/hosts || fail "hosts hostname"
[[ -s /etc/machine-id ]] || fail "machine-id not generated"
passwd --status fixture | grep -q ' L ' || fail "password should stay locked"
if printf 'user=other\n' | /usr/local/lib/dotfiles/provision >/dev/null 2>&1; then fail "adopted a second user"; fi
if printf 'user=root\n' | /usr/local/lib/dotfiles/provision >/dev/null 2>&1; then fail "accepted root"; fi
if printf 'bogus=1\nuser=fixture\n' | /usr/local/lib/dotfiles/provision >/dev/null 2>&1; then fail "accepted unknown key"; fi
echo "PASS: image contents and provision ($(du -sh --exclude=/proc --exclude=/sys / 2>/dev/null | cut -f1) unpacked)"
EOF
