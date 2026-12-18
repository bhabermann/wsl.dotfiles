#!/usr/bin/env bash
action_verify() {
  local failed=0 command
  check() { if eval "$2" >/dev/null 2>&1; then ok "$1"; else warn "$1: $3"; failed=1; fi; }
  note() { if eval "$2" >/dev/null 2>&1; then ok "$1"; else warn "$1: $3"; fi; }

  section "System"
  check "Debian 13" is_debian_13 "expected Debian 13"
  check "systemd is PID 1" '[[ "$(cat /proc/1/comm)" == systemd ]]' "set [boot] systemd=true in /etc/wsl.conf"
  [[ -r /etc/dotfiles/image-release ]] && ok "Image $(. /etc/dotfiles/image-release; echo "$IMAGE_VERSION")"
  check "Windows PATH not appended" '[[ ":$PATH:" != *":/mnt/"[a-z]"/"* ]]' "appendWindowsPath should be false"
  check "Windows interop" '/usr/local/bin/cmd.exe /d /c exit 0' "run: sudo dotfiles-winbin"

  section "Tools"
  for command in zsh starship zoxide fzf git gh mise jq rg docker; do
    check "$command" "command -v $command" "missing"
  done
  check "Zsh configuration" 'managed_source_block_valid "$HOME/.zshrc" zshrc' "rerun ./setup install"
  check "Docker Engine" 'docker info' "open a new WSL session (docker group) or check: systemctl status docker"
  check "Docker Compose" 'docker compose version' "missing compose plugin"

  section "Windows integration"
  for command in code explorer.exe clip.exe; do
    note "$command" "[[ -e /usr/local/bin/$command ]]" "not linked (not installed on Windows?)"
  done
  note "1Password CLI (op)" '[[ -e /usr/local/bin/op ]]' "not linked"
  note "SSH agent bridge" 'SSH_AUTH_SOCK="$(dotfiles-ssh-agent-bridge)" ssh-add -l; (( $? != 2 ))' "agent unreachable; enable the SSH agent in 1Password (or Windows OpenSSH)"

  section "Git"
  local identities="$HOME/.config/dotfiles/identities" line
  if [[ -s "$identities" ]]; then
    while IFS='|' read -r label dirs _ email ghuser key; do
      ok "identity $label: $dirs -> $email${ghuser:+ (gh: $ghuser)}${key:+ signed}"
    done < "$identities"
  fi
  note "default identity" 'git config --global --includes user.email' "none (commits outside identity folders are refused)"
  return "$failed"
}
