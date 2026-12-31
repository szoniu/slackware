#!/usr/bin/env bash
# tests/e2e/pendrive.sh — czy firmware prawdziwego komputera da GRUB-owi pamięć na otwarcie dysku
#
#   pendrive.sh obraz <plik.img> [grub-….txz]   zbuduj obraz pendrive'a; bez podanego pakietu bierze
#                                               GRUB-a z serwera Slackware (MIRROR_URL). Podpis sprawdza zawsze
#   pendrive.sh proba <plik.img>                obraz w maszynie: dobre i złe hasło, wariant ratunkowy
#                                               oraz za mało pamięci, przy której próba ma pokazać FAIL
#
# Obraz jest zwykłym plikiem: skrypt nie potrzebuje roota i nie zapisuje na żadnym urządzeniu.
# Nagranie i odczytanie wyniku: docs/luks.md, „Próba na prawdziwym komputerze”.
# Potrzebne: cryptsetup, sfdisk, mkfs.vfat, mtools, gpg, tar i xz, a bez podanego pakietu także curl.
#
# To ma być ten sam GRUB, co po instalacji, więc nic nie jest tu powtórzone: moduły są z
# data/system/grub-install-slackware.sh, a parametry kontenera z lib/disk.sh. Hasło pada też
# w tej samej chwili, zanim GRUB wczyta menu. Na dysk komputera próba niczego nie pisze.
set -Eeuo pipefail
shopt -s inherit_errexit
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "${HERE}/../.." && pwd)"
VM_DIR="${VM_DIR:-${HOME}/vm/slackware}"
HASLO="slackware"      # widać je na ekranie próby; kontenery są puste
die() { echo "pendrive.sh: $*" >&2; exit 1; }

ESP_MIB=64 LUKS_MIB=24
t=""      # katalog tymczasowy; sprząta go pułapka wyjścia

# pakiet <katalog> — najnowszy podpisany pakiet GRUB-a z serwera; wypisuje ścieżkę
pakiet() {
    local suma sciezka
    # Obie funkcje piszą na ekran, a stąd ma wyjść tylko ścieżka
    { _pkg_resolve_mirror && _pkg_refresh_index "$1/index" && _pkg_check_age "$1/index"; } >&2 || die "nie ma listy pakietów"
    read -r suma _ sciezka _ < <(awk '$4 == "grub"' "$1/index/list") || die "na liście nie ma GRUB-a"
    _pkg_curl -o "$1/${sciezka##*/}" "${PKG_MIRROR}/${SLACKWARE_TREE}/slackware64/${sciezka}"
    _pkg_curl -o "$1/${sciezka##*/}.asc" "${PKG_MIRROR}/${SLACKWARE_TREE}/slackware64/${sciezka}.asc"
    [[ "$(md5sum < "$1/${sciezka##*/}")" == "${suma} "* ]] || die "zła suma pakietu ${sciezka}"
    echo "$1/${sciezka##*/}"
}

# kontener <plik> <wariant> — parametry jak w instalatorze; wypisuje UUID bez kresek
kontener() {
    local -a LUKS_FORMAT_ARGS=()
    truncate -s "${LUKS_MIB}M" "$1"
    LUKS_VARIANT="$2" _luks_format_args
    printf '%s' "${HASLO}" | cryptsetup luksFormat --batch-mode "${LUKS_FORMAT_ARGS[@]}" --key-file - "$1"
    cryptsetup luksUUID "$1" | tr -d '-'
}

# menu <uuid argon2id> <uuid pbkdf2> <pakiet>
#
# Liczy się tylko próba sprzed menu, bo zainstalowany system innej nie ma. Druga podaje hasło sama
# i mówi, czy pierwszą mogła zepsuć literówka: GRUB 2.16 przy braku pamięci pisze "Invalid
# passphrase", tak samo jak przy złym haśle (31.12.2026, maszyna z 256 MB).
menu() {
    cat <<K
insmod probe
# "ls (crypto0)" daje "tak" także wtedy, gdy takiego urządzenia nie ma
if probe --set=jest --driver (crypto0); then
    echo
    echo "=================================================================="
    echo " PASS: GRUB opened the container (Argon2id, 256 MiB)."
    echo " This firmware gives GRUB the memory the installed system needs."
    echo "=================================================================="
elif cryptomount -u $1 -p ${HASLO}; then
    echo
    echo "=================================================================="
    echo " NOT PROVEN: the first try failed, a second one worked."
    echo " Only the first counts, the installed system has no other."
    echo " Restart and type the passphrase again (US keyboard)."
    echo "=================================================================="
else
    echo
    echo "=================================================================="
    echo " FAIL: the container does not open, and the passphrase was right:"
    echo " the last try did not need typing. This firmware most likely gives"
    echo " GRUB too little memory; GRUB only says 'Invalid passphrase'."
    echo " Now try the rescue variant in the menu."
    echo "=================================================================="
fi
echo " $3"
echo
echo "Take a photo of the screen, then press Enter for the menu."
insmod read
read dalej
set timeout=-1
menuentry "Rescue variant: PBKDF2, needs almost no memory" {
    if cryptomount -u $2 -p ${HASLO}; then echo "RESCUE PASS: the PBKDF2 container opened."
    else echo "RESCUE FAIL: the PBKDF2 container did not open."; fi
    echo "Press Enter for the menu."
    read dalej
}
menuentry "Memory map of this firmware" {
    insmod lsmmap
    set pager=1
    lsmmap
    set pager=0
    echo "Press Enter for the menu."
    read dalej
}
menuentry "Restart" { reboot }
menuentry "Power off" { halt }
K
}

obraz() {
    local cel="${1:?plik obrazu}" paczka="${2:-}" p modul moduly="" argon pbkdf esp g
    [[ ! -e "${cel}" && ! -L "${cel}" ]] || die "${cel} już istnieje; ten skrypt niczego nie nadpisuje"
    for p in cryptsetup sfdisk mkfs.vfat mcopy gpg tar xz; do command -v "${p}" >/dev/null || die "brak programu ${p}"; done
    [[ -n "${paczka}" ]] || command -v curl >/dev/null || die "brak programu curl"
    t=$(mktemp -d "${TMPDIR:-/tmp}/pendrive.XXXXXX")
    export _SLACKWARE_INSTALLER=1 SCRIPT_DIR="${REPO}" LIB_DIR="${REPO}/lib" DATA_DIR="${REPO}/data" TUI_DIR="${REPO}/tui" \
        LOG_FILE="${t}/log" MOUNTPOINT="${t}/mnt" CONFIG_FILE="${t}/k" CHECKPOINT_DIR="${t}/c" NON_INTERACTIVE=1 DRY_RUN=0 PACKAGE_SET=minimal
    for p in constants logging utils config disk pkg; do source "${LIB_DIR}/${p}.sh"; done
    trap 'pkg_cleanup; rm -rf "${t}"' EXIT; trap 'exit 130' INT TERM

    # Przed podpowłoką: katalog z kluczem założony w niej nikt by nie posprzątał
    _pkg_keyring
    [[ -n "${paczka}" ]] || paczka=$(pakiet "${t}")
    _pkg_signed "${paczka}" >/dev/null || die "pakiet ${paczka} nie ma dobrego podpisu Slackware (obok potrzebny plik .asc)"
    mkdir "${t}/grub"; tar -C "${t}/grub" -xJf "${paczka}" usr/bin/grub-mkimage usr/lib64/grub/x86_64-efi
    g="${t}/grub/usr/lib64/grub/x86_64-efi"

    argon=$(kontener "${t}/argon" luks2-argon2id); pbkdf=$(kontener "${t}/pbkdf" luks2-pbkdf2)
    esp=$(od -An -N4 -tx4 /dev/urandom | tr -d ' ')
    # Tak samo ułożony początek pisze grub-install: hasło, szukanie menu i dopiero potem reszta GRUB-a
    cat > "${t}/poczatek.cfg" <<K
echo "GRUB memory test for the Slackware installer. Nothing is written to any disk."
echo "Passphrase: ${HASLO}   (US keyboard; count the seconds from Enter to the answer)"
set cryptodisk_passphrase_tries=1
cryptomount -u ${argon}
search.fs_uuid ${esp:0:4}-${esp:4} root
set prefix=(\$root)/boot/grub
K
    for modul in $(sed -n '/^MODULES="/,/"$/p' "${DATA_DIR}/system/grub-install-slackware.sh" | sed 's/^MODULES=//' | tr -d '"'); do
        if [[ -f "${g}/${modul}.mod" ]]; then moduly+=" ${modul}"; fi
    done
    [[ " ${moduly} " == *" argon2 "* && " ${moduly} " == *" luks2 "* ]] || die "w liście modułów nie ma argon2 albo luks2"
    # shellcheck disable=SC2086  # lista modułów
    "${t}/grub/usr/bin/grub-mkimage" -O x86_64-efi -d "${g}" -c "${t}/poczatek.cfg" -p /boot/grub -o "${t}/BOOTX64.EFI" ${moduly}
    menu "${argon}" "${pbkdf}" "$(basename "${paczka}" .txz)" > "${t}/grub.cfg"

    truncate -s "${ESP_MIB}M" "${t}/esp"; mkfs.vfat -F 32 -s 1 -i "${esp}" -n GRUBTEST "${t}/esp" > "${t}/vfat.log"
    export MTOOLS_SKIP_CHECK=1
    mmd -i "${t}/esp" ::/EFI ::/EFI/BOOT ::/boot ::/boot/grub ::/boot/grub/x86_64-efi
    mcopy -i "${t}/esp" "${t}/BOOTX64.EFI" ::/EFI/BOOT/
    mcopy -i "${t}/esp" "${t}/grub.cfg" ::/boot/grub/
    # Tylko to, czego próba potrzebuje ponad GRUB-a z instalacji
    mcopy -i "${t}/esp" "${g}"/{probe,read,lsmmap,mmap}.mod "${g}/moddep.lst" "${g}/command.lst" ::/boot/grub/x86_64-efi/

    truncate -s "$(( ESP_MIB + 2 * LUKS_MIB + 2 ))M" "${t}/calosc"
    printf 'label: gpt\nstart=1MiB, size=%dMiB, type=U, name=GRUBTEST\nsize=%dMiB, type=L, name=argon2id\nsize=%dMiB, type=L, name=pbkdf2\n' \
        "${ESP_MIB}" "${LUKS_MIB}" "${LUKS_MIB}" | sfdisk --quiet "${t}/calosc"
    dd if="${t}/esp" of="${t}/calosc" bs=1M seek=1 conv=notrunc status=none
    dd if="${t}/argon" of="${t}/calosc" bs=1M seek=$(( 1 + ESP_MIB )) conv=notrunc status=none
    dd if="${t}/pbkdf" of="${t}/calosc" bs=1M seek=$(( 1 + ESP_MIB + LUKS_MIB )) conv=notrunc status=none
    mv -n "${t}/calosc" "${cel}"; [[ ! -e "${t}/calosc" ]] || die "${cel} pojawił się w międzyczasie"
    echo "obraz: ${cel} ($(du -h --apparent-size "${cel}" | cut -f1)), $(basename "${paczka}" .txz), hasło: ${HASLO}"
}

vm()   { bash "${HERE}/vm.sh" "$@"; }
# czekaj <sekundy> <wzorzec> — na konsoli szeregowej maszyny widać to samo co na ekranie
czekaj() {
    local koniec=$(( SECONDS + $1 ))
    while [[ ${SECONDS} -lt ${koniec} ]]; do if grep -aE "$2" "${VM_DIR}/serial.log" >/dev/null 2>&1; then return 0; fi; sleep 0.3; done
    return 1
}
widac() { if czekaj "$2" "$3"; then echo "  OK   $1"; else vm shot "${VM_DIR}/pendrive-blad.png" >/dev/null || true; die "nie widać: $1 (zrzut: pendrive-blad.png)"; fi; }
haslo() { widac "pytanie o hasło" 60 'Enter passphrase'; vm qmp type "$1"; sleep 1; vm qmp key ret; }
od_nowa() { vm stop >/dev/null; rm -f "${VM_DIR}/pendrive.vars.fd"; vm disk pendrive >/dev/null 2>&1; }

proba() {
    local plik="${1:?plik obrazu}"
    vm stop >/dev/null; trap 'vm stop >/dev/null' EXIT
    # Prawdziwy pendrive jest większy niż obraz, więc zapasowa tablica GPT nie leży na jego końcu
    vm z_obrazu "${plik}" pendrive 4
    echo "== Dobre hasło"; od_nowa; haslo "${HASLO}"; widac "PASS" 60 'PASS: GRUB opened'
    vm shot "${VM_DIR}/pendrive-pass.png" >/dev/null
    vm qmp key ret; widac "menu" 20 'Memory map of this firmware'; vm shot "${VM_DIR}/pendrive-menu.png" >/dev/null
    vm qmp key ret; widac "PBKDF2 też się otwiera" 60 'RESCUE PASS'
    # Kropka: w napisach próby po tych słowach stoi apostrof
    echo "== Złe hasło"; od_nowa; haslo zle-haslo; widac "złe hasło odrzucone" 60 'Invalid passphrase\.'
    widac "PASS nie pada, choć druga próba się udała" 60 'NOT PROVEN'
    if grep -a 'PASS: GRUB' "${VM_DIR}/serial.log" >/dev/null; then die "PASS mimo nieudanej pierwszej próby"; fi
    echo "== Za mało pamięci (${MALO:=256M})"; GUEST_MEM="${MALO}" od_nowa; haslo "${HASLO}"
    widac "GRUB zwala to na hasło" 60 'Invalid passphrase\.'; widac "FAIL" 60 'FAIL: the container does not open'
    vm shot "${VM_DIR}/pendrive-fail.png" >/dev/null
    vm qmp key ret; widac "menu" 20 'Memory map of this firmware'
    vm qmp key ret; widac "wariant ratunkowy działa właśnie wtedy" 60 'RESCUE PASS'
    echo "== Ten sam obraz, 512 MB: zmienia się tylko pamięć"; GUEST_MEM=512M od_nowa; haslo "${HASLO}"; widac "PASS" 60 'PASS: GRUB opened'
    vm stop >/dev/null; rm -f "${VM_DIR}/pendrive".{qcow2,vars.fd}; echo "PENDRIVE OK"
}

cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "${cmd}" in
    obraz|proba) "${cmd}" "$@" ;;
    *) sed -n '2,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
