#!/usr/bin/env bash
# services.sh — What starts at boot
#
# Slackware has no service manager: rc.S and rc.M run every script in
# /etc/rc.d that is executable. The packages set the bit themselves; most of
# what a system needs is on, NetworkManager is not.
#
# sshd is switched off, against the default of the distribution (decision of
# 28.12.2026): a laptop would take connections on any network, and the first user
# can log in with a password and has sudo. "chmod +x /etc/rc.d/rc.sshd" turns it
# on, and an upgrade of openssh keeps the bit. Everything else stays as shipped; what
# of that answers on the network is in docs/pulpit.md.
source "${LIB_DIR}/protection.sh"

readonly -a SERVICES_REQUIRED=(rc.syslog rc.messagebus rc.elogind rc.networkmanager)
readonly -a SERVICES_OPTIONAL=(rc.acpid rc.bluetooth rc.crond rc.font)
readonly -a SERVICES_OFF=(rc.sshd)

# services_enable — Phase
services_enable() {
    local dir="${SYS_ROOT:-}/etc/rc.d" name
    for name in "${SERVICES_REQUIRED[@]}" "${SERVICES_OPTIONAL[@]}"; do
        if [[ -f "${dir}/${name}" ]]; then
            chmod 755 "${dir}/${name}"
            einfo "Service on: ${name}"
        elif [[ " ${SERVICES_REQUIRED[*]} " == *" ${name} "* ]]; then
            record_problem "Service ${name} is not installed - it will not start"
        fi
    done
    for name in "${SERVICES_OFF[@]}"; do
        if [[ -f "${dir}/${name}" ]]; then
            chmod 644 "${dir}/${name}"
            einfo "Service off: ${name}"
        fi
    done
    if feature_wanted desktop; then ntpd_enable; fi
}
