#!/usr/bin/env bash
# tests/test_hibernation.sh — hibernation-setup, porzucanie obrazu w initrd, faza i ekran kreatora
#
# Prawdziwe skrypty z data/system na katalogu udającym system (${S}); zaślepione są
# tylko polecenia systemu. Wyjście lsinitrd, filefrag i linie z parse-resume.sh oraz
# init.sh przepisane z dracuta 113 i e2fsprogs 1.47.4. Całość w maszynie: tests/e2e/hibernacja.sh.
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs
source "${TUI_DIR}/swap_config.sh"
DRY_RUN=0
ATRAPY="${T:?}/atrapy"; mkdir -p "${ATRAPY}"; PATH="${ATRAPY}:${PATH}"
_atrapa() { { printf '#!/usr/bin/env bash\n: "${S:?}"\n'; cat; } > "${ATRAPY}/$1"; chmod +x "${ATRAPY}/$1"; }

UUID_BTRFS="73896da5-9513-4c18-81cb-8e58bc40e541" UUID_WYMIANY="0a1b2c3d-0000-4000-8000-000000000001"
_atrapa blkid <<ATRAPA
case "\$*" in
    "-U ${UUID_WYMIANY}") echo /dev/sda2 ;;
    "-s UUID -o value /dev/sda2") echo ${UUID_WYMIANY} ;;
    "-s UUID -o value /dev/mapper/cryptroot") echo "\${UUID_ROOTA-${UUID_BTRFS}}" ;;
    *) exit 2 ;;
esac
ATRAPA
_atrapa findmnt <<'ATRAPA'
case "$*" in
    "-nro SOURCE -T ${S}/"*) echo "${DYSK_PLIKU:-/dev/mapper/cryptroot}[/@swap]" ;;
    "-nro SOURCE -M /") cat "${S}.root" ;;
    "-nro FSTYPE -T ${S}/"*) echo "${FS:-btrfs}" ;;
esac
ATRAPA
_atrapa lsblk <<< '[[ -z "${LSBLK_PADA:-}" ]] || exit 1; case "$*" in "-nso TYPE /dev/mapper/"*) printf "crypt\npart\ndisk\n" ;; "-nso TYPE "*) printf "part\ndisk\n" ;; esac'
_atrapa btrfs <<< '[[ "$*" == "inspect-internal map-swapfile -r ${S}/swap/swapfile" ]] && echo "${OFFSET-455476}"'
_atrapa filefrag <<'ATRAPA'
printf 'Filesystem type is: ef53\nFile size of %s is 5368709120 (1310720 blocks of 4096 bytes)\n' "${*: -1}"
printf ' ext:     logical_offset:        physical_offset: length:   expected: flags:\n'
printf '   0:        0..   32767:      34816..     67583:  32768:\n   1:    32768..   65535:     100352..    133119:  32768:      67584:\n'
ATRAPA
# Jak setup.01.mkinitrd i geninitrd: po dracucie, także nieudanym, update-grub pisze menu w miejscu, potem haki
_atrapa geninitrd <<< 'echo geninitrd >> "${S}.log"; if [[ -z "${ZLY_INITRD:-}" ]]; then _z_konfiguracji; fi; if [[ -s "${S}/boot/grub/grub.cfg" ]]; then _menu "${S}/boot/grub/grub.cfg"; echo "w miejscu" >> "${S}/boot/grub/grub.cfg"; fi; if [[ -x "${S}/etc/geninitrd.d/post-install/20-hibernation.sh" ]]; then echo hak >> "${S}.log"; fi'
# Moduł resume jest w initrd, chyba że konfiguracja go wycina: tak robi dracut
_atrapa _z_konfiguracji <<'ATRAPA'
omit_dracutmodules=""; for f in "${S}"/etc/dracut.conf.d/*.conf; do [[ ! -f "$f" ]] || . "$f"; done
p="${S}.initrd/var/lib/dracut/hooks/cmdline/10-parse-resume.sh"
if [[ "${omit_dracutmodules}" == *" resume "* && -e "${p}" ]]; then mv "${p}" "${S}.parse-resume"; elif [[ "${omit_dracutmodules}" != *" resume "* && -e "${S}.parse-resume" ]]; then mv "${S}.parse-resume" "${p}"; fi
ATRAPA
_atrapa sync <<< 'echo "sync ${*##*/}" >> "${S}.sync"'
_atrapa mv <<< 'case "$*" in *grub.cfg) echo "mv ${*##*/}" >> "${S}.sync" ;; esac; exec /usr/bin/env -i PATH=/usr/bin:/bin mv "$@"'
_atrapa uname <<< 'if [[ "$*" == -r ]]; then echo "${DZIALA:-7.3.11}"; else exec /usr/bin/uname "$@"; fi'
# Od początku: prawdziwy swapon nie może dostać /swap/swapfile z tej maszyny
_atrapa swapon <<< '[[ -n "${WLACZA:-}" && "$*" == /swap/swapfile ]] && cat "${S}/proc/pelne" > "${S}/proc/swaps"'
# Menu z prawdziwego ustawienia, tak jak grub-mkconfig: pliki .cfg czyta powłoka
_atrapa grub-mkconfig <<< 'echo menu >> "${S}.log"; [[ -z "${ZLE_MENU:-}" ]] || exit 1; _menu "$2"'
_atrapa _menu <<'ATRAPA'
for f in "${S}"/etc/default/grub.d/*.cfg; do . "$f"; done
printf "### BEGIN /etc/grub.d/10_linux ###\nmenuentry 'x' {\n\tlinux\t/@/boot/vmlinuz-generic root=UUID=1 ro rootflags=subvol=@ %s ${DOPISEK:-}\n\tinitrd\t/@/boot/intel-ucode.img /@/boot/initrd-generic.img\n}\nmenuentry 'y' {\n\tlinux\t/@/boot/vmlinuz-generic resume=UUID=inny\n}\n" "${GRUB_CMDLINE_LINUX}" > "$1"
ATRAPA
# initrd to tutaj katalog z plikami, a nie archiwum
_atrapa lsinitrd <<'ATRAPA'
I="${S}.initrd"
if [[ "$1" == -f ]]; then cat "${I}/$2" 2>/dev/null; exit; fi
[[ -d "${I}" ]] || exit 1
( cd "${I}" && find . -type f | sed 's#^\./#-rwxr-xr-x   1 root     root         1000 Jan  1  1970 #' )
ATRAPA

# _initrd — taki, jaki robi dracut 113 z naszym modułem
_initrd() {
    local h="${S}.initrd/var/lib/dracut/hooks"
    rm -rf "${S:?}.initrd"; mkdir -p "${h}"/{cmdline,pre-mount,mount} "${S}.initrd/lib/dracut" "${S}.initrd/etc/dracut/hooks/pre-mount"
    printf 'if ! getarg noresume; then\n        wait_for_dev /dev/resume\n        mv /lib/dracut/resume.sh /var/lib/dracut/hooks/pre-mount/10-resume.sh\nfi\n' > "${h}/cmdline/10-parse-resume.sh"
    echo x > "${S}.initrd/lib/dracut/resume.sh"; echo x > "${h}/mount/99-mount-root.sh"
    cp "${DATA_DIR}/system/drop-image.sh" "${S}.initrd/etc/dracut/hooks/pre-mount/11-drop-image.sh"
    mkdir -p "${S}.initrd/bin"; echo x > "${S}.initrd/bin/dd"
    printf 'list_hooks() {\n    for hook in "/var/lib/dracut/hooks/$dir/"$pattern; do\n    for hook in "/etc/dracut/hooks/$dir/"$pattern; do\n}\n' > "${S}.initrd/lib/dracut-lib.sh"
    printf '# pre-mount happens before list_hooks "mount"\nsource_hook cmdline\nsource_hook pre-mount\nwhile :; do\n    for f in $(list_hooks "mount"); do\n        . "$f"\n    done\ndone\nsource_hook pre-pivot\n' > "${S}.initrd/init"
}
# _system [rodzaj wymiany] — zainstalowany system z 5 GiB pamięci; każde wywołanie to nowy katalog
_system() {
    S=$(mktemp -d "${T}/sys.XXXXXX"); export S SYS_ROOT="${S}" HIBERNATION_ROOT="${S}" PROC_SWAPS="${S}/proc/swaps"
    mkdir -p "${S}"/{proc,swap,var,boot/grub,etc/{default/grub.d,elogind/sleep.conf.d},usr/local/sbin,etc/dracut/hooks/pre-mount}
    cp "${DATA_DIR}/system/drop-image.sh" "${S}/etc/dracut/hooks/pre-mount/11-drop-image.sh"
    install -m 755 "${DATA_DIR}/system/hibernation-setup" "${S}/usr/local/sbin/"
    echo 'GENERATOR=dracut' > "${S}/etc/default/geninitrd"; echo i > "${S}/boot/initrd-generic.img"
    echo k > "${S}/boot/vmlinuz-7.3.11"; ln -s vmlinuz-7.3.11 "${S}/boot/vmlinuz-generic"
    echo "${OD_STARTU:--100}.27 1.0" > "${S}/proc/uptime"    # ujemny: maszyna wstała po założeniu tych plików
    echo 'GRUB_CMDLINE_LINUX="rd.luks.uuid=1 rd.luks.key=/boot/luks-keyfile:/"' > "${S}/etc/default/grub.d/slackware-installer.cfg"
    printf 'MemTotal:        5026036 kB\nMemFree:         1 kB\n' > "${S}/proc/meminfo"
    printf 'Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n' > "${S}/proc/swaps"
    printf '# /dev/stare none swap sw 0 0\nUUID=1 / btrfs subvol=@ 0 1\n' > "${S}/etc/fstab"
    case "${1:-plik}" in
        plik) : > "${S}/swap/swapfile"; echo "/swap/swapfile none swap sw 0 0" >> "${S}/etc/fstab"
              echo "/swap/swapfile                          file		${KIB:-5242876}		0		-1" >> "${S}/proc/swaps" ;;
        partycja) echo "UUID=${UUID_WYMIANY} none swap sw 0 0" >> "${S}/etc/fstab"
              printf '/dev/zram0 partition 9000000 0 100\n/dev/sda2 partition %s 0 -2\n' "${KIB:-5242876}" >> "${S}/proc/swaps" ;;
        zram) echo "/dev/zram0 partition 9000000 0 100" >> "${S}/proc/swaps" ;;
        obca) echo "/dev/sdb7 partition 9000000 0 -2" >> "${S}/proc/swaps" ;;
    esac
    echo "/dev/mapper/cryptroot[/@]" > "${S}.root"; if [[ "${1:-}" == partycja ]]; then echo /dev/sda3 > "${S}.root"; fi
    : > "${S}.log"; : > "${SKIPPED_LOG}"; _initrd
}
H() { WY=$(bash "${S}/usr/local/sbin/hibernation-setup" "$@" 2>&1) && KOD=0 || KOD=$?; }
_odmowa() { grep -v '^#' "${S}/etc/elogind/sleep.conf.d/10-no-hibernation.conf" 2>/dev/null | paste -sd' ' -; }
BLOKADA="[Sleep] AllowHibernation=no AllowSuspendThenHibernate=no AllowHybridSleep=no"
_zmiany() { ( cd "${S}" && find etc/default/grub.d/zz* etc/dracut.conf.d etc/geninitrd.d -type f ! -name zz-drop-image.conf 2>/dev/null | sort | paste -sd' ' -; ) || true; }

echo "=== Skąd wznowienie bierze obraz ==="
_system; H on
assert_eq "plik na btrfs: UUID systemu plików i numer strony, a nie nazwa pliku" \
    "0 Hibernation is on: /swap/swapfile, resume=UUID=${UUID_BTRFS} resume_offset=455476" "${KOD} $(tail -1 <<< "${WY}")"
assert_eq "pulpit ją proponuje" "" "$(_odmowa)"
assert_eq "parametry otwierające kontener zostają przed nimi" "rd.luks.uuid=1 rd.luks.key=/boot/luks-keyfile:/ resume=UUID=${UUID_BTRFS} resume_offset=455476" \
    "$( for f in "${S}"/etc/default/grub.d/*.cfg; do . "${f}"; done; echo "${GRUB_CMDLINE_LINUX}" )"
assert_eq "…a bez nich nie ma spacji na początku" "resume=UUID=${UUID_BTRFS} resume_offset=455476" \
    "$( unset GRUB_CMDLINE_LINUX; . "${S}/etc/default/grub.d/zz-hibernation.cfg"; echo "${GRUB_CMDLINE_LINUX}" )"
assert_eq "initrd dostaje moduł resume dracuta i nasz hak, a ustawienia innych plików zostają" \
    " crypt  resume | /etc/crypttab  /etc/dracut/hooks/pre-mount/11-drop-image.sh dd " \
    "$( add_dracutmodules=" crypt " install_items=" /etc/crypttab "; for f in "${S}"/etc/dracut.conf.d/*.conf; do . "${f}"; done; echo "${add_dracutmodules}|${install_items}" )"
assert_eq "najpierw menu, potem initrd; każdy następny initrd sprawdza to samo. Na końcu znów menu" "menu geninitrd hak menu" "$(paste -sd' ' "${S}.log")"
assert_eq "każde menu jest na dysku, zanim zajmie miejsce starego" "sync -f grub.cfg.next mv -f grub.cfg.next grub.cfg sync -f grub.cfg" "$(tail -3 "${S}.sync" | paste -sd' ' -)"
assert_eq "…bo geninitrd pisze je w miejscu, a zostać ma to podmienione w całości" "0" "$(grep -c 'w miejscu' "${S}/boot/grub/grub.cfg")"
_system; FS=ext4 H on
assert_contains "plik na ext4: początek pierwszego kawałka" "resume_offset=34816" "${WY}"
_system partycja; H on
assert_contains "partycja: jej UUID, bez numeru strony; zram obok nie przeszkadza" "Hibernation is on: /dev/sda2, resume=UUID=${UUID_WYMIANY}" "${WY}"
assert_not_contains "…naprawdę bez numeru" "resume_offset" "${WY}"

echo "=== Kiedy zostaje wyłączona ==="
_nie() { assert_contains "$1" "$2" "${WY}"; assert_eq "…i niczego nie zmienia" "1 " "${KOD} $(_zmiany)"; }
_system zram; H on; _nie "sam zram" "no swap file or swap partition in use"
_system obca; H on; _nie "wymiana, której nie ma w fstab, bo następny start jej nie włączy" "no swap file or swap partition in use"
_system partycja; echo "/dev/mapper/cryptroot[/@]" > "${S}.root"; H on
_nie "jawna partycja obok zaszyfrowanego systemu: pamięć z kluczami leżałaby otwarta" "is not encrypted, the system is"
_system partycja; LSBLK_PADA=1 H on; _nie "nie wiadomo, czy system jest zaszyfrowany: odmowa, nie zgoda" "is not encrypted, the system"
_system partycja; sed -i 's#^/dev/sda2 #/dev/dm-1 #' "${S}/proc/swaps"; sed -i 's#^UUID=[^ ]* none#/dev/dm-1 none#' "${S}/etc/fstab"; H on
_nie "wymiana w osobnym kontenerze, którego initrd nie otwiera" "the next start does not open"
_system; DYSK_PLIKU=/dev/sdb1 H on; _nie "plik na innym dysku niż system" "is not on the disk of the system"
KIB=4194300 _system; H on; _nie "wymiana mniejsza od pamięci" "has 4096 MiB, the memory 4908 MiB"
for o in "" 0 "ERROR: x" "12 34"; do _system; OFFSET="${o}" H on; _nie "numer strony '${o}'" "cannot be determined"; done
_system; UUID_ROOTA="" H on; _nie "system plików bez UUID" "cannot be determined"
_system; echo GENERATOR=mkinitrd > "${S}/etc/default/geninitrd"; H on; _nie "initrd nie z dracuta" "not made by dracut"
_system; rm -r "${S}/etc/dracut"; H on; _nie "brak haka dla initrd" "is missing"
_system; ZLE_MENU=1 H on
assert_eq "menu się nie zapisało: blokada zostaje" "1 ${BLOKADA}" "${KOD} $(_odmowa)"
_system; H on --no-build
assert_eq "instalator sam buduje initrd i menu, więc do końca blokada" "0  ${BLOKADA}" "${KOD} $(cat "${S}.log") $(_odmowa)"

_system; H on; sed -i 's/5242876/1000000/' "${S}/proc/swaps"; H on
assert_eq "była włączona, a nowa wymiana jest za mała: blokada od razu" "1 ${BLOKADA}" "${KOD} $(_odmowa)"
KIB=5025788 _system; sed -i 's/5026036/5025792/' "${S}/proc/meminfo"; H on
assert_eq "wymiana dokładnie jak pamięć: strona nagłówka jej nie odbiera" "0" "${KOD}"

echo "=== Kontrola gotowego systemu ==="
# _zepsuj <opis> <powód> <polecenie> — działająca hibernacja, coś się zmienia i idzie kontrola
_zepsuj() {
    local opis="$1" powod="$2"; shift 2
    _system; H on; ( cd "${S}" && eval "$*" ); H check
    assert_contains "${opis}" "${powod}" "${WY}"
    assert_eq "…blokada wraca" "1 ${BLOKADA}" "${KOD} $(_odmowa)"
}
M='boot/grub/grub.cfg'; I='"${S}.initrd"'; HAKI="${I}/var/lib/dracut/hooks"
_zepsuj "menu bez resume" "says 'nothing about resuming'" "sed -i 's/ resume=.*//' ${M}"
_zepsuj "menu z numerem strony starego pliku" "resume_offset=7'" "sed -i 's/455476/7/' ${M}"
_zepsuj "nowy plik wymiany w innym miejscu" "the swap area is at" "echo 'echo 999' >> '${ATRAPY}/btrfs'; sed -i 's/&& echo.*/\&\& true/' '${ATRAPY}/btrfs'"
_atrapa btrfs <<< '[[ "$*" == "inspect-internal map-swapfile -r ${S}/swap/swapfile" ]] && echo "${OFFSET-455476}"'
_zepsuj "noresume w menu" "says noresume" "sed -i 's/ resume=/ noresume&/' ${M}"
_zepsuj "wymiana wyłączona" "no swap file" "sed -i 1q proc/swaps"
_zepsuj "więcej pamięci niż przy instalacji" "at least as large" "echo 'MemTotal: 16000000 kB' > proc/meminfo"
_zepsuj "initrd bez modułu resume" "does not look for a saved session" "rm ${HAKI}/cmdline/10-parse-resume.sh"
_zepsuj "initrd, który nie porzuca starego obrazu" "would keep a saved session" "rm ${I}/etc/dracut/hooks/pre-mount/11-drop-image.sh"
_zepsuj "initrd, który nie zagląda do /etc/dracut/hooks" "would keep a saved session" "sed -i '/etc.dracut.hooks/d' ${I}/lib/dracut-lib.sh"
_zepsuj "initrd bez dd, którym hak pisze" "would keep a saved session" "rm ${I}/bin/dd"
_zepsuj "hak pod inną nazwą, której dracut nie uruchomi" "would keep a saved session" "mv ${I}/etc/dracut/hooks/pre-mount/11-drop-image.sh ${I}/etc/dracut/hooks/pre-mount/11-drop-image.sh.bak"
_zepsuj "initrd nie do odczytania" "cannot be read" "rm -r ${I}"
_system; H on; printf 'x' > "${S}/boot/initrd-7.img"; sed -i 's#initrd-generic#initrd-7#;s#/@/boot/intel-ucode.img ##' "${S}/${M}"; H check
assert_eq "initrd pod nazwą z wersją" "0" "${KOD}"
_system; H check
assert_contains "bez ustawienia: mówi, jak włączyć" "hibernation-setup on" "${WY}"
assert_eq "…i niczego nie zmienia" "1 " "${KOD} $(_odmowa)"

echo "=== Nowe jądro, a restartu jeszcze nie było ==="
# Zmierzone 30.12.2026: jądro 7.3.11 odrzuca pamięć zapisaną przez 7.2.11, praca przepada
DO_RESTARTU="run/elogind/sleep.conf.d/zz-other-kernel.conf"
_do_restartu() { grep -v '^#' "${S}/${DO_RESTARTU}" 2>/dev/null | paste -sd' ' -; }
_system; H on; DZIALA=7.2.11 H check
assert_eq "mówi, które działa, a które wstanie" "1 Hibernation is off until the restart: Linux 7.2.11 is running, the next start brings 7.3.11" "${KOD} ${WY}"
assert_eq "zakaz tylko w /run, więc restart go zdejmie" "|${BLOKADA}" "$(_odmowa)|$(_do_restartu)"
sed -i 's/ resume=.*//' "${S}/${M}"; DZIALA=7.2.11 H check; grub-mkconfig -o "${S}/${M}"; DZIALA=7.2.11 H check
assert_eq "stały zakaz z połowy aktualizacji znika, bo po restarcie wszystko już gra" "|${BLOKADA}" "$(_odmowa)|$(_do_restartu)"
H check; assert_eq "to samo jądro: zakazu już nie ma" "0 |" "${KOD} $(_odmowa)|$(_do_restartu)"
_system; H on; sed -i 's#/vmlinuz-generic#/vmlinuz-7.3.11#' "${S}/${M}"; DZIALA=7.2.11 H check
assert_eq "wpis menu z wersją zamiast dowiązania: to samo" "1 ${BLOKADA}" "${KOD} $(_do_restartu)"
OD_STARTU=3600 _system; H on
assert_eq "jądro przebudowane pod tym samym numerem, zainstalowane po starcie: też do restartu" "1 Hibernation is off until the restart: Linux 7.3.11 is running, and its kernel was replaced since the start ${BLOKADA}" "${KOD} $(tail -1 <<< "${WY}") $(_do_restartu)"
_system; H on; rm "${S}/boot/vmlinuz-7.3.11"; H check
assert_contains "jądra z menu nie ma: odmowa" "names a kernel that is not there" "${WY}"
_system; DZIALA=6.12.8 H on --no-build; grub-mkconfig -o "${S}/${M}"; DZIALA=6.12.8 H check --installer
assert_eq "instalator działa na jądrze live ISO i to nic nie znaczy" "0 |" "${KOD} $(_odmowa)|$(_do_restartu)"

echo "=== Kolejność w initrd: wznowienie przed zamontowaniem dysku ==="
_zepsuj "init montuje, zanim sprawdzi obraz" "mounts the disk before" "sed -i '/^source_hook pre-mount/d' ${I}/init; echo 'source_hook pre-mount' >> ${I}/init"
_zepsuj "init bez haka pre-mount" "mounts the disk before" "sed -i '/^source_hook pre-mount/d' ${I}/init"
_zepsuj "nieznany init" "mounts the disk before" "echo 'exec /cos-innego' > ${I}/init"
_zepsuj "wznowienie dopiero po porzuceniu obrazu" "does not resume before" "sed -i 's#/10-resume.sh#/20-resume.sh#' ${HAKI}/cmdline/10-parse-resume.sh"
_zepsuj "wznowienie przeniesione za montowanie" "does not resume before" "sed -i 's#hooks/pre-mount#hooks/pre-pivot#' ${HAKI}/cmdline/10-parse-resume.sh"
_zepsuj "haki z /etc przed hakami dracuta: obraz znikałby przed wznowieniem" "does not resume before" "sed -i '/var.lib/d; s/^}/    for hook in \"\\/var\\/lib\\/dracut\\/hooks\\/\$dir\\/\"\$pattern; do\n}/' ${I}/lib/dracut-lib.sh"
_zepsuj "wznowienie tylko w komentarzu" "does not resume before" "sed -i 's/mv /# mv /' ${HAKI}/cmdline/10-parse-resume.sh"

echo "=== Obraz, z którego nie wstano, nie zostaje ==="
# Prawdziwy skrypt na pliku zamiast urządzenia; [ -b ] to jedyna zmiana
sed 's/\[ -b /[ -e /' "${DATA_DIR}/system/drop-image.sh" > "${T}/drop.sh"
_dysk() { head -c 40960 /dev/urandom > "${T}/dysk"; printf "$1" | dd of="${T}/dysk" bs=1 seek=$(( ${2} * 4096 + 4076 )) conv=notrunc 2>/dev/null; cp "${T}/dysk" "${T}/przed"; }
# _start <powłoka> <parametry jądra>
_start() { $1 -c 'getarg() { for a in '"$2"'; do case "$a" in "$1"*) echo "${a#"$1"}"; return 0 ;; esac; done; return 1; }
    label_uuid_to_dev() { echo "${1#UUID=}"; }; warn() { echo "$*"; }; udevadm() { echo "udevadm $*"; if [ -n "$POZNO" ]; then mv "$POZNO" "${POZNO%.pozno}"; fi; }; . "$1"; echo "dalej"' _ "${T}/drop.sh" 2>&1; }
_podpis() { dd if="${T}/dysk" bs=1 skip=$(( $1 * 4096 + 4086 )) count=10 2>/dev/null | tr -d '\0'; }
_roznice() { cmp -l "${T}/przed" "${T}/dysk" | awk '{ print $1 - 1 }' | sort -n | sed -n '1p;$p' | paste -sd- -; }
OBRAZ='SWAPSPACE2S1SUSPEND\0'
for sh in bash dash "busybox sh"; do
    command -v "${sh%% *}" >/dev/null || continue
    _dysk "${OBRAZ}" 3; out=$(_start "${sh}" "resume=UUID=${T}/dysk resume_offset=3 noresume")
    assert_eq "${sh}: start z noresume (migawka): znak obrazu znika, wymiana zostaje wymianą" "SWAPSPACE2" "$(_podpis 3)"
    assert_eq "${sh}: …zmienione tylko one (pierwsza litera jest ta sama)" "16375-16383" "$(_roznice)"
    assert_contains "${sh}: …i mówi o tym" "is dropped now" "${out}"
    assert_contains "${sh}: …a start idzie dalej" "dalej" "${out}"
done
_dysk "${OBRAZ}" 0; _start bash "resume=UUID=${T}/dysk" >/dev/null
assert_eq "partycja: pierwsza strona" "SWAPSPACE2" "$(_podpis 0)"
_dysk 'SWAPSPACE2' 3; _start bash "resume=UUID=${T}/dysk resume_offset=3" >/dev/null
assert_true "zwykły start: ani jednego zapisu" cmp -s "${T}/przed" "${T}/dysk"
_dysk "${OBRAZ}" 3; _start bash "resume=UUID=${T}/dysk resume_offset=5" >/dev/null
assert_true "zły numer strony: cudze bajty nietknięte" cmp -s "${T}/przed" "${T}/dysk"
_dysk "${OBRAZ}" 3; _start bash "root=x" >/dev/null
assert_true "bez resume= nic" cmp -s "${T}/przed" "${T}/dysk"
# Plik na 13 GB od początku dysku; dziurawy, więc nie zajmuje miejsca
truncate -s 13G "${T}/dysk"; printf "${OBRAZ}" | dd of="${T}/dysk" bs=1 seek=$(( 3000000 * 4096 + 4076 )) conv=notrunc 2>/dev/null
_start bash "resume=UUID=${T}/dysk resume_offset=3000000" >/dev/null
assert_eq "plik wymiany dalej niż 4 GiB na dysku" "SWAPSPACE2" "$(_podpis 3000000)"; rm "${T}/dysk"
_dysk "${OBRAZ}" 3; out=$( dd() { case "$*" in *of=*) cat >/dev/null; return 1 ;; esac; command dd "$@"; }; export -f dd; _start bash "resume=UUID=${T}/dysk resume_offset=3" )
assert_contains "dysk nie przyjmuje zapisu: mówi, co grozi przy następnym starcie" "run mkswap on the swap area before that" "${out}"
out=$(_start bash "resume=UUID=${T}/nie-ma")
assert_contains "urządzenia nie ma: mówi o tym" "is not there" "${out}"
assert_contains "…a start idzie dalej" "dalej" "${out}"
_dysk "${OBRAZ}" 3; mv "${T}/dysk" "${T}/dysk.pozno"; POZNO="${T}/dysk.pozno" _start bash "resume=UUID=${T}/dysk resume_offset=3 noresume" >/dev/null
assert_eq "partycja wymiany pojawia się po chwili (noresume na nią nie czeka): hak czeka" "SWAPSPACE2" "$(_podpis 3)"
for o in 0x3 abc -1 08 003 "3x"; do
    _dysk "${OBRAZ}" 3; out=$(_start bash "resume=UUID=${T}/dysk resume_offset=${o}")
    assert_eq "resume_offset=${o}: ani zapisu, ani przerwanego startu" "dalej" "$(cmp -s "${T}/przed" "${T}/dysk" && tail -1 <<< "${out}")"
done

echo "=== Cudza zapisana sesja na innym dysku ==="
# Bez resume= moduł dracuta wznawia z każdej partycji ze znakiem S1SUSPEND, a jądro ten znak wtedy
# kasuje (31.12.2026, próba hibernacja.sh cudza_sesja). Moduł ma być w initrd tylko razem z resume=
_moduly() { ( add_dracutmodules="" omit_dracutmodules=""; for f in "${S}"/etc/dracut.conf.d/*.conf; do . "${f}"; done; echo "dodane:${add_dracutmodules}pominięte:${omit_dracutmodules}" ); }
_system; H off --no-build; assert_eq "bez hibernacji: initrd bez modułu resume" "0 dodane:pominięte: resume " "${KOD} $(_moduly)"
H on; assert_eq "włączona: moduł jest i nic go nie wycina" "0 dodane: resume pominięte:" "${KOD} $(_moduly)"
: > "${S}.log"; H off; assert_eq "wyłączona z powrotem: znów bez modułu, w nowym initrd" "0 dodane:pominięte: resume  geninitrd menu" "${KOD} $(_moduly) $(paste -sd' ' "${S}.log")"
rm "${S}/etc/dracut.conf.d/zz-hibernation.conf"; : > "${S}.log"; H off
assert_eq "system sprzed tej zmiany: samo off wystarcza" "0 dodane:pominięte: resume  geninitrd menu" "${KOD} $(_moduly) $(paste -sd' ' "${S}.log")"
# szuka bez resume= w menu: każdej zapisanej sesji, także cudzej
_szuka() { if [[ ! -e "${S}.initrd/var/lib/dracut/hooks/cmdline/10-parse-resume.sh" ]]; then echo "nie szuka"; elif grep "vmlinuz-generic root=.* resume=" "${S}/boot/grub/grub.cfg" >/dev/null; then echo "szuka swojej"; else echo "SZUKA CUDZYCH"; fi; }
_system; H on; H off --no-build; H off; assert_eq "off po off --no-build: initrd zbudowany" "0 nie szuka" "${KOD} $(_szuka)"
_system; H on; ZLY_INITRD=1 H off
assert_eq "initrd się nie zbudował: off mówi o tym, a menu z resume= trzyma stary initrd przy swojej sesji" "1 szuka swojej" "${KOD} $(_szuka)"
assert_eq "…i blokada zostaje" "${BLOKADA}" "$(_odmowa)"
assert_contains "…i co to znaczy" "still looks for saved sessions" "${WY}"
H off; assert_eq "…a powtórzone naprawia" "0 nie szuka" "${KOD} $(_szuka)"
_system; H off; ZLE_MENU=1 H on
assert_eq "on, a menu się nie zapisało: initrd nie zaczyna szukać cudzych sesji, także następny" "1 nie szuka dodane:pominięte: resume " "${KOD} $(_szuka) $(_moduly)"
_system; H on; ZLY_INITRD=1 H off; ZLE_MENU=1 H off
assert_eq "initrd już dobry, a menu się nie zapisało: też kod 1" "1 nie szuka" "${KOD} $(_szuka)"
_system; H on; H off; assert_not_contains "powód blokady po off: nieustawiona, a nie zepsuta" "saved session" "$(cat "${S}/etc/elogind/sleep.conf.d/10-no-hibernation.conf")"
_system; H off; echo 'omit_dracutmodules=""' >> "${S}/etc/dracut.conf.d/zz-hibernation.conf"; H off
assert_eq "plik zmieniony ręcznie: off pisze go od nowa" "0 dodane:pominięte: resume " "${KOD} $(_moduly)"

echo "=== Wyłączenie ==="
_system; H on; H off
assert_true "hak w initrd zostaje, bo migawki dalej z niego startują" test -s "${S}/etc/dracut.conf.d/zz-drop-image.conf"
assert_eq "znikają ustawienia, wraca blokada" "0 etc/dracut.conf.d/zz-hibernation.conf ${BLOKADA}" "${KOD} $(_zmiany) $(_odmowa)"
assert_not_contains "…i menu bez resume" " resume=UUID=${UUID_BTRFS}" "$(cat "${S}/boot/grub/grub.cfg")"
for a in "" "on teraz" "--no-build" "check --no-build" "rm"; do _system; H ${a}; assert_eq "'${a}': pomoc i nic więcej" "2 " "${KOD} $(_odmowa)$(_zmiany)"; done

echo "=== Fazy instalatora ==="
HIBERNATION=yes SWAP_TYPE=file FILESYSTEM=btrfs BTRFS_SUBVOLUMES="@:/:@swap:/swap"
_faza() { hibernation_configure >/dev/null 2>&1; "${S}/usr/local/sbin/hibernation-setup" "$@" >/dev/null 2>&1 || true; }
_system; rm -r "${S}/etc/dracut" "${S}/usr/local/sbin/hibernation-setup"; echo GENERATOR=mkinitrd > "${S}/etc/default/geninitrd"
hibernation_configure >/dev/null 2>&1
assert_eq "faza wymiany: ustawione przed initrd i GRUB-em" "etc/default/grub.d/zz-hibernation.cfg etc/dracut.conf.d/zz-hibernation.conf etc/geninitrd.d/post-install/20-hibernation.sh" "$(_zmiany)"
assert_eq "…bez uwag i bez budowania" "" "$(cat "${SKIPPED_LOG}" "${S}.log")"
grub-mkconfig -o "${S}/boot/grub/grub.cfg"; export DZIALA=6.12.8; hibernation_finish >/dev/null 2>&1; unset DZIALA
assert_eq "faza końcowa: gotowe, pulpit może ją proponować" "" "$(cat "${SKIPPED_LOG}")$(_odmowa)"
rm "${S}.initrd/etc/dracut/hooks/pre-mount/11-drop-image.sh"; rc=0; ( hibernation_finish ) >/dev/null 2>&1 || rc=$?
assert_eq "faza końcowa: czegoś brakuje, instalacja idzie dalej z blokadą" "0 ${BLOKADA}" "${rc} $(_odmowa)"
assert_contains "…i śladem w podsumowaniu" "would keep a saved session" "$(cut -f2 "${SKIPPED_LOG}")"
_system zram; rc=0; ( hibernation_configure ) >/dev/null 2>&1 || rc=$?
assert_eq "wymiana się nie włączyła: instalacja idzie dalej" "0" "${rc}"
assert_contains "…ze śladem" "could not be set up: hibernation-setup: there is no swap" "$(cut -f2 "${SKIPPED_LOG}")"
assert_eq "…i z blokadą, bo pulpit zaproponowałby ją przy pierwszej wymianie na dysku" "${BLOKADA}" "$(_odmowa)"
( hibernation_finish ) >/dev/null 2>&1; assert_eq "…także po fazie końcowej" "${BLOKADA}" "$(_odmowa)"
_system; hibernation_configure >/dev/null 2>&1; grub-mkconfig -o "${S}/boot/grub/grub.cfg"; cp "${S}/proc/swaps" "${S}/proc/pelne"; sed -i 1q "${S}/proc/swaps"
export WLACZA=1; hibernation_finish >/dev/null 2>&1; unset WLACZA
assert_eq "po --resume plik wymiany nie działa: faza go włącza" "" "$(cat "${SKIPPED_LOG}")$(_odmowa)"
_system; rm "${S}/usr/local/sbin/hibernation-setup"; ( HIBERNATION=no hibernation_finish ) >/dev/null 2>&1
assert_eq "wznowienie po starszej wersji instalatora, bez narzędzia: faza końcowa je wgrywa" "${BLOKADA}" "$(_odmowa)"
_system; rm "${S}/usr/local/sbin/hibernation-setup"; ( HIBERNATION=yes hibernation_finish ) >/dev/null 2>&1
assert_eq "…tak samo, gdy hibernacja była wybrana: blokada i uwaga" "${BLOKADA} The desktop does not offer hibernation. Hibernation is not set up (hibernation-setup on)" "$(_odmowa) $(cut -f2 "${SKIPPED_LOG}")"
HIBERNATION=no; _system; rm -r "${S}/etc/dracut"; hibernation_configure >/dev/null 2>&1; hibernation_finish >/dev/null 2>&1
assert_eq "bez zgody: blokada, bo Plasma proponuje ją sama" "${BLOKADA} etc/dracut.conf.d/zz-hibernation.conf dodane:pominięte: resume " "$(_odmowa) $(_zmiany) $(_moduly)"
assert_eq "…i bez uwagi w podsumowaniu: nikt jej nie chciał" "" "$(cat "${SKIPPED_LOG}")"
assert_true "…ale narzędzie jest, na później" test -x "${S}/usr/local/sbin/hibernation-setup"
assert_eq "…a initrd każdego systemu ma hak: migawki sprzed włączenia hibernacji startują ze swoim" "/etc/dracut/hooks/pre-mount/11-drop-image.sh dd" \
    "$( install_items=""; . "${S}/etc/dracut.conf.d/zz-drop-image.conf"; echo ${install_items} )"
kolejnosc=$( MODE=x; run_step() { :; }; run_inner_phase() { echo "$1"; }; einfo() { :; }
             eval "$(sed -n '/^_do_chroot_phases()/,/^}/p' "${SCRIPT_DIR}/install.sh")"; _do_chroot_phases | paste -sd' ' - )
assert_contains "wymiana jest przed initrd i GRUB-em, po fstab" "fstab swap initrd bootloader" "${kolejnosc}"
assert_eq "…tak samo na liście punktów" "${kolejnosc}" "$(printf '%s\n' "${CHECKPOINTS[@]}" | sed '1,/^chroot$/d' | paste -sd' ' -)"

echo "=== Wznowiona instalacja pamięta wybór ==="
_system; H on --no-build
assert_eq "bez zapisanej konfiguracji: z pliku na dysku" "yes" "$( unset HIBERNATION; _infer_all "${S}" >/dev/null 2>&1; echo "${HIBERNATION:-brak}" )"
_system; assert_eq "…a gdy go nie ma, nic" "brak" "$( unset HIBERNATION; _infer_all "${S}" >/dev/null 2>&1; echo "${HIBERNATION:-brak}" )"

echo "=== Rozmiar według pamięci ==="
export PROC_MEMINFO="${T}/meminfo"
_mib() { echo "MemTotal: $(( $1 * 1024 )) kB" > "${PROC_MEMINFO}"; ( unset SWAP_SIZE_MIB; hibernation_swap_mib ); }
assert_eq "do pełnego GiB w górę: 5, 16, 32 GB pamięci" "5120 16384 32768" "$(_mib 4908) $(_mib 15703) $(_mib 32768)"
echo x > "${PROC_MEMINFO}"; assert_eq "nieznana pamięć: jak dotąd" "4096" "$( unset SWAP_SIZE_MIB; hibernation_swap_mib )"
assert_eq "…a rozmiar z presetu, który nie jest liczbą, nie przerywa kreatora" "4096" "$( SWAP_SIZE_MIB=16g; hibernation_swap_mib )"

echo "=== Ekran wymiany ==="
_mib 15703 >/dev/null
# _ekran <wymiana> <odpowiedź: enter|tak|nie|esc> [wpisany rozmiar...] — wynik ekranu i to, co pokazał
_ekran() { ( WYBOR="$1" ODP="$2"; shift 2; printf '%s\n' "$@" > "${T}/rozmiary"; : > "${T}/okna"
    dialog_radiolist() { echo "${WYBOR}"; }
    dialog_yesno() { printf '%s\n' "$2" > "${T}/pytanie"; case "${ODP}" in esc) return 255 ;; esc128) return 128 ;; tak) return 0 ;; nie) return 1 ;; esac; [[ "${3:-}" != defaultno ]]; }
    dialog_inputbox() { local r; echo "okno ${3}" >> "${T}/okna"; r=$(head -1 "${T}/rozmiary"); sed -i 1d "${T}/rozmiary"; if [[ "${r}" == esc ]]; then return 1; fi; echo "${r:-$3}"; }
    dialog_msgbox() { echo "uwaga" >> "${T}/okna"; echo "$2" > "${T}/uwaga"; [[ -z "${ODMOWA:-}" ]]; }
    rc=0; screen_swap_config >/dev/null 2>&1 || rc=$?
    echo "${rc} ${SWAP_TYPE} ${SWAP_SIZE_MIB:-} ${HIBERNATION:-brak} | $(paste -sd, "${T}/okna")" ); }
unset HIBERNATION SWAP_SIZE_MIB; LUKS_ENABLED=yes SWAP_TYPE=zram
assert_eq "domyślnie bez hibernacji, rozmiar jak dotąd" "0 file 4096 no | okno 4096" "$(_ekran file enter)"
assert_eq "z hibernacją: rozmiar według pamięci" "0 file 16384 yes | okno 16384" "$(_ekran file tak)"
assert_contains "…a pytanie mówi, ile to miejsca" "16 GiB of the disk" "$(cat "${T}/pytanie")"
assert_contains "…i że sesja jest zaszyfrowana" "inside the encrypted partition" "$(cat "${T}/pytanie")"
assert_eq "za mały rozmiar: uwaga i jeszcze raz" "0 file 16384 yes | okno 16384,uwaga,okno 16384" "$(_ekran file tak 8000)"
assert_contains "…słowami, a nie nazwą zmiennej" "at least 15703 MiB of swap, as much as this computer has memory. You entered: 8000" "$(cat "${T}/uwaga")"
assert_eq "rozmiar, który nie jest liczbą: też" "0 file 16384 yes | okno 16384,uwaga,okno 16384" "$(_ekran file tak 16g)"
assert_eq "Esc z gum to 128" "1 file  brak | " "$(_ekran file esc128)"
assert_eq "Esc przy uwadze o rozmiarze cofa" "1" "$(ODMOWA=1 _ekran file tak 8000 | cut -d' ' -f1)"
assert_eq "większy przechodzi" "0 file 20000 yes | okno 16384" "$(_ekran file tak 20000)"
assert_eq "Esc przy pytaniu cofa, nie odpowiada" "1 file  brak | " "$(_ekran file esc)"
assert_eq "Esc przy rozmiarze cofa" "1" "$(_ekran file tak esc | cut -d' ' -f1)"
assert_eq "zram: bez pytania i bez hibernacji" "0 zram  no | " "$(HIBERNATION=yes _ekran zram tak)"
assert_eq "samo Enter zostawia hibernację z presetu i większy rozmiar" "0 file 40000 yes | okno 40000" "$(HIBERNATION=yes SWAP_SIZE_MIB=40000 _ekran file enter)"
assert_eq "…a rozmiar z komputera z mniejszą pamięcią podnosi" "0 partition 16384 yes | okno 16384" "$(HIBERNATION=yes SWAP_SIZE_MIB=8192 _ekran partition enter)"
LUKS_ENABLED=no; _ekran partition tak >/dev/null
assert_contains "bez szyfrowania pytanie mówi, że sesja leży jawnie" "WITHOUT encryption" "$(cat "${T}/pytanie")"

finish
