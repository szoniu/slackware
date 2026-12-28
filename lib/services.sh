#!/usr/bin/env bash
# services.sh — What starts at boot
#
# Slackware has no service manager: rc.S and rc.M run every script in
# /etc/rc.d that is executable. The packages set the bit themselves; most of
# what a system needs is on, NetworkManager is not.
#
# Everything not listed here stays as the distribution ships it, sshd included
# (on; root cannot log in with a password there).
source "${LIB_DIR}/protection.sh"

readonly -a SERVICES_REQUIRED=(rc.syslog rc.messagebus rc.elogind rc.networkmanager)
readonly -a SERVICES_OPTIONAL=(rc.acpid rc.crond rc.font)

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
}
