#!/usr/bin/env bash
# Copies a Windows checkout into ~/.dotfiles on the Linux filesystem.
set -euo pipefail
source_directory="$1"
destination="$HOME/.dotfiles"
mkdir -p "$destination"
tar -C "$source_directory" --exclude=.git --exclude=dist --exclude='*.bak.*' -cf - . |
  tar -C "$destination" -xf -
find "$destination" -type f \( -name '*.sh' -o -name setup -o -path '*/bin/*' \) -exec chmod +x {} +
