#!/usr/bin/env bash
# tests/test_system.sh — konta, sudo, fstab, TRIM, wymiana, DNS w systemie docelowym
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs constants logging utils config disk network system swap luks chroot
DRY_RUN=0

echo "=== Konto root nigdy nie zostaje z pustym hasłem ==="
# Pakiet etc instaluje /etc/shadow z linią "root::9804:0:::::".
_root() {
    ( export SYS_ROOT="${T}/puste"; ROOT_PASSWORD_HASH="$1"; unset USERNAME
      SHADOW_FILE="${T}/shadow"; echo 'root::9804:0:::::' > "${SHADOW_FILE}"
      _set_password_hash() { [[ "${BREAK:-0}" == 0 ]] && sed -i "s|^root::|root:$2:|" "${SHADOW_FILE}"; return 0; }
      usermod() { [[ "${BREAK:-0}" == 0 ]] && sed -i "s|^root::|root:$2:|" "${SHADOW_FILE}"; return 0; }
      system_create_users ) >/dev/null 2>&1 && echo "ok $(cat "${T}/shadow")" || echo "stop"
}
assert_eq "hash ustawiony" 'ok root:$6$x$y:9804:0:::::' "$(_root '$6$x$y')"
assert_eq "bez hasha konto jest zamknięte" 'ok root:!:9804:0:::::' "$(_root '')"
assert_eq "pominięty krok ustawiania hasła zatrzymuje instalację" "stop" "$(BREAK=1 _root '$6$x$y')"

echo "=== Grupy użytkownika z /etc/group systemu ==="
printf 'root:x:0:root\nwheel:x:10:root\naudio:x:17:root,pulse\nvideo:x:18:sddm\n' > "${T}/grupy"
out=$( ( export SYS_ROOT="${T}/puste"; ROOT_PASSWORD_HASH='$6$a' USERNAME=jan USER_GROUPS="wheel,audio,video,nie-ma,oot,r..t,.*"; export GROUP_FILE="${T}/grupy" SHADOW_FILE=/dev/null
         _set_password_hash() { :; }; _configure_sudo_wheel() { :; }; id() { return 1; }; useradd() { echo "useradd $*"; }
         getent() { return 1; }; system_create_users; cat "${LOG_FILE}" ) 2>/dev/null )
assert_contains "istniejące grupy, bez programu getent" "useradd -m -G wheel,audio,video -s" "${out}"

# Prąd zgasł po useradd: /etc/passwd był już na dysku, a grupa i /home/jan jeszcze nie.
# System wstawał, a jan nie miał katalogu domowego (29.12.2026, w maszynie).
_konto() {
    ( export SYS_ROOT="${T}/konto"; rm -rf "${SYS_ROOT}"; mkdir -p "${SYS_ROOT}/etc/skel" "${SYS_ROOT}/home"; echo ustawienie > "${SYS_ROOT}/etc/skel/.screenrc"
      USERNAME=jan ROOT_PASSWORD_HASH=x PASSWD_FILE="${T}/passwd" GROUP_FILE="${T}/grupy" SHADOW_FILE="${T}/shadow"
      printf 'root:x:0:0::/root:/bin/bash\njan:x:%s:1000:Jan:/home/jan:/bin/bash\n' "$(id -u)" > "${PASSWD_FILE}"
      printf 'wheel:x:10:\n%s' "$1" > "${GROUP_FILE}"; echo 'root:x:1::::::' > "${SHADOW_FILE}"
      _set_password_hash() { :; }; _configure_sudo_wheel() { :; }; id() { echo 1000; }; S="${T}/konto.slad"; : > "${S}"; usermod() { echo "usermod $*" >> "${S}"; }
      groupadd() { echo "groupadd $*" >> "${S}"; }; chown() { echo "chown $*" >> "${S}"; }; eval "${2:-}"
      system_create_users >/dev/null 2>&1; cat "${S}" "${SYS_ROOT}/home/jan/.screenrc" )
}
assert_eq "konto bez grupy i katalogu domowego: jedno i drugie powstaje" \
    "usermod -G wheel -s /bin/bash jan|groupadd -g 1000 jan|chown -R $(id -u):1000 ${T}/konto/home/jan|ustawienie" "$(_konto '' | paste -sd'|' -)"
assert_eq "plik z /etc/skel urwany do zera: przywrócony, grupa już jest" \
    "usermod -G wheel -s /bin/bash jan|chown -R $(id -u):1000 ${T}/konto/home/jan|ustawienie" \
    "$(_konto $'jan:x:1000:\n' 'mkdir -p "${SYS_ROOT}/home/jan"; : > "${SYS_ROOT}/home/jan/.screenrc"' | paste -sd'|' -)"
_konto $'jan:x:1000:\n' 'mkdir -p "${SYS_ROOT}/home/jan"; chmod 711 "${SYS_ROOT}/home/jan"' >/dev/null
assert_eq "prawa istniejącego katalogu domowego zostają, nie przechodzą z /etc/skel" "rwx--x--x" "$(file_mode "${T}/konto/home/jan")"
_konto '' 'echo "HOME_MODE 0700" > "${SYS_ROOT}/etc/login.defs"' >/dev/null
assert_eq "nowy dostaje te, które dałby useradd" "rwx------" "$(file_mode "${T}/konto/home/jan")"
_konto '' 'echo "UMASK 077" > "${SYS_ROOT}/etc/login.defs"' >/dev/null
assert_eq "…także z samego UMASK" "rwx------" "$(file_mode "${T}/konto/home/jan")"
# useradd zakłada katalog z prawami 0, a właściwe nadaje na końcu
_konto $'jan:x:1000:\n' 'mkdir -p "${SYS_ROOT}/home/jan"; chmod 0 "${SYS_ROOT}/home/jan"' >/dev/null
assert_eq "urwany przed nadaniem praw: dostaje zwykłe, nie zostaje zamknięty" "rwxr-xr-x" "$(file_mode "${T}/konto/home/jan")"
_konto $'jan:x:1000:\n' 'mkdir -p "${SYS_ROOT}/home/jan"; chmod 755 "${SYS_ROOT}/home/jan"; echo "HOME_MODE 0700" > "${SYS_ROOT}/etc/login.defs"; stat() { echo "0 755"; }' >/dev/null
assert_eq "…a oddany użytkownikowi jeszcze nie został: prawa z ustawień" "rwx------" "$(file_mode "${T}/konto/home/jan")"
# Drugie odcięcie tuż po oddaniu: katalog jest już jego, więc następny raz nic nie poprawi
assert_eq "prawa są nadane, zanim katalog jest jego" "rwxr-xr-x" "$(_konto '' 'chown() { file_mode "${SYS_ROOT}/home/jan" > "${S}.prawa"; }' >/dev/null; cat "${T}/konto.slad.prawa")"
_konto '' >/dev/null
assert_eq "…a bez ustawienia zwykłe" "rwxr-xr-x" "$(file_mode "${T}/konto/home/jan")"

# useradd i chpasswd piszą obok i zmieniają nazwę; po odcięciu prądu zostawała kopia z hashami
_konto '' 'touch "${SYS_ROOT}"/etc/{shadow.ciomTZntL,passwd.cioABCDEF,gshadow.lock,passwd.812,passwd,passwd-,shadow.new,shadow.cio}' >/dev/null
assert_eq "resztki po przerwanym useradd i chpasswd znikają, inne pliki zostają" "passwd passwd- shadow.cio shadow.new skel" \
    "$(find "${T}/konto/etc" -mindepth 1 -maxdepth 1 -printf '%f\n' | LC_ALL=C sort | paste -sd' ' -)"

echo "=== Profil Wi-Fi z live ISO nie zostaje w /tmp systemu ==="
_profil() { ( WIFI_PROFILE_STAGE="${T}/wifi"; echo psk=x > "${T}/wifi"; mkdir() { :; }; install() { return "$1"; }; eval "install() { return $1; }"
              install_staged_wifi_profile >/dev/null 2>&1; [[ -e "${T}/wifi" ]] && echo jest || echo "nie ma" ); }
assert_eq "zainstalowany" "nie ma" "$(_profil 0)"
assert_eq "…a gdy się nie udało, też nie" "nie ma" "$(_profil 1)"

echo "=== sudo dla grupy wheel ==="
_sudo() { rm -rf "${T}/s"; mkdir -p "${T}/s/etc"; [[ -z "$1" ]] || printf '%b' "$1" > "${T}/s/etc/sudoers"
          SUDO_ROOT="${T}/s" _configure_sudo_wheel >/dev/null 2>&1 && echo ok || echo stop; }
D="${T}/s/etc/sudoers.d/10-wheel"
assert_eq "plik dodatkowy przy @includedir" "ok" "$(_sudo '@includedir /etc/sudoers.d\n')"
assert_eq "treść" "%wheel ALL=(ALL:ALL) ALL" "$(cat "${D}")"
assert_eq "prawa 0440" "r--r-----" "$(file_mode "${D}")"
assert_eq "stary zapis #includedir" "ok" "$(_sudo '#includedir /etc/sudoers.d\n')"
assert_eq "bez includedir: odkomentowana linia" "ok" "$(_sudo '# %wheel ALL=(ALL:ALL) ALL\n')"
assert_eq "nic nie pasuje: błąd, a nie cisza" "stop" "$(_sudo 'root ALL=(ALL) ALL\n')"
assert_eq "brak sudoers: błąd" "stop" "$(_sudo '')"

echo "=== fstab ==="
get_uuid() { echo "U-${1##*/}"; }
_fstab() { ( export FSTAB_ROOT="${T}/f"; mkdir -p "${FSTAB_ROOT}/etc"
             ROOT_PARTITION=/dev/sda3 ESP_PARTITION=/dev/sda1 SWAP_PARTITION=/dev/sda2
             generate_fstab >/dev/null 2>&1; awk '!/^#/ {print $1, $2, $3, $4}' "${FSTAB_ROOT}/etc/fstab" ); }
out=$(FILESYSTEM=btrfs BTRFS_SUBVOLUMES="@:/:@home:/home" SWAP_TYPE=partition _fstab)
assert_contains "root na @" "UUID=U-sda3 / btrfs subvol=@,compress=zstd,noatime,defaults" "${out}"
assert_contains "@home" "UUID=U-sda3 /home btrfs subvol=@home," "${out}"
assert_contains "ESP" "UUID=U-sda1 /boot/efi vfat" "${out}"
assert_contains "partycja wymiany" "UUID=U-sda2 none swap" "${out}"
assert_not_contains "bez tmpfs na /tmp: budowanie pakietów się w nim nie zmieści" " /tmp " "${out}"
assert_contains "/dev/shm: rc.udev montuje je według fstab" "tmpfs /dev/shm tmpfs nosuid,nodev,noexec" "${out}"
assert_contains "devpts z grupą tty" "devpts /dev/pts devpts gid=5,mode=620" "${out}"
out=$(FILESYSTEM=btrfs BTRFS_SUBVOLUMES="" SWAP_TYPE=zram _fstab)
assert_contains "btrfs bez subwolumenów: root bez subvol=" "/ btrfs compress=zstd,noatime,defaults" "${out}"
assert_not_contains "stara partycja wymiany nie wchodzi przy zram" "swap" "${out}"
unset -f get_uuid

echo "=== Partycja wymiany nie jest formatowana drugi raz (void#42) ==="
BIN="${T}/bin"; mkdir -p "${BIN}"
for c in mkswap swapon; do
    printf '#!/bin/sh\necho "%s $*" >> "%s/swap.log"\n' "${c}" "${T}" > "${BIN}/${c}"; chmod +x "${BIN}/${c}"
done
_swap() {   # <aktywna 0/1> <sygnatura> → polecenia
    ( export PATH="${BIN}:${PATH}" PROC_SWAPS="${T}/swaps" ZRAM_ROOT="${T}/z"
      : > "${T}/swap.log"
      echo "Filename Type Size Used Priority" > "${PROC_SWAPS}"
      [[ "$1" == 1 ]] && echo "/dev/vda2 partition 1048572 0 -2" >> "${PROC_SWAPS}"
      eval "blkid() { echo '$2'; }"
      SWAP_TYPE=partition SWAP_PARTITION=/dev/vda2
      swap_setup >/dev/null 2>&1
      paste -sd'|' "${T}/swap.log" )
}
assert_eq "aktywna: nic do zrobienia" "" "$(_swap 1 swap)"
assert_eq "sformatowana, nieaktywna: tylko swapon" "swapon /dev/vda2" "$(_swap 0 swap)"
assert_eq "bez sygnatury: format i swapon" "mkswap -L swap /dev/vda2|swapon /dev/vda2" "$(_swap 0 '')"

echo "=== zram według /etc/default/zram ==="
_zram() { mkdir -p "${T}/z/etc/default"; printf '%b' "$2" > "${T}/z/etc/default/zram"
          ( ZRAM_ROOT="${T}/z" SWAP_TYPE="$1" swap_setup >/dev/null 2>&1 )
          ( . "${T}/z/etc/default/zram"; echo "${ZRAM_ENABLE} $(grep -c ZRAM_ENABLE "${T}/z/etc/default/zram")" ); }
assert_eq "zram wybrany" "1 1" "$(_zram zram 'ZRAM_ENABLE=0\nX=1\n')"
assert_eq "inny wybór wyłącza zram, który Slackware ma włączony" "0 1" "$(_zram none 'ZRAM_ENABLE=1\nX=1\n')"
assert_eq "linia w komentarzu" "1 1" "$(_zram zram '#ZRAM_ENABLE=0\n')"
assert_eq "plik bez tej linii" "0 1" "$(_zram none 'X=1\n')"

echo "=== Plik wymiany na własnym subwolumenie ==="
_plik() { ( export PATH="${BIN}:${PATH}" PROC_SWAPS="${T}/swaps" ZRAM_ROOT="${T}/z"; : > "${T}/swap.log"; echo Filename > "${PROC_SWAPS}"
            btrfs() { echo "btrfs ${*: -1}" >> "${T}/swap.log"; }; dd() { echo "dd $1 $2" >> "${T}/swap.log"; }; install() { :; }; rm() { :; }; grep() { return 0; }
            FILESYSTEM="$1" BTRFS_SUBVOLUMES="$2" SWAP_TYPE=file SWAP_SIZE_MIB=64
            swap_setup >/dev/null 2>&1; paste -sd'|' "${T}/swap.log" ); }
assert_eq "btrfs z @: poza @, którego migawki inaczej się nie da zrobić" "btrfs /swap/swapfile|swapon /swap/swapfile" "$(_plik btrfs "@:/:@swap:/swap")"
assert_eq "btrfs bez subwolumenów" "btrfs /var/swapfile|swapon /var/swapfile" "$(_plik btrfs "")"
assert_eq "ext4" "dd if=/dev/zero of=/var/swapfile|mkswap /var/swapfile|swapon /var/swapfile" "$(_plik ext4 "")"

echo "=== Cotygodniowy TRIM ==="
_trim() { ( export TRIM_ROOT="${T}/t"; rm -rf "${TRIM_ROOT}"; mkdir -p "${TRIM_ROOT}/sys/block/sda/queue"
            echo "$1" > "${TRIM_ROOT}/sys/block/sda/queue/rotational"
            TARGET_DISK=/dev/sda setup_periodic_trim 2>&1 ); }
_trim 0 >/dev/null
assert_true "SSD: skrypt jest wykonywalny" test -x "${T}/t/etc/cron.weekly/fstrim"
assert_true "…i poprawny dla sh" sh -n "${T}/t/etc/cron.weekly/fstrim"
_trim 1 >/dev/null
assert_false "dysk obrotowy: nic" test -e "${T}/t/etc/cron.weekly/fstrim"
assert_contains "LUKS bez zgody na discard: ostrzeżenie" "will NOT trim" "$(LUKS_ENABLED=yes LUKS_ALLOW_DISCARDS=no _trim 0)"
assert_not_contains "LUKS ze zgodą: bez ostrzeżenia" "will NOT trim" "$(LUKS_ENABLED=yes LUKS_ALLOW_DISCARDS=yes _trim 0)"

echo "=== resolv.conf z live ISO nie zostaje w systemie ==="
_dns() { rm -rf "${MOUNTPOINT}"; mkdir -p "${MOUNTPOINT}/etc/rc.d"; echo "nameserver 192.0.2.1" > "${MOUNTPOINT}/etc/resolv.conf"
         install -m "$1" /dev/null "${MOUNTPOINT}/etc/rc.d/rc.networkmanager"
         ( DRY_RUN="${2:-0}"; drop_dns_info ) >/dev/null 2>&1
         [[ -f "${MOUNTPOINT}/etc/resolv.conf" ]] && echo zostaje || echo usunięty; }
assert_eq "NetworkManager włączony: usunięty" "usunięty" "$(_dns 755)"
assert_eq "NetworkManager wyłączony: zostaje, bo nic by go nie odtworzyło" "zostaje" "$(_dns 644)"
assert_eq "próba na sucho nie rusza pliku" "zostaje" "$(_dns 755 1)"

finish
