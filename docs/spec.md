# v2 specification

- Windows 11 x64, WSL 2, PowerShell 7 (5.1 entry point relaunches in 7).
- The OS layer is an image built from `image/Dockerfile` on a digest-pinned
  `debian:13-slim`, exported with BuildKit's tar output. Imported, never run as a
  container in daily use. Third-party apt keys are fingerprint-checked at build.
- apt owns the OS, libraries, daemons and base CLIs; mise owns runtimes and
  versioned CLIs. No apt changes after import except by the user.
- The image is company-neutral. Corporate CAs enter only as a BuildKit secret at
  build time and as `-CaCertificate` / hooks at install time.
- `wsl.conf`: systemd, `appendWindowsPath=false` with explicit Windows program
  links, `generateHosts=false` (distro-owned `/etc/hosts` with a managed base
  block), metadata automount, interop on.
- One normal Linux user (UID 1000, zsh, groups sudo and docker). The password
  stays locked until the owner sets it; sudo always requires it.
- Root provisioning reads `KEY=VALUE` on stdin, accepts no secrets, is idempotent
  and refuses to adopt a second user.
- Per-user setup writes only under `$HOME`, preserves user rc content outside its
  managed block, and keeps choices in `~/.config/dotfiles`.
- Git identities are folder-scoped (`includeIf gitdir`), with
  `user.useConfigOnly=true`.
- Windows state lives in `%LOCALAPPDATA%\wsl.dotfiles`; ownership records must
  match the registered distro location before reruns touch it.
- No global WSL shutdown, no changes to other distros, no sign-in tasks, no
  Windows PATH changes.
- Dry-run exits before any download or write.
- Tests: fixtures without Docker/WSL, image checks in a container, and a
  disposable distro whose registration path is verified before cleanup.
