#!/usr/bin/env bash
action_uninstall() {
  cat <<'TEXT'
Conservative cleanup guidance (no files are deleted):
- Remove the dotfiles managed blocks from ~/.bashrc and ~/.zshrc.
- Remove the managed links under ~/.config/dotfiles/shell.
- Restore ~/.gitconfig and ~/.config/starship.toml from ~/.dotfiles-backup if needed.
- Windows: remove the Terminal fragment under
  %LOCALAPPDATA%\Microsoft\Windows Terminal\Fragments\wsl.dotfiles and the state
  under %LOCALAPPDATA%\wsl.dotfiles.
The whole OS layer lives in the distro: `wsl --export` it first, then
`wsl --unregister NAME` deletes its entire disk.
TEXT
}
