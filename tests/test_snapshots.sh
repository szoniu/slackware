#!/usr/bin/env bash
# tests/test_snapshots.sh — slackpkg-snapshot, wpisy w menu, wymiana GRUB-a, pilnowane ustawienia
#
# Prawdziwe skrypty z data/system na katalogu udającym system (${S}). Zaślepione są
# tylko polecenia systemu; btrfs robi "migawkę" przez kopię. Zachowanie slackpkg i
# jego kody (20: nic do zrobienia, 50: wymienił sam siebie, 0 także przy braku
# serwera) przepisane z wersji 16.0.1. Całość w maszynie: tests/e2e/aktualizacja.sh.
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs
DRY_RUN=0
SYSTEM="${DATA_DIR}/system"
ATRAPY="${T:?}/atrapy"; mkdir -p "${ATRAPY}"; PATH="${ATRAPY}:${PATH}"
# Pusta S nie może zamienić ${S}/boot w /boot
_atrapa() { { printf '#!/usr/bin/env bash\n: "${S:?}"\n'; cat; } > "${ATRAPY}/$1"; chmod +x "${ATRAPY}/$1"; }

_atrapa findmnt <<'ATRAPA'
case "$*" in
    "-nro FSROOT /")           cat "${S}.root" ;;
    "-nro FSROOT /.snapshots") cat "${S}.snapshots" ;;
    "-nro SOURCE /")           echo "/dev/mapper/cryptroot[/@]" ;;
    "-nro SOURCE "*)           echo /dev/sda1 ;;
esac
ATRAPA
_atrapa btrfs <<'ATRAPA'
echo "btrfs $2 ${*: -1}" >> "${S}.log"
case "$2" in
    snapshot) [[ -z "${BRAK_MIEJSCA:-}" ]] || exit 1
              mkdir "$4"; ( cd "${3:?}" && tar -cf - --exclude=./.snapshots . ) | tar -C "$4" -xf - ;;
    delete)   [[ "$3" == "${S}/.snapshots/"* ]] && rm -r "$3" ;;
esac
ATRAPA
# Menu jak z 10_linux i 43_slackpkg-snapshot: wpis systemu, potem migawki
_atrapa grub-mkconfig <<'ATRAPA'
echo "menu${SLACKPKG_SNAPSHOT_SKIP:+ bez ${SLACKPKG_SNAPSHOT_SKIP}}" >> "${S}.log"
[[ -z "${ZLE_MENU:-}" ]] || exit 1
v=$(readlink "${S}/boot/vmlinuz-generic")
{ if [[ -e "${S}/boot/${v}" ]]; then
      printf "menuentry 'x' {\n\tlinux\t/@/boot/%s root=UUID=1 ro\n\tinitrd\t/@/boot/initrd-%s.img\n}\n" "${v}" "${v#vmlinuz-}"
  fi
  GRUB_FS=btrfs GRUB_DEVICE_UUID=1 GRUB_DEVICE=/dev/x pkgdatadir="${S}.lib" sh "${S}/etc/grub.d/43_slackpkg-snapshot" 2>/dev/null; } > "$2"
ATRAPA
_atrapa lsinitrd <<'ATRAPA'
grep -q zepsuty "$1" && exit 1
printf -- '-rwxr-xr-x 1 root root 1 Jan 1 init\nusr/lib/dracut/hooks/mount/99-mount-root.sh\n'
grep -q bezklucza "$1" || printf -- '-r 1 root root 1 Jan 1 %s\n' sbin/cryptroot-ask usr/sbin/cryptsetup etc/crypttab boot/luks-keyfile
ATRAPA
_atrapa geninitrd <<'ATRAPA'
echo geninitrd >> "${S}.log"
[[ -n "${INITRD_NIE_DO_NAPRAWY:-}" ]] || echo dobry > "${S}/boot/initrd-$(readlink "${S}/boot/vmlinuz-generic" | sed 's/vmlinuz-//').img"
ATRAPA
_atrapa hak <<'ATRAPA'
echo grub-install >> "${S}.log"
[[ -n "${GRUB_ODMAWIA:-}" ]] && exit 1
rm -r "${S}/boot/grub/x86_64-efi"; cp -r "${S}/usr/lib64/grub/x86_64-efi" "${S}/boot/grub/"
ATRAPA
# slackpkg według scenariusza: każda linia pliku .plan to jeden przebieg z instalacją
_atrapa slackpkg <<'ATRAPA'
nic=0; for a in "$@"; do [[ "${a}" != -default_answer=n ]] || nic=1; done
c="${*: -1}"; echo "slackpkg $c$([[ ${nic} -eq 1 ]] && echo ' (próba)')" >> "${S}.log"
P="${S}/var/lib/pkgtools/packages"
if [[ "$c" == update ]]; then
    case "${SERWER:-}" in milczy) echo "Error downloading from x."; exit 0 ;; esac
    echo lista > "${S}/var/lib/slackpkg/pkglist"; exit 0
fi
[[ -s "${S}/var/lib/slackpkg/pkglist" ]] || { echo "no lists"; exit 1; }
if [[ "$c" == install-new ]]; then exit 20; fi
[[ -s "${S}.plan" ]] || exit 20
if [[ ${nic} -eq 1 ]]; then [[ -z "${ZEPSUTA_BAZA:-}" ]] || echo "You have a broken /var/log/packages"; exit 0; fi
grep '^GENERATOR=' "${S}/etc/default/geninitrd" > "${S}.generator"
krok=$(head -1 "${S}.plan"); sed -i 1d "${S}.plan"; kod=0
for k in ${krok}; do case "$k" in
    jadro)   rm "${S}"/boot/{vmlinuz,initrd}-7.2.11*; echo k > "${S}/boot/vmlinuz-7.3.11"; echo "${INITRD:-dobry}" > "${S}/boot/initrd-7.3.11.img"
             ln -sf vmlinuz-7.3.11 "${S}/boot/vmlinuz-generic"; mv "${S}"/lib/modules/7.2.11 "${S}/lib/modules/7.3.11"
             mv "$P"/kernel-generic-7.2.11-x86_64-1 "$P/kernel-generic-7.3.11-x86_64-1" ;;
    grub)    echo nowy > "${S}/usr/lib64/grub/x86_64-efi/normal.mod"; mv "$P"/grub-1-x-1 "$P/grub-2-x-1" ;;
    sam)     rm "${S}/var/lib/slackpkg/pkglist"; mv "$P"/slackpkg-1-x-1 "$P/slackpkg-2-x-1"; kod=50 ;;
    urwane)  mv "$P"/bash-1-x-1 "$P/bash-1-x-1-upgraded-2026-12-29,01:00:00"; touch "$P/bash-2-x-1" ;;
    bash)    mv "$P"/bash-1-x-1 "$P/bash-2-x-1" ;;
    blad)    kod=1 ;;
    nie)     ;;
esac; done
exit "${kod}"
ATRAPA
export S

# _system [plan…] — świeży system; każdy argument to jeden przebieg slackpkg
_system() {
    S=$(mktemp -d "${T}/sys.XXXXXX"); export SLACKPKG_SNAPSHOT_ROOT="${S:?}" SYS_ROOT="${S:?}"
    local p
    mkdir -p "${S}"/{.snapshots,run,boot/grub/x86_64-efi,usr/lib64/grub/x86_64-efi,lib/modules/7.2.11,etc/default/grub.d,var/log} \
        "${S}"/var/lib/{pkgtools/packages,slackpkg} "${S}.lib"
    for p in bash-1-x-1 grub-1-x-1 slackpkg-1-x-1 kernel-generic-7.2.11-x86_64-1; do touch "${S}/var/lib/pkgtools/packages/${p}"; done
    echo /@ > "${S}.root"; echo /@snapshots > "${S}.snapshots"; : > "${S}.log"
    printf '%s\n' "$@" | sed '/^$/d' > "${S}.plan"
    echo k > "${S}/boot/vmlinuz-7.2.11"; echo dobry > "${S}/boot/initrd-7.2.11.img"; ln -s vmlinuz-7.2.11 "${S}/boot/vmlinuz-generic"
    echo stary | tee "${S}/boot/grub/x86_64-efi/normal.mod" > "${S}/usr/lib64/grub/x86_64-efi/normal.mod"
    echo "cryptroot UUID=1 /boot/luks-keyfile luks" > "${S}/etc/crypttab"
    echo 'GENERATOR=mkinitrd' > "${S}/etc/default/geninitrd"; echo 'GRUB_TIMEOUT=10' > "${S}/etc/default/grub"
    echo 'GRUB_ENABLE_CRYPTODISK=y' > "${S}/etc/default/grub.d/slackware-installer.cfg"
    cat > "${S}.lib/grub-mkconfig_lib" <<'LIB'
make_system_path_relative_to_its_root() { echo "/@snapshots/${1#*/.snapshots/}"; }
prepare_grub_to_access_device() { echo "cryptomount -u 1"; }
LIB
    PACKAGE_SET=full snapshots_setup > "${S}.setup" 2>&1
    install_system_file keep-settings.sh /etc/geninitrd.d/pre-install/10-slackware-installer.sh
    cp "${ATRAPY}/hak" "${S}/boot/grub/grub-install-slackware.sh"
}
# _snap <argumenty> — polecenie; kod w KOD, wyjście w WY
_snap() { KOD=0; WY=$("${S}/usr/local/sbin/slackpkg-snapshot" "$@" 2>&1 < /dev/null) || KOD=$?; }
_nazwy() { command ls "${S}/.snapshots"; }
_migawki() { _nazwy | sed 's/^[0-9_-]*-\([a-z]\)/\1/' | paste -sd' ' -; }
_log() { paste -sd'|' "${S}.log"; }
_ile() { grep -c -- "$1" "${S}.log" || true; }
_znacznik() { if [[ -s "${S}/var/lib/slackpkg-snapshot/unfinished" ]]; then echo tak; else echo nie; fi; }

echo "=== Faza snapshots ==="
_system
assert_true "polecenie na miejscu" test -x "${S}/usr/local/sbin/slackpkg-snapshot"
assert_true "…i skrypt menu" test -x "${S}/etc/grub.d/43_slackpkg-snapshot"
assert_eq "zostaje 5 migawek, nowe pakiety też" "KEEP=5 INSTALL_NEW=yes" "$(grep -v '^#' "${S}/etc/default/slackpkg-snapshot" | sed '/^$/d' | paste -sd' ' -)"
assert_eq "do starych programów suid w migawkach dostaje się tylko root" "rwx------" "$(file_mode "${S}/.snapshots")"
chmod 755 "${S}/.snapshots"; _snap --yes
assert_eq "…a polecenie tego pilnuje" "rwx------" "$(file_mode "${S}/.snapshots")"
PACKAGE_SET=minimal snapshots_setup >/dev/null 2>&1
assert_contains "krótka lista: bez install-new, który ściągnąłby resztę dystrybucji" "INSTALL_NEW=no" "$(cat "${S}/etc/default/slackpkg-snapshot")"
echo / > "${S}.snapshots"; : > "${SKIPPED_LOG}"; snapshots_setup >/dev/null 2>&1
assert_contains "/.snapshots niezamontowane: ślad w podsumowaniu, nie cisza" "Snapshots do not work" "$(cat "${SKIPPED_LOG}")"

echo "=== Udana aktualizacja ==="
_system "jadro bash"; _snap --yes
assert_eq "kod 0" "0" "${KOD}"
assert_eq "kolejność: listy, próba, migawka, menu, pakiety, kontrola" \
    "slackpkg update (próba)|slackpkg install-new (próba)|slackpkg upgrade-all (próba)|btrfs snapshot|menu|slackpkg install-new|slackpkg upgrade-all|menu" \
    "$(sed 's/^\(btrfs snapshot\).*/\1/' "${S}.log" | paste -sd'|' -)"
M=$(_nazwy)
assert_true "w migawce stare jądro z initrd" test -s "${S}/.snapshots/${M}/boot/initrd-7.2.11.img"
assert_true "…i baza pakietów sprzed zmiany" test -e "${S}/.snapshots/${M}/var/lib/pkgtools/packages/bash-1-x-1"
assert_false "…bez znacznika przerwanej aktualizacji" test -e "${S}/.snapshots/${M}/var/lib/slackpkg-snapshot/unfinished"
assert_eq "znacznik zdjęty" "nie" "$(_znacznik)"
assert_contains "mówi o nowym jądrze" "Linux 7.2.11 was replaced by 7.3.11" "${WY}"
assert_contains "…i jak wrócić" "slackpkg-snapshot rollback ${M}" "${WY}"
assert_contains "wpis migawki: jej jądro" "linux	/@snapshots/${M}/boot/vmlinuz-7.2.11 root=UUID=1 ro" "$(cat "${S}/boot/grub/grub.cfg")"
assert_eq "ustawienia pakietów przywrócone, zanim nowe jądro zbuduje initrd" "GENERATOR=dracut 1" "$(cat "${S}.generator") $(grep -c '^GRUB_ENABLE_CRYPTODISK=y$' "${S}/etc/default/grub")"

echo "=== Nie ma czego albo jak aktualizować ==="
_system; _snap --yes
assert_eq "nic nowego: bez migawki" "0 There is nothing to upgrade. " "${KOD} $(tail -1 <<< "${WY}") $(_migawki)"
_system "bash"; echo "stara lista" > "${S}/var/lib/slackpkg/pkglist"; export SERWER=milczy; _snap --yes; unset SERWER
assert_eq "serwer nie odpowiada, choć slackpkg kończy z 0: stop bez migawki" "1 " "${KOD} $(_migawki)"
_system "nie"; _snap
assert_eq "odpowiedź nie: migawka znika, znacznika nie ma" "0  nie" "${KOD} $(_migawki) $(_znacznik)"
_system "bash"; export BRAK_MIEJSCA=1; _snap --yes; unset BRAK_MIEJSCA
assert_eq "nieudana migawka: pakiety nietknięte" "1 0" "${KOD} $(_ile 'upgrade-all$')"
_system "bash"; chmod 644 "${S}/etc/grub.d/43_slackpkg-snapshot"; : > "${S}/etc/grub.d/43_slackpkg-snapshot"; _snap --yes
assert_eq "menu powstaje, ale bez migawki: to samo" "1 0 " "${KOD} $(_ile 'upgrade-all$') $(_migawki)"
_system "bash"; export ZLE_MENU=1; _snap --yes; unset ZLE_MENU
assert_eq "migawka, której nie ma w menu: pakiety nietknięte, migawka usunięta" "1 0 " "${KOD} $(_ile 'upgrade-all$') $(_migawki)"
_system "bash"; echo "/@snapshots/2026-01-01_000000-upgrade" > "${S}.root"; _snap --yes
assert_eq "system uruchomiony z migawki: odmowa" "1 " "${KOD} $(_log)"
_system "bash"; export ZEPSUTA_BAZA=1; _snap --yes; unset ZEPSUTA_BAZA
assert_eq "slackpkg widzi zepsutą bazę: stop bez migawki" "1 " "${KOD} $(_migawki)"

echo "=== Kontrola po aktualizacji ==="
_system "jadro"; export INITRD=zepsuty; _snap --yes
assert_eq "zepsuty initrd: budowany jeszcze raz" "0 1" "${KOD} $(_ile geninitrd)"
_system "jadro"; export INITRD=bezklucza; _snap --yes
assert_eq "initrd bez klucza do dysku: budowany jeszcze raz" "0 1" "${KOD} $(_ile geninitrd)"
_system "jadro"; export INITRD=zepsuty INITRD_NIE_DO_NAPRAWY=1; _snap --yes; unset INITRD INITRD_NIE_DO_NAPRAWY
assert_eq "nie do naprawienia: kod 1, znacznik i migawka zostają" "1 upgrade tak" "${KOD} $(_migawki) $(_znacznik)"
assert_contains "…i mówi, dokąd wrócić" "THE SYSTEM MAY NOT START. Go back with: slackpkg-snapshot rollback $(_nazwy)" "${WY}"
_system "grub"; _snap --yes
assert_eq "nowy GRUB, a skrypt pakietu go nie zainstalował: instaluje" "0 1" "${KOD} $(_ile grub-install)"
_system "grub"; export GRUB_ODMAWIA=1; _snap --yes; unset GRUB_ODMAWIA
assert_eq "…a gdy się nie da: kod 1" "1" "${KOD}"
_system "bash"; _snap --yes
assert_eq "GRUB bez zmian: nie rusza partycji EFI" "0" "$(_ile grub-install)"

echo "=== Przerwane i nieudane ==="
_system "sam" "bash"; _snap --yes
assert_eq "slackpkg wymienił sam siebie: listy jeszcze raz i reszta pakietów" "0 bash-2-x-1 upgrade" \
    "${KOD} $(command ls "${S}/var/lib/pkgtools/packages" | grep bash) $(_migawki)"
_system "bash blad" "grub"; _snap --yes
assert_eq "część pakietów niepobrana: kod 1, znacznik zostaje" "1 tak" "${KOD} $(_znacznik)"
_snap --yes
assert_eq "ponowienie nie robi drugiej migawki, pierwsza zostaje drogą powrotu" "0 upgrade nie" "${KOD} $(_migawki) $(_znacznik)"
assert_true "…ta sprzed pierwszej próby" test -e "${S}/.snapshots/$(_nazwy)/var/lib/pkgtools/packages/bash-1-x-1"
_system "urwane" "grub"; _snap --yes
assert_eq "pakiet wymieniony do połowy: kod 1" "1" "${KOD}"
: > "${S}.log"; _snap --yes
assert_eq "…i odmowa ponowienia, bo slackpkg usunąłby obie wersje" "1 " "${KOD} $(_log)"
assert_contains "…z nazwą migawki" "rollback $(_nazwy)" "${WY}"

echo "=== Ile migawek zostaje ==="
_system "bash"
for i in 1 2 3 4 5 6; do mkdir "${S}/.snapshots/2001-01-0${i}_000000-upgrade"; done
mkdir "${S}/.snapshots/2000-01-01_000000-manual" "${S}/.snapshots/2000-02-01_000000-before-rollback" "${S}/.snapshots/moj-katalog"
_snap --yes
assert_eq "pięć najnowszych; zrobione ręcznie i cudze zostają" \
    "2000-01-01_000000-manual 2001-01-03_000000-upgrade 2001-01-04_000000-upgrade 2001-01-05_000000-upgrade 2001-01-06_000000-upgrade nowa moj-katalog" \
    "$(_nazwy | LC_ALL=C sort | sed '/^200/!s/^2.*-upgrade$/nowa/' | paste -sd' ' -)"
assert_eq "najpierw menu bez nich, potem kasowanie" "menu bez" "$(grep -B1 -m1 'btrfs delete' "${S}.log" | head -1 | cut -c1-8)"
_system "bash"; for i in 1 2 3 4 5; do mkdir "${S}/.snapshots/2099-01-0${i}_000000-upgrade"; done; _snap --yes
assert_eq "zegar się cofnął: właśnie zrobiona migawka zostaje" "1" "$(_nazwy | grep -vc '^2099')"
_system; mkdir "${S}/.snapshots/2001-01-01_000000-upgrade"; echo "/@snapshots/2001-01-01_000000-upgrade" > "${S}.root"
_snap --yes delete 2001-01-01_000000-upgrade
assert_eq "uruchomionej migawki nie da się usunąć" "1 upgrade" "${KOD} $(_migawki)"
echo /@ > "${S}.root"
_snap --yes delete ../boot
assert_eq "nazwa ze ścieżką: odmowa" "1 tak" "${KOD} $([[ -d "${S}/boot" ]] && echo tak)"
_snap delete 2001-01-01_000000-upgrade
assert_eq "bez --yes pusta odpowiedź znaczy nie" "1 upgrade" "${KOD} $(_migawki)"
_snap --yes delete 2001-01-01_000000-upgrade
assert_eq "z --yes usuwa" "0 " "${KOD} $(_migawki)"

echo "=== Wpisy w menu GRUB-a ==="
_system
for i in 2026-01-01_013059-upgrade 2026-01-02_000000-manual 2026-01-03_000000-before-rollback 2026-01-04_000000-upgrade; do
    mkdir -p "${S}/.snapshots/${i}/boot"; ln -s vmlinuz-7.2.11 "${S}/.snapshots/${i}/boot/vmlinuz-generic"
    echo k > "${S}/.snapshots/${i}/boot/vmlinuz-7.2.11"; echo i > "${S}/.snapshots/${i}/boot/initrd-7.2.11.img"
done
: > "${S}/.snapshots/2026-01-04_000000-upgrade/boot/initrd-7.2.11.img"
_menu() { GRUB_FS="${FS:-btrfs}" GRUB_DEVICE_UUID=1 GRUB_DEVICE=/dev/x GRUB_CMDLINE_LINUX="rd.luks.uuid=1 rootflags=subvol=@" pkgdatadir="${S}.lib" \
          sh "${S}/etc/grub.d/43_slackpkg-snapshot" 2>/dev/null; echo "kod $?"; }
menu=$(_menu)
assert_eq "najnowsze na górze; bez initrd nie ma wpisu" \
    "2026-01-03 00:00, replaced by a rollback - Linux 7.2.11|2026-01-02 00:00, made by hand - Linux 7.2.11|2026-01-01 01:30, before an upgrade - Linux 7.2.11" \
    "$(sed -n "s/.*menuentry '\([^']*\)'.*/\1/p" <<< "${menu}" | paste -sd'|' -)"
assert_eq "ostatnie rootflags wskazuje migawkę, bo liczy się ostatnie" "rootflags=subvol=@snapshots/2026-01-01_013059-upgrade" \
    "$(grep -E 'linux.*013059.*root=' <<< "${menu}" | grep -oE 'rootflags=[^ ]+' | tail -1)"
assert_contains "initrd z migawki" "initrd	/@snapshots/2026-01-01_013059-upgrade/boot/initrd-7.2.11.img" "${menu}"
if command -v grub-script-check >/dev/null; then
    sed '$d' <<< "${menu}" > "${T}/menu.cfg"
    assert_true "składnię przyjmuje prawdziwy GRUB" grub-script-check "${T}/menu.cfg"
fi
assert_not_contains "pominięta na życzenie" "013059" "$(SLACKPKG_SNAPSHOT_SKIP="2026-01-01_013059-upgrade" _menu)"
assert_eq "nie btrfs: cisza i kod 0" "kod 0" "$(FS=ext2 _menu)"
rm -r "${S:?}/.snapshots"; mkdir "${S}/.snapshots"
assert_eq "bez migawek: nie ma pustego podmenu" "kod 0" "$(_menu)"

echo "=== Wymiana GRUB-a na partycji EFI ==="
_atrapa mountpoint <<< 'exit 0'
_atrapa blkid <<< 'echo aaaa-1'
_atrapa lsblk <<< 'echo /dev/sda'
_atrapa efibootmgr <<'ATRAPA'
if [[ "$1" == --create ]]; then echo "wpis $*" >> "${S}.log"; else cat "${S}.efi"; fi
ATRAPA
_atrapa grub-install <<'ATRAPA'
echo "$*" >> "${S}.log"; e="${S}/boot/efi/EFI"
echo "zapas przy wymianie: $(cat "${e}/BOOT/BOOTX64.EFI" 2>/dev/null)" >> "${S}.log"
[[ -z "${GRUB_ODMAWIA:-}" ]] || { : > "${e}/Slackware/grubx64.efi"; exit 1; }
mkdir -p "${e}/Slackware"; echo nowy > "${e}/Slackware/grubx64.efi"
ATRAPA
_hak() {
    _system; mkdir -p "${S}/boot/efi/EFI/Slackware"
    if [[ -n "$1" ]]; then echo "$1" > "${S}/boot/efi/EFI/Slackware/grubx64.efi"; fi
    touch "${S}/usr/lib64/grub/x86_64-efi/btrfs.mod"
    printf 'Boot0001* Slackware\tHD(1,GPT,%s,0x800)/File(\\EFI\\Slackware\\grubx64.efi)\n' "${WPIS:-aaaa-1}" > "${S}.efi"
    KOD=0; sh "${SYSTEM}/grub-install-slackware.sh" >/dev/null 2>&1 || KOD=$?
    ZAPAS=$(cat "${S}/boot/efi/EFI/BOOT/BOOTX64.EFI" 2>/dev/null) || ZAPAS=""
}
_hak stary
assert_eq "zapas: na czas wymiany stary program, po niej nowy" "0 nowy 1" "${KOD} ${ZAPAS} $(_ile 'zapas przy wymianie: stary')"
assert_contains "moduły menu są w samym programie, ale tylko te, które GRUB ma" "--modules=normal btrfs" "$(cat "${S}.log")"
assert_eq "grub-install czyta to ustawienie tylko stąd" "1" "$(grep -c '^GRUB_ENABLE_CRYPTODISK=y$' "${S}/etc/default/grub")"
assert_eq "wpis EFI jest: bez nowego" "0" "$(_ile '^wpis')"
_hak ""
assert_eq "pierwsza instalacja" "0 nowy" "${KOD} ${ZAPAS}"
export GRUB_ODMAWIA=1; _hak stary; unset GRUB_ODMAWIA
assert_eq "nieudana wymiana: kod 1, zapas działa" "1 stary" "${KOD} ${ZAPAS}"
WPIS=bbbb-2 _hak stary
assert_contains "wpis EFI na inną partycję: dodaje własny" "wpis --create --disk /dev/sda --part 1 --label Slackware --loader \\EFI\\Slackware\\grubx64.efi" "$(cat "${S}.log")"

finish
