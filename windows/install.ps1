#requires -Version 5.1
# Entry point that works from Windows PowerShell 5.1 or PowerShell 7.
# It only relaunches Install-Distro.ps1 in PowerShell 7; it changes nothing itself.
# Keep this file parseable by 5.1 (no PowerShell 7-only syntax).
$main = Join-Path $PSScriptRoot 'Install-Distro.ps1'
if ($PSVersionTable.PSVersion.Major -ge 7) {
    & $main @args
    exit $LASTEXITCODE
}
$pwsh = Get-Command pwsh.exe -ErrorAction SilentlyContinue
if (-not $pwsh) {
    Write-Error 'PowerShell 7 is required. Install it with: winget install --id Microsoft.PowerShell --source winget'
    exit 1
}
# Arrays (for example -Runtimes node,dotnet) reach native commands as separate
# arguments, so join them back into one ';'-separated value.
$forward = @()
foreach ($item in $args) {
    if ($item -is [array]) { $forward += ($item -join ';') } else { $forward += [string]$item }
}
& $pwsh.Source -NoLogo -NoProfile -ExecutionPolicy Bypass -File $main @forward
exit $LASTEXITCODE
