step() { echo "##### $(perl -MTime::HiRes=time -e 'printf "%.3f", time') $*"; }
route -n get default; ifconfig -a | grep -E '^[a-z]|status|inet '; networksetup -listallhardwareports; scutil --nwi
watch=plugins/myntra_native/rust/target/debug/examples/zz_watch
$watch 170 utun88 2>&1 | perl -MTime::HiRes=time -ne '$|=1; printf "      %.3f %s", time, $_' &
sleep 2
step feth; sudo ifconfig feth0 create; sudo ifconfig feth1 create; sudo ifconfig feth0 peer feth1; sudo ifconfig feth0 10.77.0.2/24 up; sudo ifconfig feth1 up; sleep 2
ifconfig feth0
scutil <<< 'show State:/Network/Interface/feth0/Link'
step become primary
sudo scutil <<S
d.init
d.add Addresses * 10.77.0.2
d.add SubnetMasks * 255.255.255.0
d.add InterfaceName feth0
d.add Router 10.77.0.1
d.add OverridePrimary # 1
set State:/Network/Service/myntra-try/IPv4
S
sleep 3
step see; route -n get default | grep -E 'gateway|interface'; scutil <<< 'show State:/Network/Global/IPv4'; netstat -rn -f inet | grep default
step peer down; sudo ifconfig feth1 down; sleep 3; ifconfig feth0 | grep -E 'flags|status'; scutil <<< 'show State:/Network/Interface/feth0/Link'; route -n get default | grep -E 'gateway|interface'
step peer up; sudo ifconfig feth1 up; sleep 3; route -n get default | grep -E 'gateway|interface'
step quick flip; sudo sh -c 'ifconfig feth1 down; ifconfig feth1 up'; sleep 3
step feth0 down; sudo ifconfig feth0 down; sleep 3; ifconfig feth0 | grep -E 'flags|status'; scutil <<< 'show State:/Network/Interface/feth0/Link'; route -n get default | grep -E 'gateway|interface'
step feth0 up; sudo ifconfig feth0 up; sleep 3
step address; sudo ifconfig feth0 alias 10.77.0.9/24; sleep 2; sudo ifconfig feth0 -alias 10.77.0.9; sleep 2
step dns; sudo scutil <<S
d.init
d.add ServerAddresses * 10.77.0.53
set State:/Network/Service/myntra-try/DNS
S
sleep 2; scutil <<< 'show State:/Network/Global/DNS'
step remove; sudo scutil <<< 'remove State:/Network/Service/myntra-try/IPv4'; sudo scutil <<< 'remove State:/Network/Service/myntra-try/DNS'; sleep 3; route -n get default | grep -E 'gateway|interface'
cat > utun.py <<'P'
import socket, subprocess, sys, time
unit = int(sys.argv[1])
s = socket.socket(32, socket.SOCK_DGRAM, 2)
s.connect(("com.apple.net.utun_control", unit + 1))
name = s.getsockopt(2, 2, 20).split(b"\0")[0].decode()
print("made", name, flush=True)
subprocess.check_call(["ifconfig", name, "10.66.0.1", "10.66.0.2", "netmask", "255.255.255.252", "up"])
time.sleep(float(sys.argv[2]))
for net in ["0.0.0.0/1", "128.0.0.0/1"]:
    subprocess.check_call(["route", "-n", "add", "-net", net, "-interface", name])
print("routed", flush=True)
time.sleep(float(sys.argv[3]))
P
step other vpn with routes 0.1s later; sudo python3 utun.py 9 0.1 3; step gone; sleep 3
step other vpn with routes 0.8s later; sudo python3 utun.py 9 0.8 3; step gone; sleep 3
step own vpn; sudo python3 utun.py 88 0.1 3; step gone; sleep 3
step containers; for i in $(seq 20 69); do sudo ifconfig feth$i create; done; for i in $(seq 20 69); do sudo ifconfig feth$i destroy; done; step done; sleep 2
step configd; sudo killall configd; sleep 5
step change after; sudo ifconfig feth0 10.77.0.2/24 up; sudo scutil <<S
d.init
d.add Addresses * 10.77.0.2
d.add InterfaceName feth0
d.add Router 10.77.0.1
d.add OverridePrimary # 1
set State:/Network/Service/myntra-try/IPv4
S
sleep 3; route -n get default | grep -E 'gateway|interface'
sudo scutil <<< 'remove State:/Network/Service/myntra-try/IPv4'; sleep 3
step service off; service=$(networksetup -listnetworkserviceorder | grep -B1 "$(route -n get default | awk '/interface/{print $2}')" | head -1 | sed 's/^([0-9]*) //'); echo "$service"
sudo networksetup -setnetworkserviceenabled "$service" off; sleep 2; sudo networksetup -setnetworkserviceenabled "$service" on; sleep 8
step new service; sudo networksetup -createnetworkservice try "$(networksetup -listallhardwareports | awk -F': ' '/Hardware Port/{print $2; exit}')"; sleep 2; sudo networksetup -removenetworkservice try
step end
wait
