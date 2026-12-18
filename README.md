# wsl.dotfiles v2

A light, rebuildable Debian 13 WSL 2 development environment for Windows 11 x64.

The whole OS layer is a **prebuilt image**: `image/Dockerfile` installs the apt
set (system, shell, base CLIs, build toolchain, Docker Engine, gh, mise) on
`debian:13-slim`, and `image/build.sh` exports it as a rootfs tarball for
`wsl --import`. Windows setup imports it, provisions one user, and runs a small
per-user layer. Nothing is installed with apt after import, so a distro can be
thrown away and recreated in minutes.

| Layer | Where | Owns |
| --- | --- | --- |
| OS | `image/` (Dockerfile, `packages.txt`, `rootfs/`) | packages, Docker Engine, `wsl.conf`, helper scripts |
| Root provisioning | `/usr/local/lib/dotfiles/provision` (in the image) | user, hostname, `/etc/hosts`, Windows program links, extra CAs |
| User | `./setup` | shell rc blocks, Git identities, Starship, mise runtimes |
| Machine/company | your own `-HookDirectory` | anything specific to your employer or machine |

## Install

Build the image (inside any Linux with Docker, e.g. an existing WSL distro):

```bash
mise run image:build                 # or: bash image/build.sh
bash image/build.sh --ca-file corp-root-ca.crt   # behind a TLS-inspecting proxy
```

Then from PowerShell (5.1 relaunches itself in PowerShell 7):

```powershell
.\windows\install.ps1 -Distribution dev -LinuxUser me `
  -Image .\dist\wsl-dotfiles-<version>-amd64.tar.gz `
  -Identity 'work|~/src/work/|Me|me@work.example|me-work|ssh-ed25519 AAAA...', `
            'personal|~/src/personal/|Me|me@example.com|me' `
  -Runtimes node,python
```

| Option | Meaning |
| --- | --- |
| `-Image` | Local tarball; checked against `-ImageSha256` or the adjacent `.sha256`. Without it, the release pinned in `windows/assets.lock.json` is downloaded. |
| `-Identity` | `label\|dir[,dir]\|name\|email[\|github-user[\|ssh-signing-key]]`, repeatable. |
| `-GitName`, `-GitEmail` | Optional default identity outside identity folders. |
| `-Runtimes` | mise runtimes: `node dotnet python java go uv`. |
| `-CaCertificate` | Extra PEM CA certificates trusted inside the distro (TLS inspection). |
| `-HookDirectory` | `*.sh` files run as root in name order after user setup, with `DOTFILES_USER` and `DOTFILES_DISTRO` set. |
| `-DeferPassword` | Leave the Linux password unset and print the command to set it. |
| `-KeepDefaults` | Do not make this the default distro / Terminal profile. |
| `-SkipTerminal`, `-NonInteractive`, `-DryRun` | As named. |

Reruns against an existing managed distro reapply provisioning, user setup and
hooks. The installer refuses to adopt distros it did not create.

## Windows integration

`wsl.conf` sets `appendWindowsPath=false`: Linux command lookups never scan
Windows directories, and Linux tools never resolve to Windows binaries by
accident. Selected Windows programs are linked into `/usr/local/bin` instead,
from `/etc/dotfiles/winbin.list` (plus `/etc/dotfiles/winbin.d/*.list`):
`code`, `explorer.exe`, `clip.exe`, `cmd.exe`, `pwsh.exe`, `wsl.exe`, `op`
(1Password CLI), `op-ssh-sign-wsl.exe` and `npiperelay.exe`. Run
`dotfiles-winbin --list` to see what resolved, and `sudo dotfiles-winbin` after
installing a Windows app. `wslview` opens URLs and files in Windows.

**SSH agent.** Interactive shells bridge the Windows OpenSSH agent pipe (the
1Password SSH agent, or Windows OpenSSH) to `$XDG_RUNTIME_DIR/ssh-agent.sock` with
socat and a checksum-pinned `npiperelay.exe`. Set `DOTFILES_SSH_AGENT_BRIDGE=0`
in `~/.config/dotfiles/local.env` to disable it.

**Git.** Each `-Identity` becomes an `includeIf "gitdir:<dir>**"` file with name,
email, optional SSH signing (1Password's `op-ssh-sign-wsl.exe` when linked) and
`credential.username`. The `git-credential-gh-user` helper then returns the token
gh holds for that account, active or not (gh's own helper only knows the active
account, which stays the fallback). `user.useConfigOnly=true` refuses commits
that would otherwise use a guessed identity. Log in each account once with
`gh auth login`; `gh auth switch` picks the account for plain `gh` commands.

**1Password SSH keys.** The 1Password agent serves keys from private vaults by
default. A signing or auth key kept in a shared vault must be listed in
`%LOCALAPPDATA%\1Password\config\ssh\agent.toml` (`[[ssh-keys]]` with `item`,
`vault`, `account`).

**Docker.** Docker Engine, Compose and Buildx run in the distro under systemd.
Use them from WSL shells, VS Code Remote-WSL or Windows tools that open a WSL
terminal. There is no Windows-side Docker CLI bridge in v2.

## Inside the distro

```bash
~/.dotfiles/setup install --with node        # add a runtime
~/.dotfiles/setup install --identity '...'   # replace the identity set
~/.dotfiles/setup verify
```

Runtimes and versioned CLIs come from mise (`mise use -g ...`); add projects'
own versions with `mise.toml`. Keep secrets out of files: use 1Password
(`op read`, `op run`). `~/.config/dotfiles/local.env` holds machine-local
non-secret overrides.

## Tests

```bash
mise run test:linux     # setup + helper fixtures (no Docker/WSL)
mise run test:image     # newest dist/ tarball in a throwaway container
```

```powershell
pwsh tests\wsl.ps1 -Image dist\wsl-dotfiles-<version>-amd64.tar.gz [-CaCertificate ca.crt]
```

`tests/wsl.ps1` installs a uniquely named disposable distro with the real
installer, checks systemd, Docker, interop, identities and startup time, and
unregisters it. CI (`.github/workflows/image.yml`) runs the fixture and image
tests on every push and publishes the tarball on `v*` tags; pin it in
`windows/assets.lock.json` with its SHA256.
