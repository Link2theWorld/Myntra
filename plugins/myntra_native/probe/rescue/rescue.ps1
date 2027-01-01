# For the checks that change the proxy or the network, on Windows.
#   rescue.ps1 arm <folder>    saves the settings, and puts them back after 10 minutes
#   rescue.ps1 check <folder>  calls that off, and fails when anything is different now
param([string]$Action, [string]$Folder)
$ErrorActionPreference = 'Stop'
$key = 'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings'

function Save([string]$File) {
  reg.exe export $key $File /y | Out-Null
  if ($LASTEXITCODE) { throw 'the settings cannot be saved' }
}

switch ($Action) {
  'arm' {
    New-Item -ItemType Directory -Force $Folder | Out-Null
    Save "$Folder\before.reg"
    $later = Start-Process pwsh -PassThru -WindowStyle Hidden -ArgumentList @(
      '-NoProfile', '-File', $PSCommandPath, 'later', $Folder)
    $later.Id | Set-Content "$Folder\pid"
  }
  'later' {
    Start-Sleep -Seconds ($env:RESCUE_AFTER ?? 600)
    reg.exe delete "$key\Connections" /f | Out-Null
    reg.exe delete $key /v ProxyServer /f | Out-Null
    reg.exe delete $key /v ProxyOverride /f | Out-Null
    reg.exe delete $key /v AutoConfigURL /f | Out-Null
    reg.exe import "$Folder\before.reg"
    'had to put the settings back' | Set-Content "$Folder\late"
  }
  'check' {
    Stop-Process -Id (Get-Content "$Folder\pid") -ErrorAction SilentlyContinue
    Save "$Folder\after.reg"
    $changes = Compare-Object (Get-Content "$Folder\before.reg") (Get-Content "$Folder\after.reg")
    $changes | Format-Table -AutoSize | Out-String | Write-Host
    if ($changes -or (Test-Path "$Folder\late")) { exit 1 }
  }
  default { exit 2 }
}
