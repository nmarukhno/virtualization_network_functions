supervisorctl start zebra mgmtd staticd bgpd >/dev/null 2>&1 || true
sudo config interface startup Ethernet0
sudo config interface startup Ethernet4
sudo config interface ip add Ethernet0 10.${N}.1.1/24
sudo config interface ip add Ethernet4 10.${N}.0.0/31
sudo config loopback add Loopback0
sudo config interface ip add Loopback0 10.${N}.255.1/32
sudo config save -y
