function Step($t) { '##### {0:HH:mm:ss.fff} {1}' -f (Get-Date), $t | Out-Host }
Get-NetAdapter | Format-Table Name, InterfaceDescription, Status, MediaConnectionState, InterfaceType, Virtual | Out-Host
Get-NetRoute -DestinationPrefix '0.0.0.0/0' | Format-Table | Out-Host
Get-Command New-VMSwitch, docker, devcon -ErrorAction SilentlyContinue | Format-Table | Out-Host
docker network ls
Test-Path C:\Windows\INF\netloop.inf
$job = Start-Process -PassThru -NoNewWindow -FilePath 'plugins\myntra_native\rust\target\debug\examples\zz_watch.exe' -ArgumentList '150','MyntraConcordHelper' -RedirectStandardOutput out.txt
Start-Sleep 3
function Tail { Get-Content out.txt | Out-Host }
Step 'switch'
New-VMSwitch -Name try -SwitchType Internal -ErrorAction Continue | Out-Host
New-VMSwitch -Name try2 -SwitchType Internal -ErrorAction Continue | Out-Host
pnputil /add-device /? | Out-Host
pnputil /add-driver C:\Windows\INF\netloop.inf /install | Out-Host
Get-NetAdapter | Format-Table Name, InterfaceDescription, Status, MediaConnectionState, InterfaceType | Out-Host
Start-Sleep 3; Tail
$a = (Get-NetAdapter | ? Name -like '*try)*' | Select -First 1).Name
"using $a" | Out-Host
Step 'address'; New-NetIPAddress -InterfaceAlias $a -IPAddress 10.77.0.2 -PrefixLength 24 | Out-Null; Start-Sleep 5; Tail
Step 'route'; New-NetRoute -InterfaceAlias $a -DestinationPrefix 0.0.0.0/0 -NextHop 10.77.0.1 -RouteMetric 0 -PolicyStore ActiveStore | Out-Null; Set-NetIPInterface -InterfaceAlias $a -InterfaceMetric 1; Start-Sleep 3; Tail
Step 'dns'; Set-DnsClientServerAddress -InterfaceAlias $a -ServerAddresses 10.77.0.53; Start-Sleep 3; Tail
Step 'disable'; Disable-NetAdapter $a -Confirm:$false; Start-Sleep 4; Tail
Step 'enable'; Enable-NetAdapter $a -Confirm:$false; Start-Sleep 6; Tail
Step 'rename'; Rename-NetAdapter $a MyntraConcordHelper; Start-Sleep 3; Tail
Step 'own route'; New-NetRoute -InterfaceAlias MyntraConcordHelper -DestinationPrefix 0.0.0.0/0 -NextHop 10.77.0.1 -RouteMetric 0 -PolicyStore ActiveStore | Out-Null; Start-Sleep 3; Tail
Step 'renew'; ipconfig /renew | Out-Null; Start-Sleep 4; Tail
Step 'gone'; Remove-VMSwitch try -Force; Remove-VMSwitch try2 -Force; Start-Sleep 4; Tail
Step 'end'
$job.WaitForExit(); Tail
