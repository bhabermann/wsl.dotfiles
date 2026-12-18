# Windows setup

`install.ps1` is the entry point (PowerShell 5.1 or 7; it relaunches
`Install-Distro.ps1` in PowerShell 7). It imports a prebuilt image, provisions
the user, copies this checkout to `~/.dotfiles`, runs `./setup`, runs optional
root hooks and adds a Windows Terminal profile with JetBrains Mono Nerd Font.

```powershell
.\windows\install.ps1 -DryRun -Distribution dev -Image ..\dist\wsl-dotfiles-<version>-amd64.tar.gz
```

See the [main README](../README.md) for all options. `assets.lock.json` pins
the release image, npiperelay and the font by URL and SHA256; a checksum
mismatch stops before anything is imported.

`install-fonts-user.ps1` and `set-terminal-font.ps1` are standalone font
utilities and are not required by the installer.
