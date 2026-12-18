#!/usr/bin/env bash
# Builds the WSL rootfs tarball from image/Dockerfile with BuildKit.
# Usage: image/build.sh [--out DIR] [--version V] [--ca-file FILE.crt]
# Output: DIR/wsl-dotfiles-<version>-amd64.tar.gz plus a .sha256 file.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo="$(dirname "$here")"
out="$repo/dist" version="" ca=""
while (( $# )); do
  case "$1" in
    --out) out="$2"; shift 2 ;;
    --version) version="$2"; shift 2 ;;
    --ca-file) ca="$2"; shift 2 ;;
    -h|--help) sed -n '2,4p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
done
revision="$(git -C "$repo" rev-parse --short=12 HEAD 2>/dev/null || echo unknown)"
if [[ -z "$version" ]]; then
  version="$(date -u +%Y.%m.%d)-$revision"
  git -C "$repo" diff --quiet HEAD 2>/dev/null || version+="-dirty"
fi
[[ "$version" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "Invalid version: $version" >&2; exit 2; }
command -v docker >/dev/null || { echo "docker is required" >&2; exit 1; }
docker buildx version >/dev/null 2>&1 || { echo "docker buildx is required" >&2; exit 1; }

mkdir -p "$out"
name="wsl-dotfiles-$version-amd64"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
secret=()
if [[ -n "$ca" ]]; then
  [[ -r "$ca" ]] || { echo "CA file not readable: $ca" >&2; exit 2; }
  secret=(--secret "id=extra-ca,src=$ca")
fi

echo "Building $name"
docker buildx build \
  --platform linux/amd64 \
  --build-arg "IMAGE_VERSION=$version" \
  --build-arg "IMAGE_REVISION=$revision" \
  "${secret[@]}" \
  --output "type=tar,dest=$work/rootfs.tar" \
  "$here"

# BuildKit tar output keeps ownership, modes and setuid bits; it has no
# container placeholders (/.dockerenv, /etc/hosts bind mounts).
if command -v pigz >/dev/null; then pigz -9 < "$work/rootfs.tar" > "$work/$name.tar.gz"
else gzip -9 < "$work/rootfs.tar" > "$work/$name.tar.gz"; fi
mv "$work/$name.tar.gz" "$out/$name.tar.gz"
( cd "$out" && sha256sum "$name.tar.gz" > "$name.tar.gz.sha256" )
size="$(du -h "$out/$name.tar.gz" | cut -f1)"
echo "Wrote $out/$name.tar.gz ($size)"
cat "$out/$name.tar.gz.sha256"
