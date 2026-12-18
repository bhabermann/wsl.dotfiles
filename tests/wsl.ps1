#requires -Version 7.2
# End-to-end test: installs a uniquely named disposable distro with the real
# installer, checks it, and removes it. Daily-use distros and defaults are untouched.
# Usage: pwsh tests/wsl.ps1 -Image dist\wsl-dotfiles-...tar.gz [-CaCertificate ca.crt] [-Keep]
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Image,
    [string[]]$CaCertificate,
    [switch]$Keep
)
$ErrorActionPreference = 'Stop'
$env:WSL_UTF8 = '1'
$repo = Split-Path -Parent $PSScriptRoot
$id = [guid]::NewGuid().ToString('N').Substring(0, 8)
$distribution = "dotfiles-test-$id"
$disk = Join-Path ([IO.Path]::GetTempPath()) "wsl-dotfiles-test-$id"
$statePath = Join-Path $env:LOCALAPPDATA "wsl.dotfiles\distros\$distribution.json"
$results = [ordered]@{}
function Invoke-Test([string]$User, [string]$Script) {
    # Explicit Linux home: a bare ~ can be expanded to the Windows profile first.
    $linuxHome = if ($User -eq 'root') { '/root' } else { "/home/$User" }
    $output = & wsl.exe --distribution $distribution -u $User --cd $linuxHome --exec bash -lc $Script 2>&1
    [pscustomobject]@{ Code = $LASTEXITCODE; Output = (($output | Out-String) -replace [char]0, '').Trim() }
}
function Assert-Check([string]$Name, [string]$User, [string]$Script) {
    $r = Invoke-Test $User $Script
    $results[$Name] = if ($r.Code -eq 0) { 'pass' } else { "FAIL: $($r.Output)" }
    if ($r.Code -ne 0) { Write-Host "FAIL $Name`n$($r.Output)" -ForegroundColor Red } else { Write-Host "ok   $Name" }
}
try {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $install = @{
        Distribution = $distribution; LinuxUser = 'developer'; InstallDirectory = $disk; Image = $Image
        Identity = @('work|~/src/work/|Fixture Work|work@example.invalid|fixture-work', 'personal|~/src/personal/|Fixture|me@example.invalid|fixture')
        DeferPassword = $true; KeepDefaults = $true; SkipTerminal = $true; NonInteractive = $true
    }
    if ($CaCertificate) { $install.CaCertificate = $CaCertificate }
    & (Join-Path $repo 'windows\Install-Distro.ps1') @install
    $timer.Stop()
    Write-Host ('Install: {0:N1}s' -f $timer.Elapsed.TotalSeconds)

    Assert-Check 'systemd PID 1' developer 'test "$(cat /proc/1/comm)" = systemd'
    Assert-Check 'no failed units' developer 'test -z "$(systemctl --failed --no-legend)"'
    Assert-Check 'default user' root 'grep -q "^default = developer" /etc/wsl.conf'
    Assert-Check 'hostname' developer "test `"`$(hostname)`" = $distribution"
    Assert-Check 'sudo resolves host' developer 'getent hosts "$(hostname)" >/dev/null'
    Assert-Check 'no Windows PATH' developer '! tr : "\n" <<< "$PATH" | grep -q "^/mnt/"'
    Assert-Check 'interop via winbin' developer 'cmd.exe /d /c ver | grep -qi windows'
    Assert-Check 'explorer/clip linked' developer 'test -x /usr/local/bin/explorer.exe -a -x /usr/local/bin/clip.exe'
    Assert-Check 'App Execution Alias via winbin' developer 'test ! -e /usr/local/bin/pwsh.exe || pwsh.exe -NoLogo -NoProfile -Command exit 0'
    Assert-Check 'mise shims in non-interactive zsh' developer 'zsh -c "tr : \"\n\" <<< \$PATH" | grep -qx "$HOME/.local/share/mise/shims"'
    Assert-Check 'docker without sudo' developer 'docker info >/dev/null'
    Assert-Check 'docker run' developer 'docker run --rm hello-world >/dev/null'
    Assert-Check 'mise https' developer 'mise ls-remote node 2>/dev/null | tail -1 | grep -q .'
    Assert-Check 'git identity routing' developer 'mkdir -p ~/src/work/r && cd ~/src/work/r && git init -q && test "$(git config user.email)" = work@example.invalid'
    Assert-Check 'commit refused outside identity folders' developer 'mkdir -p ~/x && cd ~/x && git init -q && ! git commit --allow-empty -qm t 2>/dev/null'
    Assert-Check 'password locked (deferred)' root 'passwd --status developer | grep -q " L "'
    Assert-Check 'zsh startup < 300 ms' developer 'zsh -ic exit; s=$(date +%s%N); for i in 1 2 3 4 5; do zsh -ic exit; done; e=$(date +%s%N); ms=$(( (e-s)/5000000 )); echo "${ms}ms"; test $ms -lt 300'
    $r = Invoke-Test developer 'zsh -ic exit; s=$(date +%s%N); for i in 1 2 3 4 5; do zsh -ic exit; done; e=$(date +%s%N); echo $(( (e-s)/5000000 ))'
    Write-Host "zsh warm start: $($r.Output) ms"
    & wsl.exe --terminate $distribution | Out-Null
    $cold = [Diagnostics.Stopwatch]::StartNew()
    $null = & wsl.exe --distribution $distribution -u developer --exec bash -c 'until docker info >/dev/null 2>&1; do sleep 0.1; done'
    $cold.Stop()
    Write-Host ('Cold start to Docker ready: {0:N2}s' -f $cold.Elapsed.TotalSeconds)
    $failed = @($results.GetEnumerator() | Where-Object { $_.Value -ne 'pass' })
    if ($failed) { throw "$($failed.Count) check(s) failed: $($failed.Name -join ', ')" }
    Write-Host "PASS: $($results.Count) checks on $distribution"
} finally {
    if (-not $Keep) {
        $registration = @(Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' | Get-ItemProperty | Where-Object DistributionName -eq $distribution)
        if ($registration.Count -eq 1) {
            if (($registration[0].BasePath -replace '^\\\\\?\\', '').TrimEnd('\') -ine $disk.TrimEnd('\')) { throw 'Refusing cleanup of unexpected distro registration' }
            & wsl.exe --unregister $distribution | Out-Null
        }
        if ($distribution -like 'dotfiles-test-*' -and (Test-Path -LiteralPath $statePath)) { Remove-Item -LiteralPath $statePath }
        if ((Test-Path -LiteralPath $disk) -and $disk -like '*wsl-dotfiles-test-*') { Remove-Item -LiteralPath $disk -Recurse -Force }
    } else { Write-Host "Kept $distribution (disk: $disk)" }
}
