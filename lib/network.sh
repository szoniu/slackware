#!/usr/bin/env bash
# network.sh — Network settings carried over to the installed system
source "${LIB_DIR}/protection.sh"

# install_staged_wifi_profile — Carry the Wi-Fi network used during install
# over to the installed system. The keyfile is written by tui/wifi_config.sh
# and copied into the chroot with the installer; it holds only the derived
# PSK, never the typed passphrase.
install_staged_wifi_profile() {
    local staged="${WIFI_PROFILE_STAGE:-/tmp/slackware-installer-wifi.nmconnection}"
    [[ -f "${staged}" ]] || return 0

    mkdir -p /etc/NetworkManager/system-connections
    if install -m 600 "${staged}" /etc/NetworkManager/system-connections/ 2>/dev/null; then
        einfo "Wi-Fi profile installed for NetworkManager (first boot comes up online)"
    else
        ewarn "Could not install the staged Wi-Fi profile"
    fi
    rm -f "${staged}"    # it holds the network key, also when it was of no use
}
