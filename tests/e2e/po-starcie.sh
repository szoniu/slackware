#!/usr/bin/env bash
# tests/e2e/po-starcie.sh — kontrola zainstalowanego systemu, uruchamiana w nim samym
# Oczekiwane wartości są z konf.sh. Uruchamia: instalacja.sh sprawdz
set -uo pipefail
zle=0
ok()   { if [[ "$2" == "$3" ]]; then echo "  OK   $1: $3"; else echo "  ŹLE  $1: oczekiwano '$2', jest '$3'"; zle=1; fi; }
tak()  { local o="$1"; shift; if "$@" >/dev/null 2>&1; then echo "  OK   ${o}"; else echo "  ŹLE  ${o}"; zle=1; fi; }
zrodlo() { findmnt -no SOURCE "$1" | sed 's/^[^[]*//'; }

echo "== Start"
echo "  jądro $(uname -r), initrd $(readlink -f /boot/initrd-generic.img) $(du -h "$(readlink -f /boot/initrd-generic.img)" | cut -f1)"
echo "  cmdline: $(cat /proc/cmdline)"
ok "jądro z pakietu" "$(readlink -f /boot/vmlinuz-generic | sed 's/.*vmlinuz-//')" "$(uname -r)"
if [[ "${PACKAGE_SET:-minimal}" == full ]]; then poziom=4; else poziom=3; fi
ok "poziom" "${poziom}" "$(runlevel | awk '{print $2}')"
echo "== Dyski"
if [[ "${FILESYSTEM:-btrfs}" == btrfs ]]; then
    ok "/ na @" "[/@]" "$(zrodlo /)"
    ok "/home na @home" "[/@home]" "$(zrodlo /home)"
    ok "/var/log na @var-log" "[/@var-log]" "$(zrodlo /var/log)"
    ok "/.snapshots na @snapshots" "[/@snapshots]" "$(zrodlo /.snapshots)"
else
    ok "system plików" "${FILESYSTEM}" "$(findmnt -no FSTYPE /)"
    ok "bez subwolumenów i osobnych partycji" "/ / /" "$(for k in / /home /var/log; do findmnt -no TARGET -T "${k}"; done | paste -sd' ' -)"
fi
ok "ESP" "vfat" "$(findmnt -no FSTYPE /boot/efi)"
ok "/dev/shm" "tmpfs" "$(findmnt -no FSTYPE /dev/shm)"
ok "devpts" "devpts" "$(findmnt -no FSTYPE /dev/pts)"
if [[ "${SWAP_TYPE:-zram}" == file && "${FILESYSTEM:-btrfs}" != btrfs ]]; then
    ok "plik wymiany, także po restarcie" "/var/swapfile" "$(awk 'NR > 1 { print $1 }' /proc/swaps | paste -sd' ' -)"
elif [[ "${SWAP_TYPE:-zram}" == file ]]; then
    ok "plik wymiany poza @, także po restarcie" "/swap/swapfile" "$(awk 'NR > 1 { print $1 }' /proc/swaps | paste -sd' ' -)"
    ok "/swap na @swap" "[/@swap]" "$(zrodlo /swap)"
elif [[ "${SWAP_TYPE:-zram}" == partition ]]; then
    ok "partycja wymiany" "partition" "$(awk 'NR > 1 { print $2 }' /proc/swaps | paste -sd' ' -)"
else
    tak "wymiana w zram" grep -q zram /proc/swaps
fi
moze=$(gdbus call --system --dest org.freedesktop.login1 --object-path /org/freedesktop/login1 --method org.freedesktop.login1.Manager.CanHibernate)
if [[ "${HIBERNATION:-no}" == yes ]]; then
    ok "hibernacja: kontrola gotowego systemu" "Hibernation is on" "$(hibernation-setup check | cut -d: -f1)"
    ok "…jądro wie, skąd wstać" "$(sed -n 's/.*resume_offset=\([0-9]*\).*/\1/p' /proc/cmdline | grep . || echo 0)" "$(cat /sys/power/resume_offset)"
    [[ "$(cat /sys/power/resume)" != 0:0 ]] || { echo "  ŹLE  /sys/power/resume puste"; zle=1; }
    ok "…i elogind ją proponuje" "('yes',)" "${moze}"
else
    # "no": zakazana, "na": nie ma gdzie zapisać
    ok "hibernacji nikt nie wybrał: elogind jej nie proponuje" "nie" "$([[ "${moze}" == *\'no\'* || "${moze}" == *\'na\'* ]] && echo nie || echo "${moze}")"
fi
if [[ "${LUKS_ENABLED:-no}" == "yes" ]]; then
    echo "== Szyfrowanie: ${LUKS_VARIANT}"
    dysk=$(cryptsetup status cryptroot | sed -n 's/^ *device: *//p')
    ok "root w kontenerze" "/dev/mapper/cryptroot" "$(findmnt -no SOURCE / | sed 's/\[.*//')"
    dump=$(cryptsetup luksDump "${dysk}")
    kdf=$(sed -n 's/^\tPBKDF: *//p' <<< "${dump}" | paste -sd' ' -)
    case "${LUKS_VARIANT}" in
        luks2-argon2id) ok "luksDump: wersja i KDF hasła, potem klucza" "2 argon2id pbkdf2" "$(awk '/^Version:/{print $2}' <<< "${dump}") ${kdf}" ;;
        luks2-pbkdf2)   ok "luksDump: wersja i KDF hasła, potem klucza" "2 pbkdf2 pbkdf2" "$(awk '/^Version:/{print $2}' <<< "${dump}") ${kdf}" ;;
        luks1)          ok "luksDump: wersja i liczba slotów" "1 2" "$(awk '/^Version:/{print $2}' <<< "${dump}") $(grep -c 'ENABLED' <<< "${dump}")" ;;
        *)              ok "wariant znany skryptowi" "tak" "nie: '${LUKS_VARIANT}'" ;;
    esac
    grep -E 'Time cost|Memory|Threads|Iterations|sector:' <<< "${dump}" | tr -s ' \t' ' ' | paste -sd';' - | sed 's/^/  parametry:/'
    ok "klucz bez praw dla kogokolwiek" "0 root" "$(stat -c '%a %U' /boot/luks-keyfile)"
    tak "klucz otwiera kontener" cryptsetup open --test-passphrase --key-file /boot/luks-keyfile "${dysk}"
    obraz=$(readlink -f /boot/initrd-generic.img)
    ok "initrd tylko dla roota" "600 root" "$(stat -c '%a %U' "${obraz}")"
    tak "w initrd jest ten sam klucz" bash -c 'lsinitrd -f boot/luks-keyfile "$1" | cmp - /boot/luks-keyfile' _ "${obraz}"
    for p in /boot/luks-keyfile "${obraz}" /etc/crypttab; do
        ok "jan nie przeczyta ${p}" "nie" "$(su jan -c "head -c1 ${p}" >/dev/null 2>&1 && echo tak || echo nie)"
    done
    ok "/boot w kontenerze" "/dev/mapper/cryptroot" "$(findmnt -nro SOURCE -T /boot | sed 's/\[.*//')"
    ok "na jawnej partycji EFI tylko GRUB i jego kopia zapasowa" "/boot/efi/EFI/BOOT/BOOTX64.EFI /boot/efi/EFI/Slackware/grubx64.efi" "$(find /boot/efi -type f | sort | paste -sd' ' -)"
    echo "  crypttab: $(cat /etc/crypttab)"
    echo "  crypttab w initrd: $(lsinitrd -f etc/crypttab "${obraz}")"
    ok "TRIM w kontenerze" "${LUKS_ALLOW_DISCARDS:-no}" "$(if dmsetup table cryptroot | grep allow_discards >/dev/null; then echo yes; else echo no; fi)"
    /etc/cron.weekly/fstrim > /tmp/fstrim.log 2>&1; sed 's/^/  fstrim: /' /tmp/fstrim.log
    ok "cotygodniowy fstrim dociera do /" "${LUKS_ALLOW_DISCARDS:-no}" "$(if grep -qE '^/( |:)' /tmp/fstrim.log; then echo yes; else echo no; fi)"
fi
echo "== Ustawienia"
ok "nazwa" "proba.localdomain" "$(hostname)"
ok "język" "pl_PL.UTF-8" "$(env -i bash -lc 'echo $LANG')"
ok "polskie litery w UTF-8" "ą" "$(env -i bash -lc 'printf "\u0105"')"
ok "strefa" "Europe/Warsaw" "$(readlink -f /etc/localtime | sed 's|.*zoneinfo/||')"
tak "polska klawiatura na konsoli" bash -c 'dumpkeys < /dev/tty1 | grep -qi aogonek'
tak "czcionka konsoli ma polskie litery" bash -c 'setfont -C /dev/tty1 -ou /tmp/uni && grep -qi "U+0105" /tmp/uni'
echo "== Konta"
ok "root ma hasło" '$6$' "$(awk -F: '$1=="root"{print substr($2,1,3)}' /etc/shadow)"
# Klawiszami maszyny (czlowiek.sh) nie da się wpisać ó
imie="Jan Próbny"; if [[ "${IMIE_ASCII:-0}" == 1 ]]; then imie="Jan Probny"; fi
ok "jan" "${imie}:/home/jan:/bin/bash" "$(grep '^jan:' /etc/passwd | cut -d: -f5-)"
ok "grupy" "audio cdrom floppy input jan lp netdev plugdev power scanner video wheel" "$(id -nG jan | tr ' ' '\n' | sort | paste -sd' ' -)"
tak "gpg bez demona kluczy" test ! -e /root/.gnupg/common.conf
ok "właściciel /home/jan" "jan" "$(stat -c %U /home/jan)"
tak "jan może użyć sudo" bash -c 'sudo -l -U jan | grep -q "(ALL"'
# Pakiety rozpakowuje tar z live ISO; po nazwach dałby plikom numery kont stamtąd
ok "pomocnik D-Bus: grupa messagebus ze Slackware" "0:81" "$(stat -c %u:%g /usr/libexec/dbus-daemon-launch-helper 2>/dev/null)"
ok "wtmp: grupa utmp, shadow: grupa shadow, poczta roota: grupa mail" "0:22 0:43 0:12" "$(stat -c %u:%g /var/log/wtmp /etc/shadow /var/spool/mail/root 2>/dev/null | paste -sd' ' -)"
[[ ! -d /etc/polkit-1/rules.d ]] || ok "reguły polkit: grupa polkitd" "0:87" "$(stat -c %u:%g /etc/polkit-1/rules.d)"
# Dokumentacja python2 ma numer budującego już w pakiecie (4 pliki)
ok "pliki bez właściciela albo grupy" "" "$(find / -xdev -path /usr/doc -prune -o \( -nouser -o -nogroup \) -print 2>/dev/null | head -5 | paste -sd' ' -)"
echo "== Usługi i sieć"
for p in dbus-daemon elogind-daemon NetworkManager syslogd crond sshd udevd; do tak "działa ${p}" pgrep -x "${p:0:15}"; done
ok "NetworkManager" "connected" "$(nmcli -t -f STATE general 2>/dev/null)"
echo "  resolv.conf: $(grep -v '^#' /etc/resolv.conf | paste -sd' ' -)"
tak "nazwy i https" curl -fsS --max-time 20 -o /dev/null https://www.slackware.com/
if [[ "${PACKAGE_SET:-minimal}" == full ]]; then
    echo "== Zegar"
    tak "działa ntpd" pgrep -x ntpd
    ok "ntpd bierze czas tylko z sieci" "0.pool.ntp.org 1.pool.ntp.org 2.pool.ntp.org 3.pool.ntp.org" "$(awk '$1 == "server" || $1 == "fudge" { print $2 }' /etc/ntp.conf | paste -sd' ' -)"
    # Z VM_RTC='+1 hour' system wstaje z zegarem o godzinę do przodu
    roznica() { local d; d=$(curl -sI --max-time 10 https://www.slackware.com/ | tr -d '\r' | sed -n 's/^[Dd]ate: //p'); echo $(( $(date +%s) - $(date -d "${d:-1970-01-01}" +%s) )); }
    od=${SECONDS}
    while r=$(roznica); [[ ${r#-} -gt 5 && $(( SECONDS - od )) -lt 120 ]]; do sleep 5; done
    ok "czas zgodny z siecią (czekałem $(( SECONDS - od )) s)" "tak" "$([[ ${r#-} -le 5 ]] && echo tak || echo "różnica ${r} s")"
    grep -hi 'hardware clock' /var/log/slackware-installer-outer.log | sed 's/^/  instalator: /'
fi
echo "== Pakiety"
echo "  pakietów: $(command ls /var/lib/pkgtools/packages | wc -l), zajęte: $(df -h / | awk 'NR==2{print $3}')"
braki=$(find /bin /sbin /usr/bin /usr/sbin /lib64 /usr/libexec -maxdepth 1 -type f -perm -u+x -exec ldd {} + 2>/dev/null | awk '/^\//{f=$1} /not found/{print f, $1}' | sort -u)
if [[ -n "${braki}" ]]; then echo "  programy bez bibliotek (krótka lista, część celowo):"; sed 's/^/    /' <<< "${braki}" | head -40; fi
# Po aktualizacji są normalne; polecenie je wypisuje, a decyduje właściciel
[[ -d /var/lib/slackpkg-snapshot ]] || ok "pliki .new" "" "$(find /etc -name '*.new' | paste -sd' ' -)"
echo "== Po instalatorze"
tak "bez katalogu instalatora" test ! -e /var/lib/slackware-installer
ok "hashy haseł nie ma w logach" "" "$(grep -rlF '$6$' /var/log /tmp 2>/dev/null)"
tak "bez pominiętych kroków" test ! -s /var/log/slackware-installer-skipped.log
echo "== slackpkg"
if grep -q 10.0.2.2 /etc/slackpkg/mirrors; then update-ca-certificates >/dev/null 2>&1; fi
# Kod wyjścia to za mało: gdy działa inny slackpkg, ten kończy się od razu z kodem 0
command rm -f /var/lib/slackpkg/pkglist /var/lib/slackpkg/CHECKSUMS.md5*
out=$(slackpkg -batch=on -default_answer=n update 2>&1 < /dev/null); kod=$?
ok "slackpkg update" "0" "${kod}"
tak "…pobrał listę sum" test -s /var/lib/slackpkg/CHECKSUMS.md5
tak "…i zrobił z niej listę pakietów" test -s /var/lib/slackpkg/pkglist
# Obraz DVD nie ma katalogów extra, pasture i testing, stąd 404 z serwera testowego
if grep -iE 'gpg|signature|tampered|not import' <<< "${out}" | sed 's/^/    /' | grep .; then zle=1; fi
echo; if [[ ${zle} -eq 0 ]]; then echo "WSZYSTKO OK"; else echo "SĄ BŁĘDY"; fi
exit "${zle}"
