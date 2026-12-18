Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-Utf8File {
    param([string]$Path, [string]$Content, [switch]$Backup)
    if (Test-Path -LiteralPath $Path) {
        $old = [IO.File]::ReadAllText($Path)
        if ($old -eq $Content) { return }
        if ($Backup) { Copy-Item -LiteralPath $Path -Destination "$Path.bak.$([DateTime]::UtcNow.ToString('yyyyMMddHHmmssffff'))" }
    }
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Path)) | Out-Null
    [IO.File]::WriteAllText($Path, $Content, (New-Object Text.UTF8Encoding $false))
}

function Get-VerifiedDownload {
    param([string]$Url, [string]$Sha256, [string]$Destination)
    if ($Sha256 -notmatch '^[a-fA-F0-9]{64}$') { throw "A SHA256 checksum is required for $Url" }
    if ((Test-Path -LiteralPath $Destination) -and (Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash -eq $Sha256) { return $Destination }
    [IO.Directory]::CreateDirectory((Split-Path -Parent $Destination)) | Out-Null
    $temporary = "$Destination.partial"
    try {
        Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $temporary
        if ((Get-FileHash -LiteralPath $temporary -Algorithm SHA256).Hash -ne $Sha256) { throw "Checksum mismatch: $Url" }
        Move-Item -LiteralPath $temporary -Destination $Destination -Force
    } finally {
        if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary }
    }
    return $Destination
}

function Get-TerminalSettingsPath {
    $candidates = @(
        "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json",
        "$env:LOCALAPPDATA\Microsoft\Windows Terminal\settings.json"
    )
    foreach ($candidate in $candidates) { if (Test-Path -LiteralPath $candidate) { return $candidate } }
    return $candidates[0]
}

function Set-JsoncDefaultProfile {
    param([string]$Text, [string]$Guid)
    # Scan strings and comments; replace only the root property.
    $depth = 0; $i = 0; $root = -1
    while ($i -lt $Text.Length) {
        $c = $Text[$i]
        if ($c -eq '/' -and $i + 1 -lt $Text.Length) {
            if ($Text[$i+1] -eq '/') {
                while ($i -lt $Text.Length -and $Text[$i] -ne [char]10) { $i++ }
                continue
            }
            if ($Text[$i+1] -eq '*') {
                $end = $Text.IndexOf('*/', $i+2)
                if ($end -lt 0) { throw 'Unterminated Terminal settings comment' }
                $i = $end + 2; continue
            }
        }
        if ($c -eq '"') {
            $start = $i; $i++
            while ($i -lt $Text.Length) {
                if ($Text[$i] -eq '\') { $i += 2; continue }
                if ($Text[$i] -eq '"') { break }
                $i++
            }
            if ($i -ge $Text.Length) { throw 'Unterminated Terminal settings string' }
            $token = $Text.Substring($start, $i-$start+1)
            if ($depth -eq 1 -and $token -eq '"defaultProfile"') {
                $tail = [regex]::Match($Text.Substring($i+1), '^\s*:\s*"([^"\\]|\\.)*"')
                if (-not $tail.Success) { throw 'Unsupported defaultProfile value; restore valid Terminal settings.' }
                $valueOffset = $tail.Value.IndexOf('"')
                $valueStart = $i + 1 + $valueOffset
                $valueLength = $tail.Length - $valueOffset
                return $Text.Substring(0,$valueStart) + '"' + $Guid + '"' + $Text.Substring($valueStart+$valueLength)
            }
        } elseif ($c -eq '{' -or $c -eq '[') {
            if ($c -eq '{' -and $depth -eq 0) { $root = $i }
            $depth++
        } elseif ($c -eq '}' -or $c -eq ']') { $depth-- }
        $i++
    }
    if ($root -lt 0 -or $depth -ne 0) { throw 'Invalid Terminal settings object' }
    $rest = $Text.Substring($root+1)
    $withoutComments = [regex]::Replace($rest, '(?s)/\*.*?\*/|//[^\r\n]*', '')
    $comma = if ($withoutComments.TrimStart().StartsWith('}')) { '' } else { ',' }
    return $Text.Substring(0,$root+1) + [Environment]::NewLine + '    "defaultProfile": "' + $Guid + '"' + $comma + $rest
}

function Install-TerminalProfile {
    param([string]$Template, [string]$Distribution, [string]$User,
          [string]$FragmentDirectory, [string]$SettingsPath, [switch]$MakeDefault)
    $fragment = Get-Content -Raw -LiteralPath $Template | ConvertFrom-Json
    $md5 = [Security.Cryptography.MD5]::Create()
    try { $bytes = $md5.ComputeHash([Text.Encoding]::UTF8.GetBytes("wsl.dotfiles/$Distribution")) } finally { $md5.Dispose() }
    $guid = '{' + (New-Object Guid (,$bytes)).ToString() + '}'
    $fragment.profiles[0].guid = $guid
    $fragment.profiles[0].name = "WSL $Distribution"
    $fragment.profiles[0].commandline = "wsl.exe --distribution $Distribution --user $User --cd ~"
    Write-Utf8File -Path (Join-Path $FragmentDirectory "$Distribution.json") -Content ($fragment | ConvertTo-Json -Depth 12) -Backup
    if ($MakeDefault) {
        $text = if (Test-Path -LiteralPath $SettingsPath) { [IO.File]::ReadAllText($SettingsPath) } else { '{}' }
        Write-Utf8File -Path $SettingsPath -Content (Set-JsoncDefaultProfile -Text $text -Guid $guid) -Backup
    }
    return $guid
}

function Install-UserFont {
    param($Asset, [string]$Cache, [string]$FontDirectory, [string]$RegistryPath, [switch]$ForceInstall)
    Add-Type -AssemblyName System.Drawing
    $family = 'JetBrainsMono Nerd Font Mono'
    $fonts = New-Object Drawing.Text.InstalledFontCollection
    try { if (-not $ForceInstall -and $fonts.Families.Name -contains $family) { Write-Host "Font already available: $family"; return } }
    finally { $fonts.Dispose() }
    # The family name can differ by Windows build; installed files are the reliable
    # signal, and overwriting them fails while Terminal has them open.
    $userFonts = if ($FontDirectory) { $FontDirectory } else { Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts' }
    $faces = @('Regular', 'Bold', 'Italic', 'BoldItalic') | ForEach-Object { Join-Path $userFonts "JetBrainsMonoNerdFontMono-$_.ttf" }
    if (-not $ForceInstall -and @($faces | Where-Object { -not (Test-Path -LiteralPath $_) }).Count -eq 0) { Write-Host "Font files already installed: $family"; return }
    $archive = Get-VerifiedDownload -Url $Asset.url -Sha256 $Asset.sha256 -Destination (Join-Path $Cache 'JetBrainsMono.zip')
    $extract = Join-Path $Cache 'JetBrainsMono'
    Expand-Archive -LiteralPath $archive -DestinationPath $extract -Force
    if (-not $FontDirectory) { $FontDirectory = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts' }
    [IO.Directory]::CreateDirectory($fontDirectory) | Out-Null
    $registry = if ($RegistryPath) { $RegistryPath } else { 'HKCU:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts' }
    New-Item -Path $registry -Force | Out-Null
    if (-not ('Dotfiles.NativeFonts' -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
namespace Dotfiles {
 public static class NativeFonts {
  [DllImport("gdi32.dll", CharSet=CharSet.Unicode)] public static extern int AddFontResource(string path);
  [DllImport("gdi32.dll", CharSet=CharSet.Unicode)] public static extern bool RemoveFontResource(string path);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern IntPtr SendMessageTimeout(
    IntPtr window, uint message, UIntPtr wparam, string lparam, uint flags, uint timeout, out UIntPtr result);
 }
}
"@
    }
    $selected = @(Get-ChildItem -LiteralPath $extract -Recurse -File |
        Where-Object { $_.Name -match '^JetBrainsMonoNerdFontMono-(Regular|Bold|Italic|BoldItalic)\.ttf$' })
    if ($selected.Count -ne 4) { throw 'Expected the four JetBrains Mono Nerd Font Mono faces' }
    foreach ($font in $selected) {
        $destination = Join-Path $fontDirectory $font.Name
        Copy-Item -LiteralPath $font.FullName -Destination $destination -Force
        $private = New-Object Drawing.Text.PrivateFontCollection
        try {
            $private.AddFontFile($destination)
            $label = $private.Families[0].Name + ' ' + ($font.BaseName -replace '^.*-','') + ' (TrueType)'
        } finally { $private.Dispose() }
        New-ItemProperty -Path $registry -Name $label -Value $destination -PropertyType String -Force | Out-Null
        [Dotfiles.NativeFonts]::AddFontResource($destination) | Out-Null
    }
    $result = [UIntPtr]::Zero
    [Dotfiles.NativeFonts]::SendMessageTimeout([IntPtr]0xffff, 0x001d, [UIntPtr]::Zero, '', 2, 1000, [ref]$result) | Out-Null
}
