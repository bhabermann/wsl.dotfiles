# Environment for every shell, including non-interactive and login shells
# (wsl.exe -- cmd, IDE tasks, scripts): mise shims and ~/.local/bin. Keep it tiny.
case ":$PATH:" in *":$HOME/.local/share/mise/shims:"*) ;; *) PATH="$HOME/.local/share/mise/shims:$PATH" ;; esac
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) PATH="$HOME/.local/bin:$PATH" ;; esac
export PATH
