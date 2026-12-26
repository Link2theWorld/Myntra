# Sits this machine's part of the exam, first the service and then the whole
# app: run_exam.ps1 <the bundle's zip> <folder for the log and the rows>
param(
    [Parameter(Mandatory)][string]$Bundle,
    [Parameter(Mandatory)][string]$Out
)
$ErrorActionPreference = 'Stop'

# The service refuses a folder that other accounts can write.
$app = "$env:ProgramFiles\Myntra Concord"
New-Item -ItemType Directory $app, $Out -Force | Out-Null
tar.exe -xf $Bundle -C $app
if ($LASTEXITCODE -ne 0) { throw 'The bundle did not unpack.' }
Rename-Item "$app\Myntra.exe" 'Myntra Concord.exe'

# The runner's own agent sits behind the same block, so whatever hangs, the
# network opens again.
$limit = if ($env:CONCORD_E2E_LIMIT) { [int]$env:CONCORD_E2E_LIMIT } else { 900 }
Start-Process pwsh -WindowStyle Hidden -ArgumentList '-Command',
    "Start-Sleep $limit; & '$PSScriptRoot\open_network.ps1'"

$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
& "$app\MyntraConcordHelper.exe" install --owner-sid $sid
if ($LASTEXITCODE -ne 0) { throw 'The Helper was not installed.' }
$env:CONCORD_E2E_LOG = "$Out\log.txt"
# Nobody is here to agree to the terms. The package's exam asks about those.
$env:FLCLASH_ACCEPT_DISCLAIMER = '1'

function Invoke-Layer([string]$Layer) {
    $env:CONCORD_E2E_LAYER = $Layer
    $env:CONCORD_E2E_ROWS = "$Out\rows-$Layer.jsonl"
    Remove-Item $env:CONCORD_E2E_ROWS -ErrorAction SilentlyContinue
    $run = Start-Process "$app\Myntra Concord.exe" -PassThru
    $null = $run.Handle
    if (-not $run.WaitForExit($limit * 1000)) {
        $run.Kill()
        return 2
    }
    return $run.ExitCode
}

$status = 0
foreach ($layer in 'core', 'app') {
    $code = Invoke-Layer $layer
    # The examiner was blind, which says nothing about the app.
    if ($code -eq 3) { $code = Invoke-Layer $layer }
    if ($code -ne 0) { $status = $code }
}
& "$PSScriptRoot\open_network.ps1"
exit $status
