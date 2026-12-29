#!/usr/bin/env bash
# clock.sh — The hardware clock, and the time from the network
#
# A computer that ran Windows keeps local time in its hardware clock, while the
# installed system reads it as UTC. Nothing on the live medium can be trusted to
# have noticed: many have no NTP client. SYS_ROOT is empty in production.
source "${LIB_DIR}/protection.sh"

# Seconds the live medium may be off and still count as right (own threshold):
# more than a slow answer of the server, far less than any time zone.
readonly CLOCK_TOLERANCE=60

# clock_offset — Seconds this clock is ahead of the package server's
# The server is one the installer talks to anyway, over verified HTTPS.
clock_offset() {
    local url there age
    url="${PKG_MIRROR:-$(slackware_mirror)}/${SLACKWARE_TREE}/CHECKSUMS.md5.asc"
    # After a redirect there are two answers; the last one is from the server itself.
    # A cache in between repeats the old Date and says in Age how old it is.
    # One attempt: without a network the end of the installation must not wait minutes.
    there=$(_pkg_curl --retry 0 --max-time 30 -o /dev/null -D - "${url}" 2>/dev/null | tr -d '\r' | awk '
        /^HTTP\// { d = ""; age = 0 }
        tolower($1) == "age:" && $2 ~ /^[0-9]+$/ { age = $2 }
        tolower($1) == "date:" { sub(/^[^:]*:[ \t]*/, ""); d = $0 }
        END { print age + 0, d }') || return 1
    age="${there%% *}" there="${there#* }"
    [[ -n "${there}" ]] || return 1
    there=$(date -u -d "${there}" +%s 2>/dev/null) || return 1
    echo $(( $(date -u +%s) - there - age ))
}

# save_hardware_clock — Write the time to the hardware clock, in UTC, if it is right
#
# Runs on the live medium, while the target still has /dev: hwclock comes from the
# installed system, Debian for one keeps its own in a package live media lack. It
# also leaves /etc/adjtime there, which is what rc.S reads from then on.
# A wrong time is left alone and reported: this installer cannot tell which of the
# two clocks is the wrong one.
save_hardware_clock() {
    local offset later=""
    [[ "${DRY_RUN:-0}" != "1" ]] || return 0
    einfo "Comparing the clock with the package server..."
    if [[ -x "${MOUNTPOINT}/etc/rc.d/rc.ntpd" ]]; then later=" The installed system takes the time from the network by itself, once it is connected."; fi
    if ! offset=$(clock_offset); then
        record_problem "The clock could not be compared with the package server - check the date after the first start.${later}"
    elif (( ${offset#-} > CLOCK_TOLERANCE )); then
        record_problem "The clock of the live system and the one of the package server differ by ${offset#-} s, so the hardware clock was left as it is - check the date after the first start.${later}"
    elif ! chroot_exec /sbin/hwclock --utc --systohc >> "${LOG_FILE}" 2>&1; then
        record_problem "The hardware clock could not be set - check the date after the first start.${later}"
    else
        einfo "Hardware clock set, in UTC (${offset} s from the package server)"
    fi
}

# ntpd_enable — Time from pool.ntp.org at every start (decision of 29.12.2026)
#
# With the full set only, the short list has no ntpd. The package comes with the
# servers commented out and the service off. What it answers to others is up to its
# own "restrict" lines, which refuse everything but the time.
#
# The computer's own clock goes out of the list of sources. ntpd may correct a large
# error only once ("-g"), and without a network it spends that on this source after
# five minutes. When the network then shows an hour of difference, it gives up:
# "Clock offset exceeds panic threshold" (29.12.2026, in the test machine). That is
# a laptop after Windows whose Wi-Fi connects at the first login.
ntpd_enable() {
    local conf="${SYS_ROOT:-}/etc/ntp.conf" rc="${SYS_ROOT:-}/etc/rc.d/rc.ntpd"
    if [[ ! -f "${conf}" || ! -f "${rc}" ]]; then
        record_problem "ntpd is not installed - the clock is not set from the network"
        return 0
    fi
    sed -i -e 's/^#[[:space:]]*\(server[[:space:]][[:space:]]*[0-9]\.pool\.ntp\.org\)/\1/' \
        -e 's/^\(server\|fudge\)\([[:space:]][[:space:]]*127\.127\.\)/#\1\2/' "${conf}"
    if ! grep -E '^server[[:space:]]+[0-9]\.pool\.ntp\.org' "${conf}" >/dev/null; then
        record_problem "No servers in /etc/ntp.conf - the clock is not set from the network"
        return 0
    fi
    chmod 755 "${rc}"
    einfo "Service on: rc.ntpd (pool.ntp.org)"
}
