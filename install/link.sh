#!/usr/bin/env bash
set -euo pipefail
DOTFILES_ROOT="${DOTFILES_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
source "$DOTFILES_ROOT/lib/common.sh"
mkdir -p "$DOTFILES_CONFIG_DIR/shell" "$HOME/.config/git" "$HOME/.config/mise" "$HOME/.local/bin"
printf '%s\n' "$DOTFILES_ROOT" > "$DOTFILES_CONFIG_DIR/root"
for file in env.sh shared.sh bashrc zshrc; do
  link_file "$DOTFILES_ROOT/shell/$file" "$DOTFILES_CONFIG_DIR/shell/$file"
done
ensure_managed_source_block "$HOME/.bashrc" bashrc
ensure_managed_source_block "$HOME/.zshrc" zshrc "$DOTFILES_ROOT/zsh/zshrc"
# PATH for non-interactive and login shells (zsh always reads .zshenv).
ensure_managed_source_block "$HOME/.zshenv" env.sh
ensure_managed_source_block "$HOME/.profile" env.sh
link_file "$DOTFILES_ROOT/git/gitconfig" "$HOME/.gitconfig"
link_file "$DOTFILES_ROOT/starship/starship.toml" "$HOME/.config/starship.toml"
link_file "$DOTFILES_ROOT/bin/git-credential-gh-user" "$HOME/.local/bin/git-credential-gh-user"
# v1 linked wslview here; the image now provides /usr/local/bin/wslview.
if [[ -L "$HOME/.local/bin/wslview" ]]; then rm -f "$HOME/.local/bin/wslview"; fi
copy_template_if_missing "$DOTFILES_ROOT/templates/mise/config.toml" "$HOME/.config/mise/config.toml"
mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"
copy_template_if_missing "$DOTFILES_ROOT/templates/ssh/config.template" "$HOME/.ssh/config"
chmod 600 "$HOME/.ssh/config"
copy_template_if_missing "$DOTFILES_ROOT/templates/dotfiles/local.env.template" "$DOTFILES_CONFIG_DIR/local.env"
