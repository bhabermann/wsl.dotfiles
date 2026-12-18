#!/usr/bin/env bash
# Base CLIs ship in the image (image/packages.txt). Users only choose mise runtimes.
OPTIONAL_TOOLS=(node dotnet python java go uv)
RECOMMENDED_TOOLS=()
valid_tool() {
  local tool
  for tool in "${OPTIONAL_TOOLS[@]}"; do [[ "$tool" != "$1" ]] || return 0; done
  return 1
}
tool_description() { printf 'mise-managed %s runtime\n' "$1"; }
resolve_tool_selection() {
  local tool selected=""
  if [[ -f "$DOTFILES_CONFIG_DIR/selected-tools" ]]; then
    selected="$(cat "$DOTFILES_CONFIG_DIR/selected-tools")"
  fi
  for tool in $selected; do valid_tool "$tool" || selected="$(grep -vxF "$tool" <<< "$selected" || true)"; done
  if [[ "${NON_INTERACTIVE:-0}" == 0 && ( "${RECONFIGURE:-0}" == 1 || ! -f "$DOTFILES_CONFIG_DIR/selected-tools" ) ]]; then
    local choices="" default
    for tool in "${OPTIONAL_TOOLS[@]}"; do
      default=N
      if grep -qxF "$tool" <<< "$selected"; then default=Y; fi
      if confirm_aligned "$tool" "$(tool_description "$tool")" "$default"; then choices+="$tool"$'\n'; fi
    done
    selected="$choices"
  fi
  for tool in "${WITH_ITEMS[@]}"; do
    valid_tool "$tool" || die "Unknown runtime: $tool (choose from ${OPTIONAL_TOOLS[*]})"
    selected+=$'\n'"$tool"
  done
  for tool in "${WITHOUT_ITEMS[@]}"; do
    valid_tool "$tool" || die "Unknown runtime: $tool"
    selected="$(grep -vxF "$tool" <<< "$selected" || true)"
  done
  for tool in "${OPTIONAL_TOOLS[@]}"; do
    if grep -qxF "$tool" <<< "$selected"; then printf '%s\n' "$tool"; fi
  done
  return 0
}
