# Validation — v2, 2026-12-18

Windows 11 x64 (build 26300), WSL 3.0.5, PowerShell 7.7, Docker Engine 29.10 for
the build. Network with TLS inspection; the corporate root CA was supplied with
`--ca-file` (build) and `-CaCertificate` (install).

| Check | Result |
| --- | --- |
| `tests/linux.sh` — identities, `includeIf` routing incl. linked worktrees, `useConfigOnly` refusal, reruns, validation, base64 args, winbin list/link/stale-link, login-shell PATH | Pass |
| `tests/image.sh` — packages, `wsl.conf`, setuid sudo, empty machine-id, no build CA, no world-writable paths, provision idempotency and refusals | Pass |
| `tests/wsl.ps1` — real installer into a disposable distro, 16 checks (systemd without failed units, mise shims in non-interactive shells, hostname/hosts, no Windows PATH, interop, Docker run, mise over HTTPS, identity routing, locked password, startup) | Pass |
| Rerun of the installer against an existing distro (saved identities, runtimes, CA reused) | Pass |

Measurements (disposable distro, this machine):

| Metric | Idle machine | With a second Docker distro running |
| --- | --- | --- |
| Compressed image | 419 MB (1.3 GB unpacked) | |
| Import + provision + user setup, no runtimes | 27.5 s | 76.6 s |
| zsh interactive start, warm, mean of 5 | 78 ms | 145 ms |
| Cold distro start to Docker ready | 2.8 s | 13.3 s |

All WSL 2 distros share one network namespace, so two Docker Engines contend
for `docker0` and the iptables `DOCKER` chains. Run Docker in one distro at a
time.

Largest image contributors: Docker Engine, containerd, Buildx and Compose
(~335 MB), the C/C++ toolchain (~200 MB), mise (163 MB after strip), git, gh
and libicu.

Not covered: the PowerShell 5.1 relaunch path (stub syntax only), the release
download path (no release published yet), and `-HookDirectory`.
