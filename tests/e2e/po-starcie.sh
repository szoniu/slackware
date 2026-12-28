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
ok "poziom" "3" "$(runlevel | awk '{print $2}')"
echo "== Dyski"
ok "/ na @" "[/@]" "$(zrodlo /)"
ok "/home na @home" "[/@home]" "$(zrodlo /home)"
ok "/var/log na @var-log" "[/@var-log]" "$(zrodlo /var/log)"
ok "/.snapshots na @snapshots" "[/@snapshots]" "$(zrodlo /.snapshots)"
ok "ESP" "vfat" "$(findmnt -no FSTYPE /boot/efi)"
ok "/dev/shm" "tmpfs" "$(findmnt -no FSTYPE /dev/shm)"
ok "devpts" "devpts" "$(findmnt -no FSTYPE /dev/pts)"
tak "wymiana w zram" grep -q zram /proc/swaps
echo "== Ustawienia"
ok "nazwa" "proba.localdomain" "$(hostname)"
ok "język" "pl_PL.UTF-8" "$(env -i bash -lc 'echo $LANG')"
ok "polskie litery w UTF-8" "ą" "$(env -i bash -lc 'printf "\u0105"')"
ok "strefa" "Europe/Warsaw" "$(readlink -f /etc/localtime | sed 's|.*zoneinfo/||')"
tak "polska klawiatura na konsoli" bash -c 'dumpkeys < /dev/tty1 | grep -qi aogonek'
tak "czcionka konsoli ma polskie litery" bash -c 'setfont -C /dev/tty1 -ou /tmp/uni && grep -qi "U+0105" /tmp/uni'
echo "== Konta"
ok "root ma hasło" '$6$' "$(awk -F: '$1=="root"{print substr($2,1,3)}' /etc/shadow)"
ok "jan" "Jan Próbny:/home/jan:/bin/bash" "$(grep '^jan:' /etc/passwd | cut -d: -f5-)"
ok "grupy" "audio cdrom floppy input jan lp netdev plugdev power scanner video wheel" "$(id -nG jan | tr ' ' '\n' | sort | paste -sd' ' -)"
ok "właściciel /home/jan" "jan" "$(stat -c %U /home/jan)"
tak "jan może użyć sudo" bash -c 'sudo -l -U jan | grep -q "(ALL"'
echo "== Usługi i sieć"
for p in dbus-daemon elogind-daemon NetworkManager syslogd crond sshd udevd; do tak "działa ${p}" pgrep -x "${p:0:15}"; done
ok "NetworkManager" "connected" "$(nmcli -t -f STATE general 2>/dev/null)"
echo "  resolv.conf: $(grep -v '^#' /etc/resolv.conf | paste -sd' ' -)"
tak "nazwy i https" curl -fsS --max-time 20 -o /dev/null https://www.slackware.com/
echo "== Pakiety"
echo "  pakietów: $(command ls /var/lib/pkgtools/packages | wc -l), zajęte: $(df -h / | awk 'NR==2{print $3}')"
braki=$(find /bin /sbin /usr/bin /usr/sbin /lib64 /usr/libexec -maxdepth 1 -type f -perm -u+x -exec ldd {} + 2>/dev/null | awk '/^\//{f=$1} /not found/{print f, $1}' | sort -u)
if [[ -n "${braki}" ]]; then echo "  programy bez bibliotek (krótka lista, część celowo):"; sed 's/^/    /' <<< "${braki}" | head -40; fi
ok "pliki .new" "" "$(find /etc -name '*.new' | paste -sd' ' -)"
echo "== Po instalatorze"
tak "bez katalogu instalatora" test ! -e /var/lib/slackware-installer
ok "hashy haseł nie ma w logach" "" "$(grep -rlF '$6$' /var/log /tmp 2>/dev/null)"
tak "bez pominiętych kroków" test ! -s /var/log/slackware-installer-skipped.log
echo "== slackpkg"
if grep -q 10.0.2.2 /etc/slackpkg/mirrors; then update-ca-certificates >/dev/null 2>&1; fi
# Kod wyjścia to za mało: gdy działa inny slackpkg, ten kończy się od razu z kodem 0
command rm -f /var/lib/slackpkg/pkglist /var/lib/slackpkg/CHECKSUMS.md5
out=$(slackpkg -batch=on -default_answer=n update 2>&1 < /dev/null); kod=$?
ok "slackpkg update" "0" "${kod}"
tak "…pobrał listę sum" test -s /var/lib/slackpkg/CHECKSUMS.md5
tak "…i zrobił z niej listę pakietów" test -s /var/lib/slackpkg/pkglist
# Obraz DVD nie ma katalogów extra, pasture i testing, stąd 404 z serwera testowego
if grep -iE 'gpg|signature|tampered|not import' <<< "${out}" | sed 's/^/    /' | grep .; then zle=1; fi
echo; if [[ ${zle} -eq 0 ]]; then echo "WSZYSTKO OK"; else echo "SĄ BŁĘDY"; fi
exit "${zle}"
