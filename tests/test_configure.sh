#!/usr/bin/env bash
# tests/test_configure.sh — nazwa, strefa, język, klawiatura, slackpkg, usługi, initrd
#
# Pliki wyjściowe mają treść z pakietów -current z 28.12.2026. To, co zapisuje
# instalator, musi rozumieć odczyt z lib/resume.sh, więc jedno sprawdza drugie.
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs
DRY_RUN=0
ATRAPY="${T:?}/atrapy"; mkdir -p "${ATRAPY}"; PATH="${ATRAPY}:${PATH}"
_atrapa() { printf '#!/bin/sh\n%s\n' "$2" > "${ATRAPY}/$1"; chmod +x "${ATRAPY}/$1"; }
_atrapa gpg "echo \"\$HOME \$*\" >> '${T}/gpg.log'; [ -d \"\$HOME/.gnupg\" ] || touch '${T}/z-demonem'"
_atrapa gpgconf "echo \"gpgconf \$*\" >> '${T}/gpg.log'"

# _system — każde wywołanie to nowy katalog, więc nie trzeba niczego kasować
_system() {
    R=$(mktemp -d "${T}/sys.XXXXXX"); export SYS_ROOT="${R}"
    mkdir -p "${R}"/etc/{profile.d,rc.d,slackpkg,default,ssl/certs} "${R}/usr/share/zoneinfo/Europe" "${R}/usr/lib64/locale/pl_PL.utf8" \
        "${R}/usr/share/kbd/keymaps/i386/qwerty" "${R}/var/lib/pkgtools/setup"
    echo darkstar.example.net > "${R}/etc/HOSTNAME"
    printf '# For loopbacking.\n127.0.0.1\t\tlocalhost\n127.0.0.1\t \tdarkstar.example.net darkstar\n\n# End of hosts.\n' > "${R}/etc/hosts"
    touch "${R}/usr/share/zoneinfo/Europe/Warsaw" "${R}/usr/share/zoneinfo/UTC" "${R}/usr/share/kbd/keymaps/i386/qwerty/pl.map.gz"
    ln -s /usr/share/zoneinfo/Factory "${R}/etc/localtime-copied-from"
    printf '#!/bin/sh\n# en_US.UTF-8 is the default\nexport LANG=en_US.UTF-8\n#export LANG=C\nexport LC_COLLATE=C\n' > "${R}/etc/profile.d/lang.sh"
    chmod 755 "${R}/etc/profile.d/lang.sh"
    printf '#!/bin/csh\nsetenv LANG en_US.UTF-8\n#setenv LANG C\n' > "${R}/etc/profile.d/lang.csh"
    printf '# USA\n# https://mirrors.slackware.com/slackware/slackware64-current/\nhttps://stary.example.net/slackware64-current/\n' > "${R}/etc/slackpkg/mirrors"
    echo x > "${R}/etc/ssl/certs/ca-certificates.crt"
    : > "${SKIPPED_LOG}"
}
HOSTNAME=proba TIMEZONE=Europe/Warsaw LOCALE=pl_PL.UTF-8 KEYMAP=pl MIRROR_URL=https://serwer.example.org/slackware ROOT_PARTITION=/dev/vda2

echo "=== Zapis i odczyt przez --resume ==="
_system; system_configure > "${T}/wy" 2>&1
assert_eq "bez uwag" "" "$(cat "${SKIPPED_LOG}")"
odczyt=$( unset HOSTNAME TIMEZONE LOCALE KEYMAP MIRROR_URL SWAP_TYPE; _infer_all "${R}" >/dev/null 2>&1
          echo "${HOSTNAME:-?} ${TIMEZONE:-?} ${LOCALE:-?} ${KEYMAP:-?} ${MIRROR_URL:-?}" )
assert_eq "wznowienie odczytuje to samo" "proba Europe/Warsaw pl_PL.UTF-8 pl https://serwer.example.org/slackware" "${odczyt}"

echo "=== Treść plików ==="
assert_eq "pełna nazwa" "proba.localdomain" "$(cat "${R}/etc/HOSTNAME")"
assert_contains "hosts: nazwa pełna i krótka" "proba.localdomain proba" "$(cat "${R}/etc/hosts")"
assert_contains "…localhost zostaje" "localhost" "$(cat "${R}/etc/hosts")"
assert_not_contains "…darkstar nie" "darkstar" "$(cat "${R}/etc/hosts")"
assert_eq "strefa jako dowiązanie względem systemu" "/usr/share/zoneinfo/Europe/Warsaw" "$(readlink "${R}/etc/localtime")"
assert_false "…bez starego sposobu" test -L "${R}/etc/localtime-copied-from"
assert_eq "zegar sprzętowy w UTC" "UTC" "$(tail -1 "${R}/etc/hardwareclock")"
assert_eq "język dla powłok sh" "pl_PL.UTF-8 C" "$( unset LANG LC_COLLATE; . "${R}/etc/profile.d/lang.sh"; echo "${LANG} ${LC_COLLATE}" )"
assert_true "…skrypt dalej wykonywalny" test -x "${R}/etc/profile.d/lang.sh"
assert_eq "…i dla csh" "1" "$(grep -c '^setenv LANG pl_PL.UTF-8$' "${R}/etc/profile.d/lang.csh")"
assert_true "rc.keymap wykonywalny" test -x "${R}/etc/rc.d/rc.keymap"
assert_true "…i poprawny dla sh" sh -n "${R}/etc/rc.d/rc.keymap"
assert_eq "slackpkg: dokładnie jeden serwer" "https://serwer.example.org/slackware/slackware64-current/" "$(grep -E '^[a-z]' "${R}/etc/slackpkg/mirrors")"
assert_true "slackpkg nie zapyta o -current" test -f "${R}/var/lib/slackpkg/current"
assert_contains "klucz w zbiorze roota systemu" "${R}/root --batch --import ${DATA_DIR}/slackware-key.asc" "$(cat "${T}/gpg.log")"
assert_eq "katalog kluczy jest przed gpg, bo inaczej włączy ono swojego demona" "nie rwx------" "$([[ -e "${T}/z-demonem" ]] && echo tak || echo nie) $(file_mode "${R}/root/.gnupg")"
assert_contains "demony gpg nie zostają w chroocie" "gpgconf --kill all" "$(cat "${T}/gpg.log")"
system_configure >/dev/null 2>&1
assert_eq "drugi przebieg niczego nie dubluje" "1 1 1" "$(grep -c proba "${R}/etc/hosts") $(grep -cE '^https' "${R}/etc/slackpkg/mirrors") $(grep -c '^export LANG=' "${R}/etc/profile.d/lang.sh")"

echo "=== Ustawienie, którego w systemie nie ma ==="
_system; ( TIMEZONE=Europe/Warszawa; system_configure ) >/dev/null 2>&1
assert_eq "zła strefa: UTC" "/usr/share/zoneinfo/UTC" "$(readlink "${R}/etc/localtime")"
assert_contains "…i ślad w podsumowaniu" "Europe/Warszawa" "$(cut -f2 "${SKIPPED_LOG}")"
_system; ( LOCALE=xx_XX.UTF-8; system_configure ) >/dev/null 2>&1
assert_contains "zły język: ślad" "xx_XX.UTF-8" "$(cut -f2 "${SKIPPED_LOG}")"
assert_eq "…i en_US" "1" "$(grep -c '^export LANG=en_US.UTF-8$' "${R}/etc/profile.d/lang.sh")"
_system; ( KEYMAP=nie-ma; system_configure ) >/dev/null 2>&1
assert_contains "zła klawiatura: ślad" "nie-ma" "$(cut -f2 "${SKIPPED_LOG}")"
assert_false "…bez rc.keymap" test -e "${R}/etc/rc.d/rc.keymap"
_system; : > "${R}/etc/ssl/certs/ca-certificates.crt"; system_configure >/dev/null 2>&1
assert_contains "pusta lista certyfikatów: ślad" "certificate authorities" "$(cut -f2 "${SKIPPED_LOG}")"

echo "=== Skrypty setup: tylko te, które nie pytają ==="
_system
for s in 01.mkinitrd 11.cacerts 05.fontconfig htmlview timeconfig services netconfig vi-ex liloconfig 70.install-kernel; do
    printf '#!/bin/sh\necho "%s $PWD $1 $2" >> "%s/setup.log"\n' "${s}" "${T}" > "${R}/var/lib/pkgtools/setup/setup.${s}"
    chmod 755 "${R}/var/lib/pkgtools/setup/setup.${s}"
done
_run_setup_scripts >/dev/null 2>&1
assert_eq "wykonane" "05.fontconfig 11.cacerts htmlview" "$(awk '{print $1}' "${T}/setup.log" | sort | paste -sd' ' -)"
assert_eq "z katalogu głównego, z argumentami jak w oficjalnym instalatorze" "${R} / /dev/vda2" "$(head -1 "${T}/setup.log" | cut -d' ' -f2-)"

echo "=== Usługi ==="
PACKAGE_SET=minimal    # ntpd pełnego zestawu ma swój test: test_clock.sh
_system
for s in rc.syslog rc.messagebus rc.elogind rc.networkmanager rc.httpd; do install -m 644 /dev/null "${R}/etc/rc.d/${s}"; done
for s in rc.sshd rc.acpid; do install -m 755 /dev/null "${R}/etc/rc.d/${s}"; done    # tak przychodzą z pakietów
services_enable >/dev/null 2>&1
assert_eq "włączone potrzebne, sshd wyłączone, reszta bez zmian" "rc.acpid rc.elogind rc.messagebus rc.networkmanager rc.syslog" \
    "$(find "${R}/etc/rc.d" -type f -perm -u+x -printf '%f\n' | sort | paste -sd' ' -)"
assert_eq "bez uwag" "" "$(cat "${SKIPPED_LOG}")"
_system; services_enable >/dev/null 2>&1
assert_contains "brak potrzebnej usługi: ślad w podsumowaniu" "rc.networkmanager" "$(cut -f2 "${SKIPPED_LOG}")"

echo "=== initrd: liczy się plik, nie kod wyjścia ==="
_initrd() {  # <polecenie atrapy geninitrd; \$IMG to plik initrd> <co wypisuje lsinitrd>
    _system; mkdir -p "${R}/boot" "${R}/lib/modules/7.3.11"; printf '%s' "${MODULY-lista}" > "${R}/lib/modules/7.3.11/modules.dep"
    export IMG="${R}/boot/initrd-7.3.11.img"
    echo k > "${R}/boot/vmlinuz-7.3.11"; ln -s vmlinuz-7.3.11 "${R}/boot/vmlinuz-generic"; echo stary > "${IMG}"
    printf '# opis\nKERNEL=/boot/vmlinuz-generic\nGENERATOR=mkinitrd\nAUTO_UPDATE_GRUB=true\n' > "${R}/etc/default/geninitrd"
    _atrapa geninitrd "$1"; _atrapa lsinitrd "printf '%b' '$2'"
    WYNIK=ok; ( GENINITRD="${ATRAPY}/geninitrd"; initrd_build ) > "${T}/wy" 2>&1 || WYNIK=stop
}
DOBRY='-rwxr-xr-x 1 root root 1 Jan 1 init\nusr/lib/dracut/hooks/mount/99-mount-root.sh\n'
_initrd 'echo nowy > "$IMG"' "${DOBRY}"
assert_eq "dobry initrd" "ok" "${WYNIK}"
PILNUJ="${R}/etc/geninitrd.d/pre-install/10-slackware-installer.sh"
printf 'KERNEL=/boot/vmlinuz-generic\n  GENERATOR="mkinitrd"\n' > "${T}/geninitrd.new"
assert_eq "nowy plik z pakietu nie zmieni generatora: geninitrd woła przedtem ten skrypt" "GENERATOR=dracut GENERATOR=dracut" \
    "$( cp "${R}/etc/default/geninitrd" "${T}/kopia"; cp "${T}/geninitrd.new" "${R}/etc/default/geninitrd"
        for _ in 1 2; do SLACKPKG_SNAPSHOT_ROOT="${R}" "${PILNUJ}" >/dev/null; grep GENERATOR "${R}/etc/default/geninitrd"; done | paste -sd' ' -; cp "${T}/kopia" "${R}/etc/default/geninitrd" )"
assert_eq "opcje montowania z live ISO nie trafią do initrd (seclabel z Fedory)" 'hostonly_cmdline="no"' "$(grep -v '^#' "${R}/etc/dracut.conf.d/zz-cmdline.conf")"
assert_eq "generatorem jest dracut, reszta pliku bez zmian" "KERNEL=/boot/vmlinuz-generic GENERATOR=dracut AUTO_UPDATE_GRUB=true" "$(grep -v '^#' "${R}/etc/default/geninitrd" | paste -sd' ' -)"
export DEPMOD_ROBI=1; _atrapa depmod '[ -z "$DEPMOD_ROBI" ] || echo lista > "$SYS_ROOT/lib/modules/$1/modules.dep"'
MODULY="" _initrd 'echo nowy > "$IMG"' "${DOBRY}"
assert_eq "pusta lista modułów po odcięciu prądu: odtworzona" "ok lista" "${WYNIK} $(cat "${R}/lib/modules/7.3.11/modules.dep")"
DEPMOD_ROBI="" MODULY="" _initrd 'echo nowy > "$IMG"' "${DOBRY}"
assert_eq "…a gdy się nie da: stop" "stop" "${WYNIK}"
_initrd 'exit 0' "${DOBRY}"
assert_eq "kod 0, ale bez pliku: stop (stary plik nie uchodzi za nowy)" "stop" "${WYNIK}"
_initrd 'echo nowy > "$IMG"' '-rwx 1 root init\n'
assert_eq "initrd bez montowania roota: stop" "stop" "${WYNIK}"

_initrd 'echo nowy > "$IMG"' ''; _atrapa lsinitrd 'exit 1'
( GENINITRD="${ATRAPY}/geninitrd"; initrd_build ) >/dev/null 2>&1 && WYNIK=ok || WYNIK=stop
assert_eq "initrd, którego nie da się odczytać: stop" "stop" "${WYNIK}"

# Z LUKS ten sam initrd musi jeszcze umieć otworzyć kontener
export LUKS_ENABLED=yes LUKS_KEYFILE_TARGET=/nie-ma-klucza; chown() { :; }
_initrd 'echo nowy > "$IMG"' "${DOBRY}"
assert_eq "LUKS, a initrd bez cryptroot-ask: stop" "stop" "${WYNIK}"
_initrd 'echo nowy > "$IMG"' "${DOBRY}-r 1 root root 1 Jan 1 sbin/cryptroot-ask\n-r 1 root root 1 Jan 1 sbin/cryptsetup\n-r 1 root root 1 Jan 1 etc/crypttab\n"
assert_eq "LUKS, komplet: dobry" "ok" "${WYNIK}"
assert_eq "…i tylko dla roota" "rw-------" "$(file_mode "${IMG}")"
LUKS_ENABLED=no; unset -f chown

echo "=== Końcowa kontrola startu ==="
# _gotowy <plik do opróżnienia albo ""> [wzorzec linii do usunięcia z grub.cfg]
_gotowy() {
    _system; mkdir -p "${R}/boot/grub" "${R}/boot/efi/EFI/Slackware"
    echo k > "${R}/boot/vmlinuz-7.3.11"; echo i > "${R}/boot/initrd-7.3.11.img"
    [[ "$1" == efi ]] || echo e > "${R}/boot/efi/EFI/Slackware/grubx64.efi"
    printf "menuentry 'x' {\n\tlinux\t/@/boot/vmlinuz-7.3.11 root=UUID=1 ro rootflags=subvol=@\n\tinitrd\t/@/boot/initrd-7.3.11.img\n}\n" > "${R}/boot/grub/grub.cfg"
    echo "UUID=1 / btrfs subvol=@ 0 1" > "${R}/etc/fstab"
    if [[ "$1" == *mikrokod* ]]; then
        sed -i 's#initrd\t#&/@/boot/intel-ucode.img /@/boot/amd-ucode.img #' "${R}/boot/grub/grub.cfg"
        echo m > "${R}/boot/amd-ucode.img"
        if [[ "$1" != *brak* ]]; then echo m > "${R}/boot/intel-ucode.img"; fi
        if [[ "$1" == *sam ]]; then sed -i 's# /@/boot/initrd-7.3.11.img##' "${R}/boot/grub/grub.cfg"; fi
    elif [[ "$1" == */* ]]; then : > "${R}/$1"; fi
    if [[ -n "${2:-}" ]]; then sed -i "/$2/d" "${R}/boot/grub/grub.cfg"; fi
    # Drugi wpis jest zawsze dobry: liczy się pierwszy, bo to on startuje sam
    printf "menuentry 'y' {\n\tlinux\t/@/boot/vmlinuz-7.3.11 root=UUID=1 ro rootflags=subvol=@\n\tinitrd\t/@/boot/initrd-7.3.11.img\n}\n" >> "${R}/boot/grub/grub.cfg"
    if [[ -n "${3:-}" ]]; then echo "$3" > "${R}/etc/fstab"; fi
    ( FILESYSTEM=btrfs BTRFS_SUBVOLUMES="@:/"; system_finalize ) >/dev/null 2>&1 && echo ok || echo stop
}
assert_eq "komplet" "ok" "$(_gotowy "")"
_punkty() { mkdir -p "${CHECKPOINT_DIR}"; touch "${CHECKPOINT_DIR}"/{users,fstab,initrd,bootloader}; _gotowy "$@" >/dev/null; command ls "${CHECKPOINT_DIR}" | paste -sd' ' -; }
assert_eq "bez GRUB-a: wznowienie powtórzy jego fazę, a nie stanie na tej samej kontroli" "fstab initrd users" "$(_punkty efi)"
assert_eq "bez initrd: powtórzy initrd i GRUB-a" "fstab users" "$(_punkty boot/initrd-7.3.11.img)"
assert_eq "komplet: punkty zostają" "bootloader fstab initrd users" "$(_punkty "")"
assert_eq "pełny zestaw: mikrokod procesora przed initrd w tej samej linii" "ok" "$(_gotowy mikrokod)"
assert_eq "…którego nie ma na dysku" "stop" "$(_gotowy mikrokod-brak)"
assert_eq "…a initrd w tej linii brakuje" "stop" "$(_gotowy mikrokod-sam)"
assert_eq "pusty initrd" "stop" "$(_gotowy boot/initrd-7.3.11.img)"
assert_eq "grub.cfg bez linii initrd" "stop" "$(_gotowy "" initrd)"
assert_eq "puste jądro" "stop" "$(_gotowy boot/vmlinuz-7.3.11)"
assert_eq "bez programu rozruchowego" "stop" "$(_gotowy efi)"
assert_eq "pusty plik programu rozruchowego" "stop" "$(_gotowy boot/efi/EFI/Slackware/grubx64.efi)"
assert_eq "bez roota w fstab" "stop" "$(_gotowy etc/fstab)"
assert_eq "root w fstab tylko w komentarzu z wcięciem" "stop" "$(_gotowy "" "" "  # / btrfs")"

finish
