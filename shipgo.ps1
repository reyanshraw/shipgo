#!/usr/bin/env pwsh
# shipgo for Windows (PowerShell) - runs the full bash implementation through Git for Windows.
# Same commands and behaviour as macOS/Linux, always in step with shipgo.sh.
$ErrorActionPreference = 'Stop'
$script = Join-Path $PSScriptRoot 'shipgo.sh'
if (-not (Test-Path $script)) { Write-Error "shipgo.sh not found next to $PSCommandPath"; exit 1 }

function Find-Bash {
  $cands = @()
  $git = Get-Command git -ErrorAction SilentlyContinue
  if ($git) {
    $root = Split-Path (Split-Path $git.Source)
    $cands += (Join-Path $root 'bin\bash.exe'), (Join-Path $root 'usr\bin\bash.exe')
  }
  $cands += "$env:ProgramFiles\Git\bin\bash.exe", "${env:ProgramFiles(x86)}\Git\bin\bash.exe", "$env:LOCALAPPDATA\Programs\Git\bin\bash.exe"
  foreach ($p in $cands) { if ($p -and (Test-Path $p)) { return $p } }
  $b = Get-Command bash -ErrorAction SilentlyContinue
  if ($b) { return $b.Source }
  return $null
}

$bash = Find-Bash
if (-not $bash) {
  Write-Host 'shipgo needs Git for Windows (it ships bash): https://git-scm.com/download/win' -ForegroundColor Red
  exit 1
}
& $bash $script @args
exit $LASTEXITCODE
