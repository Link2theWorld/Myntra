# Opens the network again whatever the exam left behind. Each line undoes
# something that may not be there, so none of them may stop it.
$ErrorActionPreference = 'Continue'
$helper = "$env:ProgramFiles\Myntra Concord\MyntraConcordHelper.exe"
taskkill.exe /F /IM 'Myntra Concord.exe'
taskkill.exe /F /IM concord.exe
sc.exe start MyntraConcordHelper
pktmon.exe stop
if (Test-Path $helper) {
    & $helper --strict-off
    & $helper --release-kill-switch
    & $helper uninstall
}
foreach ($network in '2001:db8:e2e::/48', '::/0') {
    Remove-NetRoute -DestinationPrefix $network -NextHop '2001:db8:e2e:1::1' -Confirm:$false -ErrorAction SilentlyContinue
}
exit 0
