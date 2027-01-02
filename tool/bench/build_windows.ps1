<#
.SYNOPSIS
build_windows.ps1 <checkout> <ref> <out>: the app of <ref> as its installer
puts it, in <out>/ship.
#>
param([string]$Checkout, [string]$Ref, [string]$Out)
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$null = New-Item -ItemType Directory -Force $Out
$Out = (Resolve-Path $Out).Path

if ($Ref -like 'concord-v*') {
    gh release download $Ref --repo Link2theWorld/Myntra --pattern '*-setup.exe' --dir "$env:RUNNER_TEMP/release"
    $installed = "$env:ProgramFiles\Bench $Ref"
    Start-Process (Get-Item "$env:RUNNER_TEMP/release/*-setup.exe") -Wait -ArgumentList '/VERYSILENT',
        '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-', '/NOICONS', "/DIR=`"$installed`""
    Copy-Item $installed "$Out/ship" -Recurse
    Start-Process "$installed\unins000.exe" -Wait -ArgumentList '/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART'
} else {
    Push-Location $Checkout
    flutter pub get
    cargo fetch --locked --manifest-path services/helper/Cargo.toml
    cargo fetch --locked --manifest-path plugins/rust_api/rust/Cargo.toml
    # Windows PowerShell, which the packaging runs, finds no module of its own
    # on the path of PowerShell 7.
    Remove-Item Env:PSModulePath
    dart tool/package.dart windows --concord --arch amd64 --tag concord-v0.0.1-pre.1 --env stable
    Copy-Item build/concord-release/windows/x64/concord/runner/Release "$Out/ship" -Recurse
    Pop-Location
}
Get-ChildItem "$Out/ship" | Format-Table Name, Length
