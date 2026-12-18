#requires -Version 7.2
<#
.SYNOPSIS
Creates or updates a wsl.dotfiles distro from a prebuilt rootfs image.

.DESCRIPTION
The image (image/Dockerfile) already contains the whole OS layer: packages,
Docker Engine, wsl.conf and helper scripts. This script imports it, runs root
provisioning (user, hostname, /etc/hosts, Windows program links, optional CA
certificates), copies this checkout to ~/.dotfiles, runs per-user setup, runs
optional root hooks, and adds a Windows Terminal profile. Reruns are safe.

.EXAMPLE
.\windows\install.ps1 -Distribution dev -Image .\dist\wsl-dotfiles-2026.12.18-abc-amd64.tar.gz

.EXAMPLE
.\windows\install.ps1 -Distribution dev -LinuxUser me -Runtimes node,dotnet `
  -Identity 'work|~/src/work/|Me|me@work.example|me-work', 'personal|~/src/personal/|Me|me@example.com|me'
#>
[CmdletBinding(PositionalBinding = $false)]
param(
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9-]{0,62}$')][string]$Distribution = 'dev',
    [ValidatePattern('^[a-z_][a-z0-9_-]{0,30}$')][string]$LinuxUser,
    [string]$InstallDirectory,
    # Local rootfs tarball. Default: the release asset pinned in assets.lock.json.
    [string]$Image,
    # Expected SHA256 of -Image. Default: the adjacent <image>.sha256 file.
    [string]$ImageSha256,
    [string]$GitName,
    [string]$GitEmail,
    # 'label|dir[,dir]|name|email[|github-user[|ssh-signing-key]]'. Repeat, or
    # separate identities with ';' (',' separates folders within one identity).
    [string[]]$Identity,
    # mise runtimes for the user: node, dotnet, python, java, go, uv.
    [string[]]$Runtimes,
    # Extra CA certificates (PEM) to trust inside the distro.
    [string[]]$CaCertificate,
    # Directory of *.sh hooks run as root, in name order, after user setup.
    [string]$HookDirectory,
    # Leave the Linux password unset; print the command to set it later.
    [switch]$DeferPassword,
    [switch]$KeepDefaults,
    [switch]$SkipTerminal,
    [switch]$NonInteractive,
    [switch]$DryRun
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$env:WSL_UTF8 = '1'
Import-Module (Join-Path $PSScriptRoot 'Bootstrap.psm1') -Force -DisableNameChecking

function Split-List([string[]]$Values, [string]$Separator = '[,;]') { @($Values | ForEach-Object { $_ -split $Separator } | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
function ConvertTo-Base64([string]$Text) { [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($Text)) }
function Invoke-Wsl {
    param([string[]]$Arguments, [string]$InputText, [switch]$Capture)
    $all = @('--distribution', $Distribution) + $Arguments
    if ($PSBoundParameters.ContainsKey('InputText')) { $output = $InputText | & wsl.exe @all }
    elseif ($Capture) { $output = & wsl.exe @all }
    else { & wsl.exe @all | Out-Host; $output = $null }
    if ($LASTEXITCODE -ne 0) { throw "wsl.exe $($Arguments -join ' ') failed with exit code $LASTEXITCODE" }
    if ($Capture) { return (($output | Out-String) -replace [char]0, '').Trim() }
    if ($null -ne $output) { $output | Out-Host }
}
function ConvertTo-LinuxPath([string]$WindowsPath) {
    Invoke-Wsl -Capture -Arguments @('-u', 'root', '--exec', 'wslpath', '-u', ([IO.Path]::GetFullPath($WindowsPath)))
}

if (-not [Environment]::Is64BitProcess -or $env:PROCESSOR_ARCHITECTURE -ne 'AMD64') { throw 'Requires Windows 11 x64 and 64-bit PowerShell 7.' }
$repo = Split-Path -Parent $PSScriptRoot
$configRoot = Join-Path $env:LOCALAPPDATA 'wsl.dotfiles'
$cache = Join-Path $configRoot 'cache'
$statePath = Join-Path $configRoot "distros\$Distribution.json"
$assets = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'assets.lock.json') | ConvertFrom-Json
$Runtimes = Split-List $Runtimes
$CaCertificate = Split-List $CaCertificate
$Identity = Split-List $Identity ';'

# --- WSL prerequisite and ownership ------------------------------------------
$null = & wsl.exe --version 2>&1
if ($LASTEXITCODE -ne 0) {
    throw 'WSL is not installed. From an elevated terminal run: wsl --install --no-distribution, restart Windows, then rerun this script.'
}
$distros = @((& wsl.exe --list --quiet) -replace [char]0, '' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
$exists = $distros -contains $Distribution
$state = if (Test-Path -LiteralPath $statePath) { Get-Content -Raw -LiteralPath $statePath | ConvertFrom-Json } else { $null }
if ($exists -and -not $state) { throw "Distro '$Distribution' exists and is not managed by wsl.dotfiles. Choose another name." }
if ($state) {
    if (-not $LinuxUser) { $LinuxUser = $state.linuxUser }
    if (-not $InstallDirectory) { $InstallDirectory = $state.installDirectory }
    if ($LinuxUser -ne $state.linuxUser -or [IO.Path]::GetFullPath($InstallDirectory) -ne $state.installDirectory) {
        throw 'Changing the user or disk location of a managed distro is not supported. Choose a new distro name.'
    }
}
if (-not $LinuxUser) {
    $candidate = ($env:USERNAME.ToLowerInvariant() -replace '[^a-z0-9_-]', '')
    if ($candidate -match '^[a-z_][a-z0-9_-]{0,30}$' -and $NonInteractive) { $LinuxUser = $candidate }
    elseif ($NonInteractive) { throw 'Provide -LinuxUser.' }
    else { $answer = Read-Host "Linux user name [$candidate]"; $LinuxUser = if ($answer) { $answer } else { $candidate } }
}
if ($LinuxUser -notmatch '^[a-z_][a-z0-9_-]{0,30}$' -or $LinuxUser -eq 'root') { throw 'Choose a normal Linux user name, not root.' }
if (-not $InstallDirectory) { $InstallDirectory = Join-Path $env:LOCALAPPDATA "wsl\$Distribution" }
$InstallDirectory = [IO.Path]::GetFullPath($InstallDirectory)
if ($exists) {
    $registration = @(Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Lxss' | Get-ItemProperty | Where-Object DistributionName -eq $Distribution)
    if ($registration.Count -ne 1 -or ($registration[0].BasePath -replace '^\\\\\?\\', '').TrimEnd('\') -ine $InstallDirectory.TrimEnd('\')) {
        throw 'The registered distro location differs from saved ownership. Refusing to adopt it.'
    }
} elseif ((Test-Path -LiteralPath $InstallDirectory) -and @(Get-ChildItem -LiteralPath $InstallDirectory -Force).Count) {
    throw "Install directory is not empty: $InstallDirectory"
}

# --- Inputs ------------------------------------------------------------------
foreach ($runtime in $Runtimes) { if ($runtime -notin @('node', 'dotnet', 'python', 'java', 'go', 'uv')) { throw "Unknown runtime: $runtime" } }
foreach ($entry in @($Identity | Where-Object { $_ })) {
    $parts = $entry -split '\|'
    if ($parts.Count -lt 4 -or $parts[0] -notmatch '^[a-z0-9][a-z0-9-]{0,30}$' -or -not $parts[1] -or -not $parts[2] -or $parts[3] -notmatch '@') {
        throw "Identity must be 'label|dir[,dir]|name|email[|github-user[|signing-key]]': $entry"
    }
}
foreach ($ca in $CaCertificate) {
    if (-not (Test-Path -LiteralPath $ca -PathType Leaf)) { throw "CA certificate not found: $ca" }
    if ((Get-Content -Raw -LiteralPath $ca) -notmatch '-----BEGIN CERTIFICATE-----') { throw "CA certificate must be PEM: $ca" }
}
$hooks = @()
if ($HookDirectory) {
    if (-not (Test-Path -LiteralPath $HookDirectory -PathType Container)) { throw "Hook directory not found: $HookDirectory" }
    $hooks = @(Get-ChildItem -LiteralPath $HookDirectory -Filter '*.sh' -File | Sort-Object Name)
}
if (-not $exists) {
    if ($Image) {
        $Image = [IO.Path]::GetFullPath($Image)
        if (-not (Test-Path -LiteralPath $Image -PathType Leaf)) { throw "Image not found: $Image" }
        if (-not $ImageSha256 -and (Test-Path -LiteralPath "$Image.sha256")) { $ImageSha256 = ((Get-Content -Raw -LiteralPath "$Image.sha256") -split '\s+')[0] }
        if ($ImageSha256 -notmatch '^[A-Fa-f0-9]{64}$') { throw 'Provide -ImageSha256 or an adjacent .sha256 file for -Image.' }
    } elseif (-not $assets.image.url) {
        throw 'No released image is pinned in assets.lock.json yet. Build one with image/build.sh and pass -Image.'
    }
}

Write-Host "Distro:      $Distribution ($(if ($exists) { 'update' } else { 'new' }))"
Write-Host "User:        $LinuxUser"
Write-Host "Disk:        $InstallDirectory"
if (-not $exists) { Write-Host "Image:       $(if ($Image) { $Image } else { $assets.image.url })" }
if ($GitEmail) { Write-Host "Default Git: $GitName <$GitEmail>" }
foreach ($entry in @($Identity | Where-Object { $_ })) { $p = $entry -split '\|'; Write-Host "Identity:    $($p[0]) -> $($p[1]) ($($p[3]))" }
Write-Host "Runtimes:    $(if ($Runtimes) { $Runtimes -join ', ' } else { '(none)' })"
if ($CaCertificate) { Write-Host "Extra CAs:   $($CaCertificate.Count)" }
if ($hooks) { Write-Host "Root hooks:  $($hooks.Name -join ', ')" }
Write-Host "Defaults:    $(if ($KeepDefaults) { 'keep current WSL/Terminal defaults' } else { 'make this the default distro and Terminal profile' })"
if ($DryRun) { Write-Host 'Dry run: no changes made.'; return }
if (-not $NonInteractive) {
    $answer = Read-Host 'Continue? [Y/n]'
    if ($answer -match '^[Nn]') { Write-Host 'Cancelled; no changes made.'; return }
}

# --- Import ------------------------------------------------------------------
if (-not $exists) {
    if (-not $Image) {
        $Image = Get-VerifiedDownload -Url $assets.image.url -Sha256 $assets.image.sha256 -Destination (Join-Path $cache (Split-Path -Leaf $assets.image.url))
    } elseif ((Get-FileHash -LiteralPath $Image -Algorithm SHA256).Hash -ne $ImageSha256.ToUpperInvariant()) {
        throw "Checksum mismatch for $Image"
    }
    [IO.Directory]::CreateDirectory($InstallDirectory) | Out-Null
    & wsl.exe --import $Distribution $InstallDirectory $Image --version 2
    if ($LASTEXITCODE -ne 0) { throw 'wsl --import failed' }
    $state = [pscustomobject]@{ linuxUser = $LinuxUser; installDirectory = $InstallDirectory; complete = $false }
    Write-Utf8File -Path $statePath -Content ($state | ConvertTo-Json -Depth 4)
}

# --- Windows helpers used inside the distro ----------------------------------
$relay = $assets.npiperelay
$null = Get-VerifiedDownload -Url $relay.url -Sha256 $relay.sha256 -Destination (Join-Path $configRoot 'bin\npiperelay.exe')

# --- Root provisioning -------------------------------------------------------
$lines = @("user=$LinuxUser", "hostname=$Distribution")
foreach ($name in @('USERPROFILE', 'LOCALAPPDATA', 'APPDATA', 'ProgramFiles', 'SystemRoot', 'USERNAME')) {
    $value = [Environment]::GetEnvironmentVariable($name)
    if ($value) { $lines += "win.$name=$value" }
}
foreach ($ca in $CaCertificate) { $lines += "ca=$(ConvertTo-LinuxPath $ca)" }
Invoke-Wsl -Arguments @('-u', 'root', '--exec', '/usr/local/lib/dotfiles/provision') -InputText ($lines -join "`n")
# Restart so the default user and hostname from wsl.conf apply.
& wsl.exe --terminate $Distribution | Out-Null

# --- User layer --------------------------------------------------------------
$source = ConvertTo-LinuxPath $repo
Invoke-Wsl -Arguments @('-u', $LinuxUser, '--exec', 'bash', "$source/windows/copy-source.sh", $source)
$setup = @('-u', $LinuxUser, '--cd', "/home/$LinuxUser", '--exec', 'bash', "/home/$LinuxUser/.dotfiles/setup", 'install', '--non-interactive', '--no-doctor')
if ($GitName) { $setup += @('--git-name-base64', (ConvertTo-Base64 $GitName)) }
if ($GitEmail) { $setup += @('--git-email-base64', (ConvertTo-Base64 $GitEmail)) }
foreach ($entry in @($Identity | Where-Object { $_ })) { $setup += @('--identity-base64', (ConvertTo-Base64 $entry)) }
foreach ($runtime in $Runtimes) { $setup += @('--with', $runtime) }
Invoke-Wsl -Arguments $setup

foreach ($hook in $hooks) {
    Write-Host "Running hook $($hook.Name)"
    $hookPath = ConvertTo-LinuxPath $hook.FullName
    Invoke-Wsl -Arguments @('-u', 'root', '--exec', 'env', "DOTFILES_USER=$LinuxUser", "DOTFILES_DISTRO=$Distribution", 'bash', $hookPath)
}

# --- Password ----------------------------------------------------------------
$passwordState = Invoke-Wsl -Capture -Arguments @('-u', 'root', '--exec', 'passwd', '--status', $LinuxUser)
if ($passwordState -notmatch '^\S+\s+P\s') {
    if ($DeferPassword -or $NonInteractive) {
        Write-Warning "Set the Linux password (needed for sudo): wsl -d $Distribution -u root -- passwd $LinuxUser"
    } else {
        # Called directly (not through Invoke-Wsl) so passwd keeps the console TTY.
        & wsl.exe --distribution $Distribution -u root --exec passwd $LinuxUser
        if ($LASTEXITCODE -ne 0) { throw 'Linux password setup did not complete; rerun to retry.' }
    }
}

# --- Verify ------------------------------------------------------------------
Invoke-Wsl -Arguments @('-u', $LinuxUser, '--cd', "/home/$LinuxUser", '--exec', 'bash', "/home/$LinuxUser/.dotfiles/setup", 'verify')

# --- Windows Terminal --------------------------------------------------------
if (-not $SkipTerminal) {
    Install-UserFont -Asset $assets.font -Cache $cache
    Install-TerminalProfile -Template (Join-Path $PSScriptRoot 'terminal-profile.json') -Distribution $Distribution -User $LinuxUser `
        -FragmentDirectory (Join-Path $env:LOCALAPPDATA 'Microsoft\Windows Terminal\Fragments\wsl.dotfiles') `
        -SettingsPath (Get-TerminalSettingsPath) -MakeDefault:(-not $KeepDefaults) | Out-Null
}
if (-not $KeepDefaults) {
    & wsl.exe --set-default $Distribution
    if ($LASTEXITCODE -ne 0) { throw 'Could not set the default distro' }
}
$state.complete = $true
Write-Utf8File -Path $statePath -Content ($state | ConvertTo-Json -Depth 4) -Backup
Write-Host "Complete. Open a new terminal: wsl -d $Distribution"
