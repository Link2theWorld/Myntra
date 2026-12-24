#!/bin/sh
# Opens the network again whatever the exam left behind. Nothing here may stop
# at an error: each line undoes something that may not be there.
helper='/Library/Application Support/Myntra Concord/MyntraConcordHelper'
sudo pkill -9 -f 'MacOS/Myntra Concord'
sudo pkill -CONT -x MyntraConcordHel
sudo pkill -9 -x concord
sudo pkill -TERM -x tcpdump
sudo "$helper" --strict-off
sudo "$helper" --release-kill-switch
sudo "$helper" uninstall
sudo route -n delete -inet6 2001:db8:e2e::/48
sudo route -n delete -inet6 default
exit 0
