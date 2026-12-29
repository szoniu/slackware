#!/usr/bin/env bash
# tests/e2e/wifi-w-gosciu.sh — punkt dostępowy w tej samej maszynie (live ISO Fedory, jako root)
#
#   wifi-w-gosciu.sh start [mieszana]
#                             dwa wirtualne nadajniki (mac80211_hwsim): jeden jest kartą
#                             maszyny, drugi punktem dostępowym w osobnej przestrzeni sieci,
#                             z WPA2, DHCP i wyjściem do internetu. Kabel traci trasę do
#                             świata, zostaje na nim tylko SSH z gospodarza.
#                             "mieszana": WPA2 i WPA3 naraz, jak w nowszych routerach
#   wifi-w-gosciu.sh stan     do czego podłączona jest karta i którędy idzie ruch
set -euo pipefail
NAZWA='Sieć "u Jana" 5'      # spacja, cudzysłów i litera spoza ASCII
HASLO='tajne haslo;5$G'

start() {
    local klucze="WPA-PSK" pmf=0
    if [[ "${1:-}" == mieszana ]]; then klucze="WPA-PSK SAE" pmf=1; fi
    dnf install -y -q "kernel-modules-internal-$(uname -r)" hostapd dnsmasq iw util-linux-script > /tmp/dnf.log 2>&1 || { tail -5 /tmp/dnf.log; exit 1; }
    modprobe mac80211_hwsim radios=2; sleep 2
    local kable fala
    kable=$(ip -o -4 route show default | awk '{ print $5; exit }')
    # Ostatni nadajnik idzie do punktu dostępowego
    fala=$(iw dev | awk '/^phy/ { p = $1 } /Interface/ { print p, $2 }' | sed 's/#//' | sort | tail -1)
    nmcli device set "${fala#* }" managed no; ip netns add punkt; ip netns exec punkt ip link set lo up
    iw phy "${fala% *}" set netns name punkt
    ip link add do-punktu type veth peer name wan; ip link set wan netns punkt
    nmcli device set do-punktu managed no || true
    ip addr add 10.77.0.1/24 dev do-punktu; ip link set do-punktu up
    ip netns exec punkt sh -c "ip addr add 10.77.0.2/24 dev wan; ip link set wan up; ip route add default via 10.77.0.1
        ip addr add 192.168.77.1/24 dev ${fala#* }; sysctl -qw net.ipv4.ip_forward=1
        nft add table ip n; nft 'add chain ip n p { type nat hook postrouting priority 100; }'; nft add rule ip n p oifname wan masquerade"
    printf 'interface=%s\nssid2="%s"\nutf8_ssid=1\nhw_mode=g\nchannel=6\nwpa=2\nwpa_key_mgmt=%s\nieee80211w=%s\nrsn_pairwise=CCMP\nwpa_passphrase=%s\n' "${fala#* }" "${NAZWA}" "${klucze}" "${pmf}" "${HASLO}" > /tmp/hostapd.conf
    ip netns exec punkt hostapd -B /tmp/hostapd.conf > /tmp/hostapd.log 2>&1 || { tail -5 /tmp/hostapd.log; exit 1; }
    ip netns exec punkt dnsmasq --no-resolv --server=1.1.1.1 --interface="${fala#* }" --bind-interfaces --dhcp-range=192.168.77.50,192.168.77.99,1h \
        --pid-file=/run/dnsmasq-punkt.pid --log-facility=/tmp/dnsmasq.log
    # Ruch punktu wychodzi kablem, a własny ruch maszyny już nie
    sysctl -qw net.ipv4.ip_forward=1; systemctl stop firewalld 2>/dev/null || true
    nft add table ip n; nft 'add chain ip n p { type nat hook postrouting priority 100; }'; nft add rule ip n p oifname "${kable}" masquerade
    nmcli device set "${kable}" managed no
    ip route add default via 10.0.2.2 dev "${kable}" table 100; ip rule add iif do-punktu lookup 100
    ip route del default dev "${kable}" || true; : > /etc/resolv.conf
    curl -s -o /dev/null --max-time 5 https://mirrors.slackware.com/ && { echo "ŹLE: maszyna ma internet także kablem"; exit 1; }
    echo "punkt dostępowy działa, maszyna nie ma sieci"
}
stan() {
    local karta; karta=$(iw dev | awk '/Interface/ { print $2; exit }')
    iw dev "${karta}" link | grep -E 'Connected|SSID' || echo "niepołączona"
    echo "zabezpieczenie: $(wpa_cli -i "${karta}" status 2>/dev/null | sed -n 's/^key_mgmt=//p')"
    ip -o -4 route show default
    curl -s -o /dev/null --max-time 10 -w 'serwer pakietów: %{http_code} z adresu %{local_ip}\n' https://mirrors.slackware.com/ || echo "serwer pakietów: brak"
}
"$@"
