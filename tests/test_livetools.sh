#!/usr/bin/env bash
# tests/test_livetools.sh — brakujące narzędzia live ISO i menedżery pakietów
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs constants logging utils dialog livetools
DRY_RUN=0
ATRAPY="${T:?}/atrapy"

# _atrapa <nazwa> <treść> — program na PATH testu
_atrapa() { mkdir -p "${ATRAPY}"; printf '#!/bin/sh\n%s\n' "$2" > "${ATRAPY}/$1"; chmod +x "${ATRAPY}/$1"; }

# _z <menedżer> <narzędzia...> — polecenia, które by poszły; menedżer jest atrapą
_z() {
    local m="$1"; shift
    _atrapa "${m}" "echo \"${m} \$*\" >> '${T}/polecenia'"
    : > "${T}/polecenia"
    # Na maszynie z testem jest jakiś prawdziwy menedżer; widoczna ma być tylko atrapa
    ( command() {
          if [[ "$1" == "-v" && " xbps-install apt-get dnf pacman zypper apk " == *" $2 "* ]]; then [[ "$2" == "${m}" ]]
          else builtin command "$@"; fi; }
      PATH="${ATRAPY}:${PATH}"
      install_live_tools "$(printf '%s\n' "$@")" ) >/dev/null 2>&1 || echo "kod $?" >> "${T}/polecenia"
    paste -sd'|' "${T}/polecenia"
}

echo "=== Nazwy pakietów w każdej rodzinie ==="
assert_eq "Void: najpierw sam xbps, inaczej odmawia" "xbps-install -Syu xbps|xbps-install -Sy curl xz gnupg btrfs-progs" "$(_z xbps-install curl xz gpg mkfs.btrfs btrfs)"
assert_eq "Debian" "apt-get update|apt-get install -y --no-install-recommends xz-utils gnupg fdisk cryptsetup-bin mount" "$(_z apt-get xz gpg sfdisk cryptsetup swapon)"
assert_eq "Fedora" "dnf install -y gnupg2 xz" "$(_z dnf gpg xz)"
assert_eq "Arch" "pacman -Sy --noconfirm --needed gnupg dosfstools" "$(_z pacman gpg mkfs.vfat)"
assert_eq "openSUSE" "zypper --non-interactive install --no-recommends gpg2 btrfsprogs ncurses-utils" "$(_z zypper gpg btrfs tput)"
assert_eq "Alpine: osobny pakiet na narzędzie" "apk add sfdisk lsblk util-linux-misc tar" "$(_z apk sfdisk lsblk mkswap tar)"
assert_eq "nieznane live ISO: nic nie robi, kod 1" "kod 1" "$(_z inny curl)"

echo "=== Każde sprawdzane narzędzie ma pakiet ==="
mkdir -p "${T}/pusto"
all=$(for fs in btrfs ext4 xfs; do FILESYSTEM=${fs} SWAP_TYPE=partition LUKS_ENABLED=yes PATH="${T}/pusto" missing_live_tools; done)
assert_contains "lista braków na pustym PATH ma gpg" "gpg" "${all}"
for m in xbps-install apt-get dnf pacman zypper apk; do
    bez=""
    while IFS= read -r t; do _live_package_for "${m}" "${t}" >/dev/null || bez+=" ${t}"; done <<< "${all}"
    assert_eq "${m}: żadne narzędzie bez pakietu" "" "${bez}"
done

echo "=== tar musi być GNU ==="
assert_eq "GNU tar wystarcza" "" "$(missing_live_tools | grep -x tar || true)"
_atrapa tar 'echo "tar (busybox) 1.37"'
assert_eq "tar z busybox to brak" "tar" "$(PATH="${ATRAPY}:${PATH}"; hash -r; missing_live_tools | grep -x tar || true)"

echo "=== Pytanie ==="
NON_INTERACTIVE=0
dialog_yesno() { echo "$2" > "${T}/pytanie"; return 1; }
assert_eq "odpowiedź nie: nic nie instaluje" "kod 1" "$(_z xbps-install curl xz)"
assert_contains "pytanie wymienia braki i pakiety" "curl xz" "$(cat "${T}/pytanie")"
dialog_yesno() { return 0; }
assert_contains "odpowiedź tak: instaluje" "xbps-install -Sy curl xz" "$(_z xbps-install curl xz)"
NON_INTERACTIVE=1

echo "=== Sieć bez curl i bez ICMP ==="
_atrapa curl 'exit 1'; _atrapa ping 'exit 1'
_atrapa timeout "echo \"\$*\" > '${T}/polaczenie'; exit \"\${WYNIK}\""
# Live ISO z pulpitem usypia bezczynny laptop w środku instalacji
out=$( mkdir -p "${T}/czuwa"; printf '#!/bin/sh\necho "$*" > "%s/czuwa/prosba"\nwhile [ "${1#--}" != "$1" ]; do shift; done\necho $$ > "%s/czuwa/pid"; exec "$@"\n' "${T}" "${T}" > "${T}/czuwa/systemd-inhibit"; chmod +x "${T}/czuwa/systemd-inhibit"
       PATH="${T}/czuwa:${PATH}" DRY_RUN=0 bash -c 'for m in constants logging utils; do source "${LIB_DIR}/${m}.sh"; done; stay_awake; sleep 0.5' >/dev/null 2>&1
       cat "${T}/czuwa/prosba"; for _ in {1..30}; do kill -0 "$(cat "${T}/czuwa/pid")" 2>/dev/null || break; sleep 0.1; done
       if kill -0 "$(cat "${T}/czuwa/pid")" 2>/dev/null; then echo ZOSTAŁA; else echo skończona; fi )
assert_contains "w trakcie instalacji komputer nie zaśnie" "--mode=block --what=sleep:idle:handle-lid-switch" "${out}"
assert_contains "…a prośba kończy się razem z instalatorem" "skończona" "${out}"
_siec() { ( export WYNIK="$1" PATH="${ATRAPY}:${PATH}"; hash -r; has_network ) && echo tak || echo nie; }
assert_eq "samo połączenie z serwerem wystarcza" "tak" "$(_siec 0)"
assert_contains "…z serwerem pakietów" "mirrors.slackware.com" "$(cat "${T}/polaczenie")"
assert_eq "bez połączenia: nie ma sieci" "nie" "$(_siec 1)"

echo "=== Okno bez terminala nie przerywa instalacji ==="
rc=0; DIALOG_CMD=gum setsid bash -c 'set -Eeuo pipefail; for m in constants logging utils dialog; do source "${LIB_DIR}/${m}.sh"; done
    DIALOG_CMD=gum; dialog_infobox tytul tekst; echo dalej' > "${T}/okno" 2>&1 < /dev/null || rc=$?
assert_eq "dialog_infobox bez /dev/tty" "0 dalej" "${rc} $(tail -1 "${T}/okno")"

finish
