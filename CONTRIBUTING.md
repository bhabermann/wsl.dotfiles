# Contributing

Keep identities, secrets, company specifics, machine paths and generated state
out of Git. Company or machine setup belongs in an install-time hook directory.

- OS packages: `image/packages.txt` (Debian first; upstream apt repos only with a
  fingerprint-checked key in `image/Dockerfile`).
- Runtimes and versioned CLIs: mise, not apt.
- Windows downloads: pinned in `windows/assets.lock.json` with SHA256.

Run the checks for your change:

```bash
mise run test:linux
mise run image:build && mise run test:image
```

```powershell
pwsh tests\wsl.ps1 -Image dist\wsl-dotfiles-<version>-amd64.tar.gz
```

Never test against a daily-use distro. Keep LF in Linux files and executable Git
modes on Linux entrypoints (`git update-index --chmod=+x`).
