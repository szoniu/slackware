#!/usr/bin/env bash
# tests/test_snapshots.sh — slackpkg-snapshot, wpisy w menu, wymiana GRUB-a, pilnowane ustawienia
#
# Prawdziwe skrypty z data/system na katalogu udającym system (${S}). Zaślepione są
# tylko polecenia systemu; btrfs robi "migawkę" przez kopię. Zachowanie slackpkg i
# jego kody (20: nic do zrobienia, 50: wymienił sam siebie, 0 także przy braku
# serwera, złym podpisie, cudzej blokadzie i Ctrl+C) przepisane z wersji 16.0.1. Całość w maszynie: tests/e2e/aktualizacja.sh.
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs
DRY_RUN=0
SYSTEM="${DATA_DIR}/system"
ATRAPY="${T:?}/atrapy"; mkdir -p "${ATRAPY}"; PATH="${ATRAPY}:${PATH}"
# Pusta S nie może zamienić ${S}/boot w /boot
_atrapa() { { printf '#!/usr/bin/env bash\n: "${S:?}"\n'; cat; } > "${ATRAPY}/$1"; chmod +x "${ATRAPY}/$1"; }

_atrapa findmnt <<'ATRAPA'
case "$*" in
    "-nro FSROOT -M /")           cat "${S}.root" ;;
    "-nro FSROOT -M /.snapshots") cat "${S}.snapshots" ;;
    "-nro SOURCE -M /")           echo "/dev/mapper/cryptroot[/@]" ;;
    "-nro SOURCE -M "*)           echo /dev/sda1 ;;
esac
ATRAPA
_atrapa btrfs <<'ATRAPA'
[[ "$2" == list ]] || echo "btrfs $2 ${*: -1}" >> "${S}.log"
case "$2" in
    list)     sed 's/^/ID 300 gen 9 top level 256 path /' "$4/.wewnatrz" 2>/dev/null || true ;;
    snapshot) [[ -z "${BRAK_MIEJSCA:-}" ]] || exit 1
              mkdir "$4"; ( cd "${3:?}" && tar -cf - --exclude=./.snapshots . ) | tar -C "$4" -xf - ;;
    delete)   [[ "$3" == "${S}/.snapshots/"* ]] && rm -r "$3" ;;
esac
ATRAPA
# Menu jak z 10_linux i 43_slackpkg-snapshot: wpis systemu, potem migawki
_atrapa grub-mkconfig <<'ATRAPA'
echo "menu${SLACKPKG_SNAPSHOT_SKIP:+ bez ${SLACKPKG_SNAPSHOT_SKIP}}" >> "${S}.log"
[[ -z "${ZLE_MENU:-}" || $(grep -c ^menu "${S}.log") -lt ${ZLE_MENU} ]] || exit 1
v=$(readlink "${S}/boot/vmlinuz-generic")
{ if [[ -n "${OBCY_WPIS:-}" ]]; then printf "menuentry 'Windows' {\n\tchainloader /EFI/Microsoft/Boot/bootmgfw.efi\n}\n### BEGIN /etc/grub.d/10_linux ###\n"; fi
  if [[ -e "${S}/boot/${v}" ]]; then
      printf "menuentry 'x' {\n\tlinux\t/@/boot/%s root=UUID=1 ro\n\tinitrd\t%s/@/boot/initrd-%s.img\n}\n" "${v}" "${MIKROKOD:-}" "${v#vmlinuz-}"
  fi
  GRUB_FS=btrfs GRUB_DEVICE_UUID=1 GRUB_DEVICE=/dev/x pkgdatadir="${S}.lib" sh "${S}/etc/grub.d/43_slackpkg-snapshot" 2>/dev/null; } > "$2"
ATRAPA
_atrapa lsinitrd <<'ATRAPA'
grep -q zepsuty "$1" && exit 1
printf -- '-rwxr-xr-x 1 root root 1 Jan 1 init\nusr/lib/dracut/hooks/mount/99-mount-root.sh\n'
for p in sbin/cryptroot-ask usr/sbin/cryptsetup etc/crypttab boot/luks-keyfile; do
    grep -q "bez ${p##*/}" "$1" || printf -- '-r 1 root root 1 Jan 1 %s\n' "$p"
done
ATRAPA
_atrapa geninitrd <<'ATRAPA'
echo geninitrd >> "${S}.log"
[[ -n "${INITRD_NIE_DO_NAPRAWY:-}" ]] || echo dobry > "${S}/boot/initrd-$(readlink "${S}/boot/vmlinuz-generic" | sed 's/vmlinuz-//').img"
ATRAPA
_atrapa uname <<< 'if [[ "$*" == -r ]]; then cat "${S}.uname"; else exec /usr/bin/uname "$@"; fi'
# Atrapa programu zawiera to, co wypisałby o nim prawdziwy ldd (postać z glibc 2.44).
# O obcej wersji symbolu ldd mówi na stderr, o brakującym pliku na stdout.
_atrapa ldd <<< 'echo "ldd ${1#"${S}"}" >> "${S}.ldd"; grep "required by" "$1" >&2; grep -v "required by" "$1"'
_atrapa df <<< 'echo x; echo "x x x ${WOLNE:-90000000} x x"'
_atrapa hak <<'ATRAPA'
echo grub-install >> "${S}.log"
[[ -n "${GRUB_ODMAWIA:-}" ]] && exit 1
echo grub > "${S}/boot/efi/EFI/Slackware/grubx64.efi"
rm -r "${S}/boot/grub/x86_64-efi"; cp -r "${S}/usr/lib64/grub/x86_64-efi" "${S}/boot/grub/"
echo "$(sha256sum < "${S}/boot/efi/EFI/Slackware/grubx64.efi" | cut -d' ' -f1) ten-start" > "${S}/boot/grub/x86_64-efi/slackware-loader"
ATRAPA
# Prawdziwy trzyma prośbę, dopóki działa jego polecenie; tu wystarczy zapis i chwila życia
_atrapa elogind-inhibit <<'ATRAPA'
echo "$*" >> "${S}.czuwa"; echo $$ > "${S}.czuwa-pid"; while [[ $1 == --* ]]; do shift; done; exec "$@"
ATRAPA
# slackpkg według scenariusza: każda linia pliku .plan to jeden przebieg z instalacją
_atrapa slackpkg <<'ATRAPA'
nic=0; for a in "$@"; do [[ "${a}" != -default_answer=n ]] || nic=1; done
c="${*: -1}"; echo "slackpkg $c$([[ ${nic} -eq 1 ]] && echo ' (próba)')" >> "${S}.log"
P="${S}/var/lib/pkgtools/packages"
if [[ -e "${S}.blokada" ]]; then echo "Another instance of slackpkg is running."; exit 0; fi
if [[ "$c" == update ]]; then
    case "${SERWER:-}" in
        milczy)  echo "Error downloading from x."; exit 0 ;;
        podpis)  echo "ERROR: Verification of the gpg signature on CHECKSUMS.md5"; exit 0 ;;
        bezzmian) echo "No changes in ChangeLog.txt between your last update and now."; exit 0 ;;
    esac
    printf 'PACKAGE NAME:  bash-2-x-1.txz\nPACKAGE SIZE (compressed):  %s K\nPACKAGE NAME:  inny-1-x-1.txz\nPACKAGE SIZE (compressed):  99999999 K\n' "${ROZMIAR:-100}" > "${S}/var/lib/slackpkg/PACKAGES.TXT"
    echo "Formatting lists to slackpkg style..."; cat "${S}.lista" > "${S}/var/lib/slackpkg/pkglist" 2>/dev/null || echo lista > "${S}/var/lib/slackpkg/pkglist"; exit 0
fi
[[ -s "${S}/var/lib/slackpkg/pkglist" ]] || { echo "no lists"; exit 1; }
if [[ "$c" == install-new ]]; then
    [[ -s "${S}.nowe" ]] || exit 20
    if [[ ${nic} -eq 1 ]]; then cat "${S}.nowe"; echo "Do you wish to install selected packages (Y/n)? n"; exit 0; fi
    rm "${S}.nowe"; exit 0
fi
[[ -s "${S}.plan" ]] || exit 20
if [[ ${nic} -eq 1 ]]; then
    [[ -z "${ZEPSUTA_BAZA:-}" ]] || { echo "You have a broken /var/log/packages"; exit 0; }
    printf 'bash-2-x-1.txz\n\nTotal package(s): 1\n\nDo you wish to upgrade selected packages (Y/n)? n\n'; exit 0
fi
grep '^GENERATOR=' "${S}/etc/default/geninitrd" > "${S}.generator"
krok=$(head -1 "${S}.plan"); sed -i 1d "${S}.plan"; kod=0
for k in ${krok}; do echo "Upgrading ${k}"; sleep 0.02; case "$k" in
    zet)     mv "$P"/Zet-1-x-1 "$P/Zet-2-x-1" ;;
    jadro)   rm "${S}"/boot/{vmlinuz,initrd}-7.2.11*; echo k > "${S}/boot/vmlinuz-7.3.11"; echo "${INITRD:-dobry}" > "${S}/boot/initrd-7.3.11.img"
             ln -sf vmlinuz-7.3.11 "${S}/boot/vmlinuz-generic"; mv "${S}"/lib/modules/7.2.11 "${S}/lib/modules/7.3.11"
             mv "$P"/kernel-generic-7.2.11-x86_64-1 "$P/kernel-generic-7.3.11-x86_64-1" ;;
    grub)    echo nowy > "${S}/usr/lib64/grub/x86_64-efi/normal.mod"; mv "$P"/grub-1-x-1 "$P/grub-2-x-1" ;;
    sam)     rm "${S}/var/lib/slackpkg/pkglist"; mv "$P"/slackpkg-1-x-1 "$P/slackpkg-2-x-1"; kod=50 ;;
    urwane)  mv "$P"/bash-1-x-1 "$P/bash-1-x-1-upgraded-2026-12-29,01:00:00"; touch "$P/bash-2-x-1" ;;
    bash)    mv "$P"/bash-1-x-1 "$P/bash-2-x-1" ;;
    blad)    kod=1 ;;
    ucięte)  printf 'PACKAGE NAME: bash-2\nFILE LIST:\n./\nusr/bin/jest\nusr/bin/nie-ma\ndev/tty\netc/x.new\nlib64/incoming/y\nvar/lib/rpm/tmp/Packages\n' > "$P/bash-2-x-1"
             mkdir -p "${S}/usr/bin"; echo x > "${S}/usr/bin/jest" ;;
    zerowe)  printf 'PACKAGE NAME: bash-2\nFILE LIST:\n./\netc/moze-byc-pusty\nusr/lib64/libx.so.1.2\n' > "$P/bash-2-x-1"
             mkdir -p "${S}/usr/lib64"; touch "${S}/etc/moze-byc-pusty" "${S}/usr/lib64/libx.so.1.2" ;;
    bezmod)  rm -r "${S}"/lib/modules/* ;;
    bezjadra) rm "${S}"/boot/vmlinuz-7* ;;
    usluga)  sleep 30 > /dev/null 2>&1 < /dev/null & echo $! > "${S}.pid" ;;
    pusty)   printf 'PACKAGE NAME: bash-2\nFILE LIST:\n' > "$P/bash-2-x-1" ;;
    ctrlc)   kill -INT 0; sleep 0.1; exit 0 ;;
    prad)    kill -KILL 0 ;;
    blokada) touch "${S}.blokada" ;;
    nie)     ;;
esac; done
exit "${kod}"
ATRAPA
# Co zostanie po odcięciu zasilania: stan znacznika przy ostatnim zapisie na dysk
_atrapa sync <<< 'if [[ -n "${CTRLC_PRZY_ZNACZNIKU:-}" && "$*" == *unfinished ]]; then trap : INT; kill -INT 0; exit "${CTRLC_PRZY_ZNACZNIKU}"; fi
if [[ -e "${S}/var/lib/slackpkg-snapshot/unfinished" ]]; then echo jest; else echo nie; fi > "${S}.na-dysku"'
export S

# _system [plan…] — świeży system; każdy argument to jeden przebieg slackpkg
_system() {
    S=$(mktemp -d "${T}/sys.XXXXXX"); export SLACKPKG_SNAPSHOT_ROOT="${S:?}" SYS_ROOT="${S:?}"
    local p
    mkdir -p "${S}"/{.snapshots,run,boot/grub/x86_64-efi,usr/lib64/grub/x86_64-efi,lib/modules/7.2.11,etc/default/grub.d,var/log} \
        "${S}"/var/lib/{pkgtools/packages,slackpkg} "${S}"/boot/efi/EFI/{Slackware,BOOT} "${S}.lib"
    echo grub | tee "${S}/boot/efi/EFI/Slackware/grubx64.efi" > "${S}/boot/efi/EFI/BOOT/BOOTX64.EFI"
    for p in bash-1-x-1 grub-1-x-1 slackpkg-1-x-1 kernel-generic-7.2.11-x86_64-1; do printf 'PACKAGE NAME: %s\nFILE LIST:\n./\netc/\n' "${p}" > "${S}/var/lib/pkgtools/packages/${p}"; done
    echo /@ > "${S}.root"; echo /@snapshots > "${S}.snapshots"; : > "${S}.log"
    printf '%s\n' "$@" | sed '/^$/d' > "${S}.plan"
    echo k > "${S}/boot/vmlinuz-7.2.11"; echo dobry > "${S}/boot/initrd-7.2.11.img"; ln -s vmlinuz-7.2.11 "${S}/boot/vmlinuz-generic"
    echo 7.2.11 > "${S}.uname"
    echo stary | tee "${S}/boot/grub/x86_64-efi/normal.mod" > "${S}/usr/lib64/grub/x86_64-efi/normal.mod"
    echo "$(sha256sum < "${S}/boot/efi/EFI/Slackware/grubx64.efi" | cut -d' ' -f1) dawny-start" > "${S}/boot/grub/x86_64-efi/slackware-loader"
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
# Własna grupa procesów: Ctrl+C z planu trafia w polecenie, a nie w test
_snap() { KOD=0; WY=$(setsid --wait "${S}/usr/local/sbin/slackpkg-snapshot" "$@" 2>&1 < /dev/null) || KOD=$?; }
# _odpowiedz <odpowiedzi> [argumenty] — jak _snap, ale ktoś odpowiada na pytania
_odpowiedz() { local o="$1"; shift; KOD=0; WY=$(printf '%b' "${o}" | PAGER="cat" setsid --wait "${S}/usr/local/sbin/slackpkg-snapshot" "$@" 2>&1) || KOD=$?; }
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
    "slackpkg update (próba)|slackpkg install-new (próba)|slackpkg upgrade-all (próba)|btrfs snapshot|menu|slackpkg install-new|slackpkg upgrade-all|slackpkg install-new (próba)|slackpkg upgrade-all (próba)|geninitrd|menu" \
    "$(sed 's/^\(btrfs snapshot\).*/\1/' "${S}.log" | paste -sd'|' -)"
M=$(_nazwy)
assert_true "w migawce stare jądro z initrd" test -s "${S}/.snapshots/${M}/boot/initrd-7.2.11.img"
assert_true "…i baza pakietów sprzed zmiany" test -e "${S}/.snapshots/${M}/var/lib/pkgtools/packages/bash-1-x-1"
assert_false "…bez znacznika przerwanej aktualizacji" test -e "${S}/.snapshots/${M}/var/lib/slackpkg-snapshot/unfinished"
assert_eq "znacznik zdjęty, także na dysku" "nie nie" "$(_znacznik) $(cat "${S}.na-dysku")"
assert_contains "mówi o nowym jądrze" "Linux 7.2.11 was replaced by 7.3.11" "${WY}"
assert_contains "…i jak wrócić" "slackpkg-snapshot rollback ${M}" "${WY}"
assert_contains "wpis migawki: jej jądro" "linux	/@snapshots/${M}/boot/vmlinuz-7.2.11 root=UUID=1 ro" "$(cat "${S}/boot/grub/grub.cfg")"
assert_eq "ustawienia pakietów przywrócone, zanim nowe jądro zbuduje initrd" "GENERATOR=dracut 1" "$(cat "${S}.generator") $(grep -c '^GRUB_ENABLE_CRYPTODISK=y$' "${S}/etc/default/grub")"

assert_contains "w trakcie komputer nie zaśnie ani się nie wyłączy z pulpitu" "--mode=block --what=sleep:idle:shutdown:handle-lid-switch" "$(cat "${S}.czuwa")"
sleep 1.5; assert_false "…a prośba kończy się razem z poleceniem" kill -0 "$(cat "${S}.czuwa-pid")"
kill "$(cat "${S}.czuwa-pid")" 2>/dev/null || true    # gdy test padł, nic po nim nie zostaje

echo "=== To, co właściciel dodał sam ==="
# Pakiet jądra buduje initrd w połowie wymiany, z mieszanki starych i nowych bibliotek
_system "bash"; _snap --yes
assert_eq "jądro bez zmian: initrd nie jest budowany bez potrzeby" "0 0" "${KOD} $(_ile geninitrd)"
_system "jadro"; OBCY_WPIS=1 _snap --yes
assert_eq "własny wpis w menu przed systemem: aktualizacja przechodzi" "0 nie" "${KOD} $(_znacznik)"
_system "jadro"; printf 'dane UUID=2 /root/dane.key luks\ncryptroot UUID=1 /boot/luks-keyfile luks\n' > "${S}/etc/crypttab"; _snap --yes
assert_eq "drugi zaszyfrowany dysk w crypttab przed systemowym: jego klucza w initrd nie szuka" "0 nie" "${KOD} $(_znacznik)"

_system "jadro"; INITRD_NIE_DO_NAPRAWY=1 _snap --yes
assert_eq "nowy initrd się nie zbudował, a stary wygląda dobrze: to nie sukces" "1 tak" "${KOD} $(_znacznik)"
assert_contains "…i to widać" "could not be built again, it is still the one from the middle of the upgrade" "${WY}"
_system "jadro blad" "bash"; _snap --yes; pierwszy="${KOD} $(_ile geninitrd)"; _snap --yes
assert_eq "aktualizacja na dwa razy: initrd powstaje jeszcze raz, gdy wszystko jest nowe" "1 1, 0 2" "${pierwszy}, ${KOD} $(_ile geninitrd)"

echo "=== Nie ma czego albo jak aktualizować ==="
_system; _snap --yes
assert_false "nic do zrobienia: bez wstrzymywania snu" test -e "${S}.czuwa"
assert_eq "nic nowego: bez migawki" "0 There is nothing to upgrade. " "${KOD} $(tail -1 <<< "${WY}") $(_migawki)"
_system "bash"; echo "stara lista" > "${S}/var/lib/slackpkg/pkglist"; export SERWER=milczy; _snap --yes; unset SERWER
assert_eq "serwer nie odpowiada, choć slackpkg kończy z 0: stop bez migawki" "1 " "${KOD} $(_migawki)"
_system "bash"; echo "stara lista" > "${S}/var/lib/slackpkg/pkglist"; export SERWER=podpis; _snap --yes; unset SERWER
assert_eq "zły podpis list, a stare są: błąd, a nie 'nic nowego'" "1 " "${KOD} $(_migawki)"
_system; echo "lista" > "${S}/var/lib/slackpkg/pkglist"; export SERWER=bezzmian; _snap --yes; unset SERWER
assert_eq "serwer bez zmian to nie błąd" "0 There is nothing to upgrade." "${KOD} $(tail -1 <<< "${WY}")"
_system "bash"; touch "${S}.blokada"; _snap --yes
assert_eq "inny slackpkg działa (kod 0): stop bez migawki" "1 " "${KOD} $(_migawki)"
_system "bash"; export WOLNE=2000000; _snap --yes
assert_eq "miejsca dość" "0" "${KOD}"
_system "bash"; ROZMIAR=400000 _snap --yes; unset WOLNE
assert_eq "za mało miejsca na te pakiety: stop, zanim cokolwiek ruszy" "1  the upgrade needs about 2195 MiB, but only 1953 MiB are free" \
    "${KOD} $(_migawki) $(grep -o 'the upgrade needs.*are free' <<< "${WY}")"
_system "nie"; _snap --yes
assert_eq "slackpkg niczego nie wymienił: migawka znika, znacznika nie ma" "0  nie" "${KOD} $(_migawki) $(_znacznik)"

echo "=== Pytania ==="
_system "bash"; _snap
assert_eq "zerwane połączenie przy pytaniu: brak odpowiedzi to nie zgoda" "0  0" "${KOD} $(_migawki) $(_ile 'upgrade-all$')"
_system "bash"; _odpowiedz 'n\n'
assert_eq "odpowiedź nie: ani migawki, ani zmian" "0  0" "${KOD} $(_migawki) $(_ile 'upgrade-all$')"
_system "bash"; _odpowiedz 'y\n'
assert_eq "odpowiedź tak" "0 upgrade bash-2-x-1" "${KOD} $(_migawki) $(command ls "${S}/var/lib/pkgtools/packages" | grep bash)"
assert_contains "…po obejrzeniu listy" "  bash-2-x-1.txz" "${WY}"
_system "bash"; echo gra-1-x-1.txz > "${S}.nowe"; _odpowiedz 'y\nn\n'
assert_eq "nowe pakiety odrzucone, reszta tak: to nie błąd" "0 nie 0" "${KOD} $(_znacznik) $(_ile 'install-new$')"
echo grub > "${S}.plan"; _odpowiedz 'y\nn\n'
assert_eq "…więc następna aktualizacja ma własną migawkę" "0 upgrade upgrade" "${KOD} $(_migawki)"
_system; echo gra-1-x-1.txz > "${S}.nowe"; _odpowiedz 'n\n'
assert_eq "same nowe pakiety, odrzucone: nic się nie dzieje" "0 " "${KOD} $(_migawki)"
_system; echo gra-1-x-1.txz > "${S}.nowe"; _odpowiedz 'y\n'
assert_eq "same nowe pakiety, przyjęte" "1" "$(_ile 'install-new$')"
_system "bash"; export BRAK_MIEJSCA=1; _snap --yes; unset BRAK_MIEJSCA
assert_eq "nieudana migawka: pakiety nietknięte" "1 0" "${KOD} $(_ile 'upgrade-all$')"
_system "bash"; chmod 644 "${S}/etc/grub.d/43_slackpkg-snapshot"; : > "${S}/etc/grub.d/43_slackpkg-snapshot"; _snap --yes
assert_eq "menu powstaje, ale bez migawki: to samo" "1 0 " "${KOD} $(_ile 'upgrade-all$') $(_migawki)"
_system "bash"; export ZLE_MENU=1; _snap --yes; unset ZLE_MENU
assert_eq "migawka, której nie ma w menu: pakiety nietknięte, migawka usunięta" "1 0 " "${KOD} $(_ile 'upgrade-all$') $(_migawki)"
_system "bash"; echo "/@snapshots/2026-01-01_000000-upgrade" > "${S}.root"; _snap --yes
assert_eq "system uruchomiony z migawki: odmowa" "1 " "${KOD} $(_log)"
_snap --yes create
assert_eq "…także ręcznej migawki, bo menu byłoby nie to, które czyta GRUB" "1 " "${KOD} $(_migawki)"
_system "bash"; export ZEPSUTA_BAZA=1; _snap --yes; unset ZEPSUTA_BAZA
assert_eq "slackpkg widzi zepsutą bazę: stop bez migawki" "1 " "${KOD} $(_migawki)"

echo "=== Kontrola po aktualizacji ==="
_system "jadro"; export INITRD=zepsuty; _snap --yes
assert_eq "zepsuty initrd: budowany jeszcze raz" "0 1" "${KOD} $(_ile geninitrd)"
for p in luks-keyfile crypttab cryptroot-ask cryptsetup; do
    _system "jadro"; export INITRD="bez ${p}"; _snap --yes
    assert_eq "initrd bez ${p}: budowany jeszcze raz" "0 1" "${KOD} $(_ile geninitrd)"
done
_system "jadro"; export INITRD=zepsuty INITRD_NIE_DO_NAPRAWY=1; _snap --yes; unset INITRD INITRD_NIE_DO_NAPRAWY
assert_eq "nie do naprawienia: kod 1, znacznik i migawka zostają" "1 upgrade tak" "${KOD} $(_migawki) $(_znacznik)"
assert_contains "…i mówi, dokąd wrócić" "THE SYSTEM MAY NOT START. Go back with: slackpkg-snapshot rollback $(_nazwy)" "${WY}"
_system "jadro bezjadra"; _snap --yes
assert_eq "nie ma jądra: kod 1" "1 tak" "${KOD} $(_znacznik)"
_system "jadro bezmod"; _snap --yes
assert_eq "jądro bez modułów: kod 1" "1 tak" "${KOD} $(_znacznik)"
_system "jadro"; export ZLE_MENU=2; _snap --yes; unset ZLE_MENU
assert_eq "po aktualizacji menu się nie udaje, stare wskazuje dawne jądro: kod 1" "1 tak" "${KOD} $(_znacznik)"
assert_contains "…i to widać" "names a kernel or an initrd that is not there" "${WY}"
_system "jadro"; export MIKROKOD="/@/boot/intel-ucode.cpio "; echo m > "${S}/boot/intel-ucode.cpio"; _snap --yes
assert_eq "mikrokod przed initrd: w porządku" "0 nie" "${KOD} $(_znacznik)"
_system "jadro"; _snap --yes; unset MIKROKOD
assert_eq "…a gdy go nie ma, GRUB na nim stanie: kod 1" "1 tak" "${KOD} $(_znacznik)"
assert_contains "…i to widać" "names a kernel or an initrd that is not there" "${WY}"
_system "grub"; _snap --yes
assert_eq "nowy GRUB, a skrypt pakietu go nie zainstalował: instaluje" "0 1" "${KOD} $(_ile grub-install)"
_system "grub"; export GRUB_ODMAWIA=1; _snap --yes; unset GRUB_ODMAWIA
assert_eq "…a gdy się nie da: kod 1" "1" "${KOD}"
_system "bash"; _snap --yes
assert_eq "GRUB bez zmian: nie rusza partycji EFI" "0" "$(_ile grub-install)"

_system "urwane sam" "grub"; _snap --yes
assert_eq "po urwanym pakiecie slackpkg nie rusza drugi raz, bo zatarłby ślad" "1 1" "${KOD} $(_ile 'upgrade-all$')"
_system "bash"; touch "${S}/var/lib/pkgtools/packages/bash-0-x-1-upgraded-2026-12-29,01:00:00"; _snap --yes
assert_eq "urwany pakiet po zwykłym slackpkg, bez naszego znacznika: odmowa" "1 " "${KOD} $(_log)"
_system "ucięte"; _snap --yes
assert_eq "pełny dysk: installpkg ukrywa błąd, ale plików pakietu nie ma" "1 tak" "${KOD} $(_znacznik)"
assert_eq "…z nazwą tego, którego brakuje naprawdę, i żadnego innego" "for example: usr/bin/nie-ma" "$(grep -o 'for example: .*' <<< "${WY}" | head -1)"
_system "zerowe"; _snap --yes
assert_eq "biblioteka ucięta do zera; pusty plik ustawień to nie błąd" "1 for example: usr/lib64/libx.so.1.2 (empty)" "${KOD} $(grep -o 'for example: .*' <<< "${WY}")"
if locale -a 2>/dev/null | grep -qi 'pl_PL.utf'; then
    # W C wielkie litery są przed małymi, po polsku nie: po zmianie Zet wszystko dalej uchodziłoby za nowe
    _system "zet"; printf 'PACKAGE NAME: grub\nFILE LIST:\n./\nusr/doc/skasowany-dawno\n' > "${S}/var/lib/pkgtools/packages/grub-1-x-1"
    printf 'PACKAGE NAME: Zet\nFILE LIST:\n./\netc/\n' > "${S}/var/lib/pkgtools/packages/Zet-1-x-1"
    LC_ALL=pl_PL.UTF-8 _snap --yes
    assert_eq "w języku systemu: plik dawno usunięty ze starego pakietu to nie alarm" "0" "${KOD}"
fi
_system "pusty"; _snap --yes
assert_eq "pakiet ucięty tak, że nie ma nawet spisu plików" "1 for example: anything of bash-2-x-1" "${KOD} $(grep -o 'for example: .*' <<< "${WY}")"
_system "bash"; echo urwany > "${S}/boot/efi/EFI/Slackware/grubx64.efi"; _snap --yes
assert_eq "program GRUB-a urwany: instaluje jeszcze raz" "0 1" "${KOD} $(_ile grub-install)"

_system "bash"; PACKAGE_SET=minimal snapshots_setup >/dev/null 2>&1; _snap --yes
assert_eq "krótka lista: polecenie słucha INSTALL_NEW=no" "0 0" "${KOD} $(_ile install-new)"
_system "bash usluga" "grub"; _snap --yes; _snap --yes; kill "$(cat "${S}.pid")"
assert_eq "usługa uruchomiona przez skrypt pakietu nie trzyma blokady" "0" "${KOD}"
_system "bash"; ( umask 077; exec 8>> "${S}/run/slackpkg-snapshot.lock"; flock 8; _snap --yes; echo "${KOD} ${WY##*: }" ) > "${T}/zajete"
assert_eq "dwa naraz: drugi odmawia" "1 it is already running" "$(cat "${T}/zajete")"

_system "jadro"; rm "${S}/etc/geninitrd.d/pre-install/10-slackware-installer.sh"; export INITRD=zepsuty; _snap --yes; unset INITRD
assert_eq "właściciel usunął plik pilnujący i ma inny generator: aktualizuje się, a zawartości initrd nie oceniamy" "0 0 GENERATOR=mkinitrd" "${KOD} $(_ile geninitrd) $(cat "${S}/etc/default/geninitrd")"

echo "=== Programy spoza dystrybucji ==="
# _obcy <pakiet> <plik> <co wypisze o nim ldd> — zainstalowany program, którego nie ma w spisie Slackware
_obcy() {
    local spis="${S:?}/var/lib/pkgtools/packages/$1"
    [[ -e "${spis}" ]] || printf 'PACKAGE NAME: %s\nFILE LIST:\n./\nusr/\n' "$1" > "${spis}"
    echo "$2" >> "${spis}"; mkdir -p "${S}/${2%/*}"; printf '%b\n' "$3" > "${S}/$2"
}
# _spis — listy slackpkg po aktualizacji: pełna nazwa jest szóstym polem
_spis() {
    local p
    for p in bash-2-x-1 grub-1-x-1 slackpkg-1-x-1 kernel-generic-7.2.11-x86_64-1 wrocil-3-x-1; do echo "slackware64 ${p%-*-*-*} 1 x 1 ${p} ./slackware64/a txz"; done > "${S}.lista"
}
# _lista [początek zdania] — pakiety wymienione pod nim
_lista() { sed -n "/^${1:-These packages}/,/^[BU]/p" <<< "${WY}" | grep '^  ' | sed 's/^  //' | paste -sd'|' -; }
DOBRY='\tlinux-vdso.so.1 (0x1)\n\tlibc.so.6 => /lib64/libc.so.6 (0x2)'
_system "bash"; _spis; _obcy dotf-dobry-1-x86_64-1dotf usr/bin/dobry "${DOBRY}"; _snap --yes
assert_eq "wszystko się uruchamia: ani słowa" "0 " "${KOD} $(_lista)"
assert_not_contains "…naprawdę" "not from Slackware" "${WY}"
_system "bash"; _spis
_obcy edytor-3-x86_64-1abc usr/bin/edytor "/usr/bin/edytor: /usr/lib64/libfoo.so.1: version \`FOO_2.0' not found (required by /usr/bin/edytor)\n${DOBRY}"
_obcy gra-1-x86_64-1_SBo usr/games/gra "\tlibicuuc.so.78 => not found"
_obcy gra-1-x86_64-1_SBo usr/bin/gra "\tlibicuuc.so.78 => not found\n\tlibicudata.so.78 => not found\n${DOBRY}"
_obcy gra-1-x86_64-1_SBo usr/bin/gra-ustawienia "\tlibicuuc.so.78 => not found"
_obcy sama-biblioteka-1-x86_64-1_SBo usr/lib64/libsama.so.1.2 "\tlibjxl.so.0.12 => not found"
_obcy pod-local-1-x86_64-1_SBo usr/local/sbin/polokalny "\tlibjxl.so.0.12 => not found"
_obcy wtyczka-1-x86_64-1_SBo usr/lib64/wtyczka/plugin.so "\tlibobok.so => not found"
_obcy wtyczka-1-x86_64-1_SBo usr/libexec/wtyczka/program "\tlibobok.so => not found"
_obcy skrypt-1-noarch-1_SBo usr/bin/skrypt "\tnot a dynamic executable"
_obcy bash-2-x-1 usr/bin/swoj "\tlibnie-nasza-sprawa.so.1 => not found"
rm "${S}/var/lib/pkgtools/packages/bash-2-x-1"; _snap --yes
assert_eq "brak biblioteki i obca wersja: pakiet, a przy nim, czego mu brakuje; aktualizacja jest udana" \
    "0 nie edytor-3-x86_64-1abc: libfoo.so.1 (FOO_2.0)|gra-1-x86_64-1_SBo: libicudata.so.78 libicuuc.so.78|pod-local-1-x86_64-1_SBo: libjxl.so.0.12|sama-biblioteka-1-x86_64-1_SBo: libjxl.so.0.12" \
    "${KOD} $(_znacznik) $(_lista)"
assert_eq "pakiety z dystrybucji nie są oglądane, jest ich prawie 2000" "0" "$(grep -c swoj "${S}.ldd")"
assert_contains "lista zostaje w dzienniku, bo ekran mógł zniknąć" "gra-1-x86_64-1_SBo: libicudata.so.78" "$(cat "${S}/var/log/slackpkg-snapshot.log")"
: > "${S}.log"; _snap --yes
assert_eq "nic nowego, a programy dalej zepsute: lista jeszcze raz, bez migawki" "0 4 upgrade" "${KOD} $(_lista | tr '|' '\n' | wc -l) $(_migawki)"
for x in "bash blad:--yes" "nie:--yes" "bash:"; do    # część pakietów niepobrana; nic nie wymienione; odmowa właściciela
    _system "${x%:*}"; _spis; _obcy gra-1-x86_64-1_SBo usr/bin/gra "\tlibx.so.1 => not found"; _snap ${x##*:}
    assert_eq "lista także przy innym zakończeniu (plan: ${x})" "gra-1-x86_64-1_SBo: libx.so.1" "$(_lista)"
done
_system "bash"; _spis
printf 'kde/kcalutils-26.08.3-x86_64-2.txz:  Removed.\nl/gtk+-1-x86_64-1.txz:  Removed.\nx/wrocil-3-x-1.txz:  Added.\nl/wrocil-1-x-1.txz:  Removed.\nkde/inny-2-x86_64-1.txz:  Upgraded.\n' > "${S}/var/lib/slackpkg/ChangeLog.txt"
for p in kcalutils-26.08.2-x86_64-1 gtk+-1-x86_64-9_SBo inny-1-x86_64-1 wrocil-2-x-1; do _obcy "${p}" "usr/lib64/lib${p%%-*}.so.6" "\tlibKPim6.so.6 => not found"; done; _snap --yes
assert_eq "pakiet usunięty ze Slackware i osierocony: osobno, z inną radą" "0 kcalutils-26.08.2-x86_64-1: libKPim6.so.6" "${KOD} $(_lista "Slackware has dropped")"
assert_eq "…a ze znacznikiem kogoś innego, bez wzmianki o usunięciu albo przywrócony: do przebudowania" \
    "gtk+-1-x86_64-9_SBo: libKPim6.so.6|inny-1-x86_64-1: libKPim6.so.6|wrocil-2-x-1: libKPim6.so.6" "$(_lista)"
_system "bash"; _obcy gra-1-x86_64-1_SBo usr/bin/gra "\tlibx.so.1 => not found"; _snap --yes
assert_eq "lista slackpkg w nieznanej postaci: cisza, a nie cała dystrybucja jako obca" "0 nie" \
    "${KOD} $(if [[ -e "${S}.ldd" || "${WY}" == *"not from Slackware"* ]]; then echo tak; else echo nie; fi)"

echo "=== Przerwane i nieudane ==="
_system "bash ctrlc" "grub"; _snap --yes
assert_eq "Ctrl+C w trakcie (slackpkg kończy z 0): kod 1, nic więcej nie rusza" "1 tak 1" "${KOD} $(_znacznik) $(_ile 'upgrade-all$')"
assert_contains "…i droga powrotu" "THE UPGRADE WAS CUT OFF" "${WY}"
: > "${S}.log"; _snap --yes
assert_eq "…ponowienie odmawia" "1 " "${KOD} $(_log)"
for kod in 130 0; do
    _system "bash"; echo gra-1-x-1.txz > "${S}.nowe"; export CTRLC_PRZY_ZNACZNIKU="${kod}"; _snap --yes; unset CTRLC_PRZY_ZNACZNIKU
    assert_eq "Ctrl+C przy zapisie znacznika (sync: ${kod}): ani znacznika, ani migawki, ani zmian" "1  nie 0 0" "${KOD} $(_migawki) $(_znacznik) $(_ile 'install-new$') $(_ile 'upgrade-all$')"
done
_system "bash jadro"; _spis; _obcy gra-1-x86_64-1_SBo usr/bin/gra "\tlibicuuc.so.78 => not found"
setsid --wait "${S}/usr/local/sbin/slackpkg-snapshot" --yes 2>&1 < /dev/null | sed '/^== slackpkg install-new/q' > /dev/null || true
for _ in {1..50}; do if [[ "$(_znacznik)" == nie && $(_ile 'upgrade-all$') -gt 0 ]]; then break; fi; sleep 0.1; done
for _ in {1..30}; do if grep -q 'gra-1' "${S}/var/log/slackpkg-snapshot.log"; then break; fi; sleep 0.1; done
assert_contains "nikt już nie czyta wyjścia: lista zepsutych programów i tak jest w dzienniku" "gra-1-x86_64-1_SBo: libicuuc.so.78" "$(cat "${S}/var/log/slackpkg-snapshot.log")"
assert_eq "nikt już nie czyta wyjścia (ssh bez terminala): dobiega końca" "nie bash-2-x-1 vmlinuz-7.3.11" "$(_znacznik) $(command ls "${S}/var/lib/pkgtools/packages" | grep bash) $(readlink "${S}/boot/vmlinuz-generic")"
_system "ctrlc"; _snap --yes
assert_eq "Ctrl+C, zanim coś się zmieniło: migawka znika" "1  nie" "${KOD} $(_migawki) $(_znacznik)"
_system "bash prad" "grub"; _snap --yes; : > "${S}.log"; _snap --yes
assert_eq "brak prądu między pakietami, baza wygląda dobrze: odmowa ponowienia" "1 " "${KOD} $(_log)"
assert_contains "…z nazwą migawki" "rollback $(_nazwy)" "${WY}"
_system "bash blokada"; _snap --yes
assert_eq "slackpkg przestaje odpowiadać w trakcie: to nie jest sukces" "1 tak" "${KOD} $(_znacznik)"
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
mkdir "${S}/.snapshots/2001-01-07_000000-before-rollback"
mkdir "${S}/.snapshots/2000-01-01_000000-manual" "${S}/.snapshots/2000-02-01_000000-before-rollback" "${S}/.snapshots/moj-katalog"
_snap --yes
assert_eq "pięć najnowszych sprzed aktualizacji; ręczne, zastąpione przy cofnięciu i cudze zostają" \
    "2000-01-01_000000-manual 2000-02-01_000000-before-rollback 2001-01-03_000000-upgrade 2001-01-04_000000-upgrade 2001-01-05_000000-upgrade 2001-01-06_000000-upgrade 2001-01-07_000000-before-rollback nowa moj-katalog" \
    "$(_nazwy | LC_ALL=C sort | sed '/^200/!s/^2.*-upgrade$/nowa/' | paste -sd' ' -)"
assert_eq "najpierw menu bez nich, potem kasowanie" "menu bez" "$(grep -B1 -m1 'btrfs delete' "${S}.log" | head -1 | cut -c1-8)"
_system "bash"; for i in 1 2 3 4 5; do mkdir "${S}/.snapshots/2099-01-0${i}_000000-upgrade"; done; _snap --yes
assert_eq "zegar się cofnął: właśnie zrobiona migawka zostaje" "1" "$(_nazwy | grep -vc '^2099')"
# Trzy aktualizacje bez restartu przy KEEP=1: tylko pierwsza migawka ma jądro, na którym ta maszyna naprawdę wstała
_system "jadro"; sed -i 's/^KEEP=.*/KEEP=1/' "${S}/etc/default/slackpkg-snapshot"; _snap --yes; P=$(_nazwy)
echo bash > "${S}.plan"; _snap --yes; echo grub > "${S}.plan"; _snap --yes
assert_eq "migawka z działającym jądrem zostaje, dopóki @ ma inne" "0 2 vmlinuz-7.2.11" "${KOD} $(_nazwy | wc -l) $(readlink "${S}/.snapshots/${P}/boot/vmlinuz-generic")"
_system; mkdir "${S}/.snapshots/2001-01-01_000000-upgrade"; export ZLE_MENU=1; _snap --yes delete 2001-01-01_000000-upgrade; unset ZLE_MENU
assert_eq "pełny dysk, menu się nie zapisze: migawka i tak znika, bo to zwalnia miejsce" "1 " "${KOD} $(_migawki)"
assert_eq "…a menu jest próbowane jeszcze raz, gdy btrfs odda miejsce" "menu bez|btrfs delete|btrfs sync|menu" "$(sed 's/^\(btrfs [a-z]*\|menu bez\).*/\1/' "${S}.log" | paste -sd'|' -)"
_system; mkdir "${S}/.snapshots/2001-01-01_000000-upgrade"; echo "/@snapshots/2001-01-01_000000-upgrade" > "${S}.root"
_snap --yes delete 2001-01-01_000000-upgrade
assert_eq "uruchomionej migawki nie da się usunąć" "1 upgrade" "${KOD} $(_migawki)"
mkdir "${S}/.snapshots/2001-01-02_000000-upgrade"; : > "${S}.log"; _snap --yes delete 2001-01-02_000000-upgrade
assert_eq "…a inną tak, bo na pełnym dysku tylko to pozwala się cofnąć; menu działającej migawki bez zmian" "0 upgrade 0" "${KOD} $(_migawki) $(_ile '^menu')"
echo /@ > "${S}.root"
_snap --yes delete ../boot
assert_eq "nazwa ze ścieżką: odmowa" "1 tak" "${KOD} $([[ -d "${S}/boot" ]] && echo tak)"
_snap delete 2001-01-01_000000-upgrade
assert_eq "bez --yes pusta odpowiedź znaczy nie" "1 upgrade" "${KOD} $(_migawki)"
_snap --yes delete 2001-01-01_000000-upgrade
assert_eq "z --yes usuwa" "0 " "${KOD} $(_migawki)"

_system; mkdir "${S}/.snapshots/2001-01-01_000000-before-rollback"; echo "@snapshots/x/srv/dane" > "${S}/.snapshots/2001-01-01_000000-before-rollback/.wewnatrz"
_snap --yes delete 2001-01-01_000000-before-rollback
assert_eq "migawka z subwolumenem właściciela w środku zostaje" "1 before-rollback" "${KOD} $(_migawki)"
_system; mkdir -p "${S}/.snapshots/2001-01-01_000000-before-rollback/var/lib/slackpkg-snapshot"
touch "${S}/.snapshots/2001-01-01_000000-before-rollback/var/lib/slackpkg-snapshot/restoring"
_snap list
assert_eq "kopia z przerwanego cofnięcia nie udaje migawki" "" "${WY}"
_snap --yes create
assert_eq "…a następne polecenie ją usuwa" "manual" "$(_migawki)"
assert_eq "blokady nie weźmie zwykły użytkownik, bo nie otworzy pliku" "rw-------" "$(file_mode "${S}/run/slackpkg-snapshot.lock")"

echo "=== Cofnięcie ==="
# Dysk od góry: @ to dowiązanie do katalogu systemu, a zamiana przestawia je z kopią
# migawki. mv --exchange jest od coreutils 9.5, więc tu udają je trzy zmiany nazwy;
# że na btrfs to jeden krok, sprawdza próba w maszynie. Montowanie podstawia dowiązania.
_atrapa mv <<'ATRAPA'
PATH="${PATH#*:}"
if [[ "$1" != --exchange ]]; then exec mv "$@"; fi
[[ -z "${ZAMIANA_ODMAWIA:-}" ]] || exit 1
mv -T "$3" "$4.w-trakcie"; mv -T "$4" "$3"; mv -T "$4.w-trakcie" "$4"
ATRAPA
_atrapa mount <<'ATRAPA'
echo "mount $*" >> "${S}.mount"; cel="${*: -1}"
case "$*" in
    *subvolid=5*) rmdir "${cel}"; ln -s "${S}.dysk" "${cel}" ;;
    *subvol=*)    s="$2"; rmdir "${cel}"; ln -s "${S}.dysk/${s#subvol=}" "${cel}"; echo "${s#subvol=}" > "${S}.korzen" ;;
esac
[[ -z "${MOUNT_ODMAWIA:-}" || "$*" != *"${MOUNT_ODMAWIA}"* ]]
ATRAPA
_atrapa umount <<'ATRAPA'
echo "umount $*" >> "${S}.mount"; cel="${*: -1}"; if [[ -L "${cel}" ]]; then rm "${cel}"; mkdir "${cel}"; fi
ATRAPA
_atrapa mountpoint <<< '[[ -L "${*: -1}" ]]'
_atrapa chroot <<'ATRAPA'
[[ -z "${PRAD_W_CHROOCIE:-}" ]] || kill -KILL 0
echo "chroot $(cat "${S}.korzen") ${3}" >> "${S}.log"
[[ -z "${CHROOT_ODMAWIA:-}" ]] || exit 1
k=$(cat "${S}.korzen"); v=$(readlink "$1/boot/vmlinuz-generic")
printf "menuentry 'x' {\n\tlinux\t/%s/boot/%s root=UUID=1 ro rootflags=subvol=%s\n\tinitrd\t/%s/boot/initrd-%s.img\n}\nsubmenu 's' {\n\tmenuentry 'inna' {\n\tlinux\t/@snapshots/inna/boot/k rootflags=subvol=@snapshots/inna\n\t}\n}\n" \
    "$k" "$v" "$k" "$k" "${v#vmlinuz-}" > "$1/boot/grub/grub.cfg.next"
ATRAPA
M=2001-01-01_000000-upgrade
# _dysk — system 7.3.11 na @, migawka 7.2.11 ze starszymi modułami GRUB-a
_dysk() {
    _system; rm "${S}"/boot/efi/EFI/*/*
    mkdir -p "${S}.dysk/@snapshots"; ( cd "${S}" && tar -cf - --exclude=./.snapshots . ) > "${T}/s.tar"
    mkdir "${S}.dysk/@snapshots/${M}"; tar -C "${S}.dysk/@snapshots/${M}" -xf "${T}/s.tar"
    rmdir "${S}/.snapshots"; ln -s "${S}.dysk/@snapshots" "${S}/.snapshots"; ln -s "${S}" "${S}.dysk/@"
    mv "${S}/boot/vmlinuz-7.2.11" "${S}/boot/vmlinuz-7.3.11"; mv "${S}/boot/initrd-7.2.11.img" "${S}/boot/initrd-7.3.11.img"; ln -sfn vmlinuz-7.3.11 "${S}/boot/vmlinuz-generic"
    echo nowszy > "${S}/boot/grub/x86_64-efi/normal.mod"; : > "${S}.mount"
}
_wersja() { readlink "$1/boot/vmlinuz-generic"; }
_kopie() { command ls "${S}.dysk/@snapshots" | sed 's/^[0-9_-]*-\([a-z]\)/\1/' | paste -sd' ' -; }
# Po każdym cofnięciu, udanym albo nie: nic nie zostaje zamontowane
_montowania() { find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'slackpkg-snapshot.*' -user "$(id -u)" -newer "${S}.lib" 2>/dev/null | wc -l; }
export TMPDIR="${T}/tmp"; mkdir "${TMPDIR}"
_dysk; _snap --yes rollback "${M}"; N="${S}.dysk/@"
assert_eq "na miejscu @ jest system z migawki, dawny zostaje jako migawka" "0 vmlinuz-7.2.11 vmlinuz-7.3.11" "${KOD} $(_wersja "${N}") $(_wersja "${S}.dysk/@snapshots/"*-before-rollback)"
assert_eq "migawka źródłowa bez zmian" "vmlinuz-7.2.11 stary" "$(_wersja "${S}.dysk/@snapshots/${M}") $(cat "${S}.dysk/@snapshots/${M}/boot/grub/x86_64-efi/normal.mod")"
assert_eq "moduły pasują do programu na partycji EFI, czyli nowsze" "nowszy" "$(cat "${N}/boot/grub/x86_64-efi/normal.mod")"
assert_eq "menu przed zamianą i po niej" "chroot @snapshots/X SLACKPKG_SNAPSHOT_SKIP=X|chroot @ SLACKPKG_SNAPSHOT_SKIP=" "$(grep ^chroot "${S}.log" | sed -E 's/[0-9_-]+-before-rollback/X/g' | paste -sd'|' -)"
assert_eq "nic nie mówi, że któraś strona jest nieskończona" "" "$(find "${S}.dysk/" "${N}/" "${S}/" -name restoring)"
assert_eq "nic nie zostaje zamontowane" "0" "$(_montowania)"
# Menu, z którym @ jest przez chwilę po zamianie: ścieżki już jak dla @
sed -i 's/^echo "chroot/[[ "$(cat "${S}.korzen")" != @ ]] || exit 1\necho "chroot/' "${ATRAPY}/chroot"
_dysk; _snap --yes rollback "${M}"; N="${S}.dysk/@"
assert_eq "drugie menu się nie udaje: system i tak wstanie" "0 /@/boot/vmlinuz-7.2.11 subvol=@ /@snapshots/inna/boot/k" \
    "${KOD} $(sed -nE '2s/.*(\/@[^ ]*) .*rootflags=(.*)/\1 \2/p; 7s/.*(\/@[^ ]*) .*/\1/p' "${N}/boot/grub/grub.cfg" | paste -sd' ' -)"
assert_contains "…a polecenie o tym mówi" "does not list all snapshots" "${WY}"
sed -i '/!= @ \]\] || exit 1/d' "${ATRAPY}/chroot"

ZAKAZ="run/elogind/sleep.conf.d/zz-restart-first.conf"
assert_eq "do restartu bez hibernacji: menu jest już z migawki i może nie wiedzieć, skąd wstać" "[Sleep] AllowHibernation=no AllowSuspendThenHibernate=no AllowHybridSleep=no" \
    "$(grep -v '^#' "${S}/${ZAKAZ}" 2>/dev/null | paste -sd' ' -)"
_dysk; export CHROOT_ODMAWIA=1; _snap --yes rollback "${M}"; unset CHROOT_ODMAWIA
assert_eq "kopii nie da się przygotować: @ bez zmian, kopia usunięta" "1 vmlinuz-7.3.11 upgrade 0" "${KOD} $(_wersja "${S}.dysk/@") $(_kopie) $(_montowania)"
_dysk; export ZAMIANA_ODMAWIA=1; _snap --yes rollback "${M}"; unset ZAMIANA_ODMAWIA
assert_false "nieudane cofnięcie niczego nie zakazuje" test -e "${S}/${ZAKAZ}"
assert_eq "zamiana się nie udaje: @ bez zmian, kopia usunięta" "1 vmlinuz-7.3.11 upgrade 0" "${KOD} $(_wersja "${S}.dysk/@") $(_kopie) $(_montowania)"
_dysk; export MOUNT_ODMAWIA="proc"; _snap --yes rollback "${M}"; unset MOUNT_ODMAWIA
assert_eq "nieudane montowanie: to samo" "1 vmlinuz-7.3.11 upgrade 0" "${KOD} $(_wersja "${S}.dysk/@") $(_kopie) $(_montowania)"
_dysk; export PRAD_W_CHROOCIE=1; _snap --yes rollback "${M}"; unset PRAD_W_CHROOCIE
assert_eq "brak prądu w trakcie: @ bez zmian, a kopii nie ma na liście" "vmlinuz-7.3.11 ${M}" "$(_wersja "${S}.dysk/@") $("${S}/usr/local/sbin/slackpkg-snapshot" list | awk '{print $1}' | paste -sd' ' -)"
_dysk; _snap rollback "${M}"
assert_eq "bez --yes pusta odpowiedź znaczy nie" "1 upgrade" "${KOD} $(_kopie)"
_dysk; echo "/@snapshots/${M}" > "${S}.root"; _snap --yes rollback
assert_eq "bez nazwy: migawka, z której działa system" "0 vmlinuz-7.2.11" "${KOD} $(_wersja "${S}.dysk/@")"
B=$(command ls "${S}.dysk/@snapshots" | grep before); echo "/@snapshots/${B}" > "${S}.root"
_snap --yes rollback
assert_eq "drugi raz bez nazwy przed restartem: nie odwraca pierwszego" "1 vmlinuz-7.2.11" "${KOD} $(_wersja "${S}.dysk/@")"
_snap --yes rollback "${B}"
assert_eq "…odwraca dopiero z nazwą" "0 vmlinuz-7.3.11" "${KOD} $(_wersja "${S}.dysk/@")"
_dysk; mkdir -p "${S}/var/lib/slackpkg-snapshot"; echo "${M} running" > "${S}/var/lib/slackpkg-snapshot/unfinished"; _snap --yes rollback
assert_eq "bez nazwy: migawka przerwanej aktualizacji" "0 vmlinuz-7.2.11" "${KOD} $(_wersja "${S}.dysk/@")"
_dysk; _snap --yes rollback
assert_eq "bez nazwy i bez wskazówki: lista i kod 1" "1 upgrade" "${KOD} $(_kopie)"
_dysk; echo "@/srv/dane" > "${S}/.wewnatrz"; _snap --yes rollback "${M}"
assert_contains "subwolumeny właściciela nie przechodzą i polecenie to mówi" "stay in $(command ls "${S}.dysk/@snapshots" | grep before): @/srv/dane" "${WY}"
unset TMPDIR
rm "${ATRAPY}/mv"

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
assert_eq "każdy wpis z noresume: sesja sprzed zmian na dysku nie wstanie z migawki" "3 3" \
    "$(grep -cE '^[[:space:]]*linux' <<< "${menu}") $(grep -cE '^[[:space:]]*linux.* noresume ' <<< "${menu}")"
assert_contains "initrd z migawki" "initrd	/@snapshots/2026-01-01_013059-upgrade/boot/initrd-7.2.11.img" "${menu}"
if command -v grub-script-check >/dev/null; then
    sed '$d' <<< "${menu}" > "${T}/menu.cfg"
    assert_true "składnię przyjmuje prawdziwy GRUB" grub-script-check "${T}/menu.cfg"
fi
mkdir -p "${S}/.snapshots/2026-01-02_000000-manual/var/lib/slackpkg-snapshot"; touch "${S}/.snapshots/2026-01-02_000000-manual/var/lib/slackpkg-snapshot/restoring"
assert_not_contains "nieskończona kopia: bez wpisu" "made by hand" "$(_menu)"
assert_not_contains "pominięta na życzenie" "013059" "$(SLACKPKG_SNAPSHOT_SKIP="2026-01-01_013059-upgrade" _menu)"
assert_eq "nie btrfs: cisza i kod 0" "kod 0" "$(FS=ext2 _menu)"
rm -r "${S:?}/.snapshots"; mkdir "${S}/.snapshots"
assert_eq "bez migawek: nie ma pustego podmenu" "kod 0" "$(_menu)"

echo "=== Wymiana GRUB-a na partycji EFI ==="
_atrapa blkid <<< 'echo aaaa-1'
_atrapa lsblk <<< 'echo /dev/sda'
_atrapa efibootmgr <<'ATRAPA'
if [[ "$1" == --create ]]; then echo "wpis $*" >> "${S}.log"; else echo "BootCurrent: ${Z_WPISU:-0001}"; cat "${S}.efi"; fi
ATRAPA
_atrapa grub-install <<'ATRAPA'
echo "$*" >> "${S}.log"; e="${S}/boot/efi/EFI"
echo "zapas przy wymianie: $(cat "${e}/BOOT/BOOTX64.EFI" 2>/dev/null)" >> "${S}.log"
if [[ -n "${BEZ_WPISOW:-}" && "$*" != *--no-nvram* ]]; then mkdir -p "${e}/Slackware"; echo nowy > "${e}/Slackware/grubx64.efi"; exit 1; fi
[[ -z "${GRUB_ODMAWIA:-}" ]] || { : > "${e}/Slackware/grubx64.efi"; exit 1; }
mkdir -p "${e}/Slackware"; echo nowy > "${e}/Slackware/grubx64.efi"
ATRAPA
_hak() {
    _system; rm "${S}"/boot/efi/EFI/*/*; echo "${ROOT:-/@}" > "${S}.root"
    mkdir -p "${S}/proc/sys/kernel/random"; echo ten-start > "${S}/proc/sys/kernel/random/boot_id"
    if [[ -n "$1" ]]; then echo "$1" > "${S}/boot/efi/EFI/Slackware/grubx64.efi"; fi
    echo "$(echo "${ZAPISANY:-$1}" | sha256sum | cut -d' ' -f1) ${KIEDY:-dawny-start}" > "${S}/boot/grub/x86_64-efi/slackware-loader"
    if [[ -n "${2:-}" ]]; then echo "$2" > "${S}/boot/efi/EFI/BOOT/BOOTX64.EFI"; fi
    if [[ -n "${BEZ_SLADU:-}" ]]; then rm "${S}/boot/grub/x86_64-efi/slackware-loader"; fi
    touch "${S}/usr/lib64/grub/x86_64-efi/btrfs.mod"
    printf 'Boot0001* Slackware\tHD(1,GPT,%s,0x800)/File(\\EFI\\Slackware\\grubx64.efi)\n' "${WPIS:-aaaa-1}" > "${S}.efi"
    KOD=0; sh "${SYSTEM}/grub-install-slackware.sh" >/dev/null 2>&1 || KOD=$?
    ZAPAS=$(cat "${S}/boot/efi/EFI/BOOT/BOOTX64.EFI" 2>/dev/null) || ZAPAS=""
}
_atrapa mountpoint <<< 'exit 0'
_hak stary starszy
assert_eq "program, z którego wstała ta maszyna, zostaje zapasem na czas wymiany i po niej" "0 stary 1" "${KOD} ${ZAPAS} $(_ile 'zapas przy wymianie: stary')"
assert_contains "moduły menu są w samym programie, ale tylko te, które GRUB ma" "--modules=normal btrfs" "$(cat "${S}.log")"
assert_eq "grub-install czyta to ustawienie tylko stąd" "1" "$(grep -c '^GRUB_ENABLE_CRYPTODISK=y$' "${S}/etc/default/grub")"
assert_eq "wpis EFI jest: bez nowego" "0" "$(_ile '^wpis')"
assert_false "…i bez poprzedniego zapasu obok" test -e "${S}/boot/efi/EFI/BOOT/BOOTX64.EFI.old"
assert_eq "zapisane, co i w którym uruchomieniu zainstalowano" "$(echo nowy | sha256sum | cut -d' ' -f1) ten-start" "$(cat "${S}/boot/grub/x86_64-efi/slackware-loader")"
export BEZ_WPISOW=1; _hak ""; unset BEZ_WPISOW
assert_eq "firmware nie przyjmuje wpisów: GRUB jest na miejscu i w EFI/BOOT, skąd ruszy sam" "0 nowy" "${KOD} ${ZAPAS}"
KIEDY=ten-start _hak nowszy dobry
assert_eq "program wymieniony w tym samym uruchomieniu jeszcze niczego nie uruchomił: zapas zostaje" "0 dobry" "${KOD} ${ZAPAS}"
export Z_WPISU=0007; _hak stary dobry; unset Z_WPISU
assert_eq "komputer wstał z zapasu, a nie z tego programu: zapas zostaje" "0 dobry" "${KOD} ${ZAPAS}"
export GRUB_ODMAWIA=1; ZAPISANY=caly _hak urwany dobry; unset GRUB_ODMAWIA
assert_eq "program urwany przy poprzednim braku prądu nie zastępuje dobrego zapasu" "1 dobry" "${KOD} ${ZAPAS}"
_hak ""
assert_eq "pierwsza instalacja: zapasem jest to, co jest" "0 nowy" "${KOD} ${ZAPAS}"
export GRUB_ODMAWIA=1; _hak stary; unset GRUB_ODMAWIA
assert_eq "nieudana wymiana: kod 1, zapas działa" "1 stary" "${KOD} ${ZAPAS}"
ROOT=/@snapshots/x _hak stary
assert_eq "z migawki GRUB-a się nie instaluje, bo szukałby w niej menu" "1 0" "${KOD} $(_ile target)"
WPIS=bbbb-2 _hak stary
assert_contains "wpis EFI na inną partycję: dodaje własny" "wpis --create --disk /dev/sda --part 1 --label Slackware --loader \\EFI\\Slackware\\grubx64.efi" "$(cat "${S}.log")"

assert_eq "…a dopóki firmware go nie pokazuje, startuje z EFI/BOOT: tam też nowy, poprzedni obok" "0 nowy stary" "$(WPIS=bbbb-2 _hak stary dobry; echo "${KOD} ${ZAPAS} $(cat "${S}/boot/efi/EFI/BOOT/BOOTX64.EFI.old")")"
_atrapa efibootmgr <<'ATRAPA'
if [[ "$1" == --create ]]; then printf 'Boot0002* Slackware\tHD(1,GPT,aaaa-1,0x800)/File(\\EFI\\Slackware\\grubx64.efi)\n' >> "${S}.efi"; else echo "BootCurrent: 0007"; cat "${S}.efi"; fi
ATRAPA
assert_eq "firmware, które wpis przyjmuje i gubi: tak samo" "0 nowy" "$(WPIS=bbbb-2 _hak stary dobry; echo "${KOD} ${ZAPAS}")"
# Dwie wymiany bez restartu: obok ma zostać ten, z którego maszyna naprawdę wstała
WPIS=bbbb-2 _hak stary dobry; echo trzeci > "${S}/boot/efi/EFI/BOOT/BOOTX64.EFI"; printf 'nic\n' > "${S}.efi"
sh "${SYSTEM}/grub-install-slackware.sh" >/dev/null 2>&1
assert_eq "druga wymiana w tym samym uruchomieniu: obok dalej ten sprzed pierwszej" "nowy dobry" "$(cat "${S}"/boot/efi/EFI/BOOT/BOOTX64.EFI{,.old} | paste -sd' ' -)"
_atrapa mv <<< 'if [[ -n "${PELNY_ESP:-}" && "$*" == *BOOTX64.EFI ]]; then exit 1; fi; exec /usr/bin/env -i PATH=/usr/bin:/bin mv "$@"'
export PELNY_ESP=1; WPIS=bbbb-2 _hak stary dobry; unset PELNY_ESP; command rm -f "${ATRAPY}/mv"; hash -r
assert_eq "zapasu nie dało się wymienić: kod 1 i bez zapisu, że gotowe" "1 dobry stary" "${KOD} ${ZAPAS} $(cut -d' ' -f1 "${S}/boot/grub/x86_64-efi/slackware-loader" | grep -qx "$(echo stary | sha256sum | cut -d' ' -f1)" && echo stary)"
# Drugie podejście widzi już wpis, który powstał za pierwszym i zniknie przy restarcie
sh "${SYSTEM}/grub-install-slackware.sh" >/dev/null 2>&1
assert_eq "druga próba po nieudanej: zapas dalej czeka na wymianę i ją dostaje" "nowy dobry done" "$(cat "${S}"/boot/efi/EFI/BOOT/BOOTX64.EFI{,.old} | paste -sd' ' -) $(cut -d' ' -f1 "${S}/boot/grub/x86_64-efi/slackware-spare")"
export GRUB_ODMAWIA=1; WPIS=bbbb-2 _hak stary dobry; unset GRUB_ODMAWIA
printf 'Boot0002* Slackware\tHD(1,GPT,aaaa-1,0x800)/File(\\EFI\\Slackware\\grubx64.efi)\n' >> "${S}.efi"; sh "${SYSTEM}/grub-install-slackware.sh" >/dev/null 2>&1
assert_eq "…także gdy pierwsza stanęła na grub-install, a wpis już powstał" "nowy" "$(cat "${S}/boot/efi/EFI/BOOT/BOOTX64.EFI")"
# Wpis zginął raz (nowy firmware), a potem się trzyma: zapas ma zostać sprawdzony, nie nowy
_hak stary dobry; echo dobry > "${S}/boot/efi/EFI/BOOT/BOOTX64.EFI"; echo "pending dawny-start" > "${S}/boot/grub/x86_64-efi/slackware-spare"
printf 'Boot0007* Slackware\tHD(1,GPT,aaaa-1,0x800)/File(\\EFI\\Slackware\\grubx64.efi)\n' > "${S}.efi"; sh "${SYSTEM}/grub-install-slackware.sh" >/dev/null 2>&1
assert_eq "maszyna wstała z naszego wpisu: zapasu z dawnej nieudanej próby już nie wymienia" "dobry" "$(cat "${S}/boot/efi/EFI/BOOT/BOOTX64.EFI")"
# Wymiana na taki sam program nie jest kopią: następna dalej ma co zachować
WPIS=bbbb-2 _hak stary dobry; echo v1 > "${S}/boot/efi/EFI/BOOT/BOOTX64.EFI.old"; echo "done dawny-start" > "${S}/boot/grub/x86_64-efi/slackware-spare"; printf 'nic\n' > "${S}.efi"
sh "${SYSTEM}/grub-install-slackware.sh" >/dev/null 2>&1; echo v2 > "${S}/boot/efi/EFI/BOOT/BOOTX64.EFI"; printf 'nic\n' > "${S}.efi"
sh "${SYSTEM}/grub-install-slackware.sh" >/dev/null 2>&1
assert_eq "obok trafia ten, z którego maszyna wstała, nie starszy" "nowy v2" "$(cat "${S}"/boot/efi/EFI/BOOT/BOOTX64.EFI{,.old} | paste -sd' ' -)"
assert_eq "pierwsza instalacja, bez śladu poprzedniej: nowy wpis wystarcza" "0 dobry" "$(WPIS=bbbb-2 BEZ_SLADU=1 _hak "" dobry; echo "${KOD} ${ZAPAS}")"

finish
