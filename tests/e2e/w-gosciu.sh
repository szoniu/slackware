#!/usr/bin/env bash
# tests/e2e/w-gosciu.sh — ta część instalacja.sh, która działa w maszynie, na live ISO
#
#   uruchom <plik z hasłem> [argumenty]   install.sh bez obsługi, wynik w /root/wynik.log
#   tajemnice                             po instalacji: gdzie zostało hasło i klucz LUKS
#   klucz_ssh                             klucz, sshd i certyfikat dla zimnego startu
#   postep                                ile pakietów ma przerwana instalacja
#   odetnij <faza> <przed|w|po> <sekundy> hak, który w tej fazie startuje maszynę od nowa bez zapisu (fazy.sh)
#
# Hasło LUKS leży w /root/.haslo. Istnieje tylko w maszynie testowej.
set -uo pipefail
HASLO=/root/.haslo
CZESC=/dev/sda2

# cel <opcje> — zamontuj zainstalowany system w /mnt, otwierając kontener, gdy jest
cel() {
    local p="${CZESC}"
    if [[ "$(blkid -s TYPE -o value "${p}")" == crypto_LUKS ]]; then
        cryptsetup open --key-file "${HASLO}" "${p}" proba || exit 1
        p=/dev/mapper/proba
    fi
    mount -o "$1" "${p}" /mnt || exit 1
}
bez_celu() {
    cd / || exit 1
    umount /mnt
    if [[ -b /dev/mapper/proba ]]; then cryptsetup close proba; fi
}

uruchom() {
    local haslo="$1"; shift
    cd /root || exit 1
    rm -f wynik.log przeciek.log
    # Strażnik: czy hasło pojawia się w argumentach któregokolwiek procesu
    ( while ! grep -qs '^KOD ' wynik.log; do
          if cat /proc/[0-9]*/cmdline 2>/dev/null | tr '\0' ' ' | grep -aF -f "${HASLO}" >/dev/null; then echo przeciek >> przeciek.log; fi
          sleep 0.2
      done ) &
    # Certyfikat serwera testowego przez zmienną curla; instalator o nim nie wie.
    # Drzewo jest zamrożone, stąd duży dopuszczalny wiek listy.
    local kod=0 od=${SECONDS}
    CURL_CA_BUNDLE=/root/serwer.crt PKG_MAX_AGE_DAYS=3650 \
        bash slackware/install.sh "$@" --non-interactive --passphrase-stdin < "${haslo}" > wynik.log 2>&1 || kod=$?
    printf 'CZAS %d min %d s\nKOD %d\n' $(( (SECONDS - od) / 60 )) $(( (SECONDS - od) % 60 )) "${kod}" >> wynik.log
}

tajemnice() {
    local zle=0 p k=/mnt/@/boot/luks-keyfile wzory=/root/.wzory haslo
    # Także w postaci, w jakiej hasło zapisałby config_save (@Q) i try (%q)
    haslo=$(cat "${HASLO}")
    ( umask 077; { printf '%s\n' "${haslo}"; p="${haslo@Q}"; printf '%s\n' "${p:1:-1}"; printf '%q\n' "${haslo}"; } | sort -u > "${wzory}" )
    _zle() { echo "ŹLE: $*"; zle=1; }
    if [[ -s /root/przeciek.log ]]; then _zle "hasło w argumentach procesu"; fi
    if [[ -b /dev/mapper/cryptroot ]]; then _zle "instalator nie zamknął kontenera"; fi
    # /run/overlayfs to te same pliki live ISO drugi raz, razem z /root/.haslo i testami
    p=$(grep -rlaF --exclude-dir=overlayfs -f "${wzory}" /tmp /var/tmp /var/log /run /root/wynik.log 2>/dev/null)
    if [[ -n "${p}" ]]; then _zle "hasło na live ISO: ${p}"; fi
    cel ro
    p=$(grep -rlaF -f "${wzory}" /mnt/@/{etc,var,root,tmp,boot,home} /mnt/@var-log /mnt/@home 2>/dev/null)
    if [[ -n "${p}" ]]; then _zle "hasło w zainstalowanym systemie: ${p}"; fi
    if [[ ! -s "${k}" ]]; then _zle "brak klucza"; fi
    # Subwolumeny btrfs to dla find osobne urządzenia, więc /mnt bez -xdev. Sam klucz ma
    # się znaleźć: bez tego pusty wynik mógłby znaczyć, że szukanie nie działa.
    p=$( { find /tmp /var/tmp /run /root -xdev -type f -size 4096c -exec cmp -s {} "${k}" \; -print
           find /mnt -type f -size 4096c -exec cmp -s {} "${k}" \; -print; } 2>/dev/null | paste -sd' ' -)
    if [[ "${p}" != "${k}" ]]; then _zle "klucz powinien być tylko w ${k}, a jest w: ${p:-nigdzie}"; fi
    bez_celu
    if [[ ${zle} -eq 0 ]]; then echo "hasło i klucz: tylko tam, gdzie mają być"; fi
    return "${zle}"
}

klucz_ssh() {
    cel subvol=@
    if [[ -x /mnt/etc/rc.d/rc.sshd ]]; then bez_celu; echo "instalator zostawił włączone sshd" >&2; exit 1; fi
    mkdir -p /mnt/root/.ssh; chmod 700 /mnt/root/.ssh
    cat /root/.ssh/authorized_keys > /mnt/root/.ssh/authorized_keys
    chmod 755 /mnt/etc/rc.d/rc.sshd
    mkdir -p /mnt/usr/local/share/ca-certificates
    cp /root/serwer.crt /mnt/usr/local/share/ca-certificates/
    sync; bez_celu
}

postep() {
    cel ro,subvol=@
    ( cd /mnt/var/lib/slackware-installer/packages && ls -d started index files; cat installed 2>/dev/null | wc -l )
    bez_celu
}

# Hak idzie razem z instalatorem do chroota, więc działa też w fazach wewnętrznych
odetnij() {
    local hak="/root/slackware/hooks/before_$1.sh"
    if [[ "$2" == po ]]; then hak="/root/slackware/hooks/after_$1.sh"; fi
    if [[ "$2" == w ]]; then
        printf '#!/bin/sh\n( sleep %s; echo b > /proc/sysrq-trigger ) > /dev/null 2>&1 < /dev/null &\n' "$3" > "${hak}"
    else
        printf '#!/bin/sh\necho b > /proc/sysrq-trigger\nsleep 60\n' > "${hak}"
    fi
    chmod 755 "${hak}"
}

"$@"
