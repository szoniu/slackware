#!/usr/bin/env bash
# tests/test_hardware.sh — dyski, firmware, karty graficzne, inne systemy
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs constants logging utils hardware

echo "=== Dyski: model ze spacją nie przesuwa pól (void#39, gentoo#16) ==="
# Linie w postaci, jaką daje `lsblk -P` z util-linux 2.41.
lsblk() {
    [[ "$*" == *-dPno* ]] || { echo "BEZ -P: $*" >&2; return 1; }
    cat <<'OUT'
NAME="nvme0n1" SIZE="931.5G" MODEL="Samsung SSD 990 PRO 1TB" TRAN="nvme" TYPE="disk" RO="0"
NAME="sda" SIZE="14.9G" MODEL="" TRAN="usb" TYPE="disk" RO="0"
NAME="vda" SIZE="40G" MODEL="" TRAN="" TYPE="disk" RO="0"
NAME="sdb" SIZE="1T" MODEL="WDC|WD10" TRAN="sata" TYPE="disk" RO="0"
NAME="mmcblk0boot0" SIZE="4M" MODEL="" TRAN="" TYPE="disk" RO="1"
NAME="sr0" SIZE="1024M" MODEL="DVD-RW" TRAN="sata" TYPE="rom" RO="0"
NAME="loop0" SIZE="2G" MODEL="" TRAN="" TYPE="loop" RO="1"
NAME="zram0" SIZE="8G" MODEL="" TRAN="" TYPE="disk" RO="0"
OUT
}
detect_disks 2>/dev/null
assert_eq "model w całości, transport na swoim miejscu" "nvme0n1|931.5G|Samsung SSD 990 PRO 1TB|nvme" "${AVAILABLE_DISKS[0]}"
assert_eq "brak modelu nie przesuwa transportu" "sda|14.9G|unknown|usb" "${AVAILABLE_DISKS[1]}"
assert_eq "dysk wirtualny bez modelu i transportu" "vda|40G|unknown|unknown" "${AVAILABLE_DISKS[2]}"
assert_eq "kreska w modelu nie psuje listy" "sdb|1T|WDC WD10|sata" "${AVAILABLE_DISKS[3]}"
assert_eq "bez napędów, loop, zram i dysków tylko do odczytu" "4" "${#AVAILABLE_DISKS[@]}"

echo "=== Zawartość dysku do pytania o ERASE ==="
declare -gA DETECTED_OSES=([/dev/sda2]="openSUSE Tumbleweed")
lsblk() {
    cat <<'OUT'
PATH="/dev/sda" TYPE="disk" SIZE="1T" FSTYPE="" LABEL="" MOUNTPOINT=""
PATH="/dev/sda1" TYPE="part" SIZE="512M" FSTYPE="vfat" LABEL="EFI" MOUNTPOINT="/run/media/x"
PATH="/dev/sda2" TYPE="part" SIZE="500G" FSTYPE="btrfs" LABEL="" MOUNTPOINT=""
PATH="/dev/sda3" TYPE="part" SIZE="400G" FSTYPE="" LABEL="" MOUNTPOINT=""
OUT
}
out=$(disk_contents /dev/sda)
assert_eq "trzy partycje, bez samego dysku" "3" "$(wc -l <<< "${out}" | tr -d ' ')"
assert_contains "rozpoznany system z nazwy" "/dev/sda2: 500G btrfs [openSUSE Tumbleweed]" "${out}"
# macOS i BitLocker na starszym live ISO nie mają FSTYPE; mimo to są na liście.
assert_contains "partycja nie do odczytania też się liczy" "/dev/sda3: 400G unknown contents" "${out}"
assert_contains "zamontowana partycja jest oznaczona" "IN USE" "${out}"
lsblk() { echo 'PATH="/dev/sdc" TYPE="disk" SIZE="1T" FSTYPE="" LABEL="" MOUNTPOINT=""'; }
assert_eq "czysty dysk: nic do pokazania" "" "$(disk_contents /dev/sdc)"
lsblk() { echo 'PATH="/dev/sdc" TYPE="disk" SIZE="1T" FSTYPE="ext4" LABEL="dane" MOUNTPOINT=""'; }
assert_contains "system plików na całym dysku" '/dev/sdc: 1T ext4 "dane"' "$(disk_contents /dev/sdc)"
lsblk() { return 1; }
assert_eq "błąd odczytu to nie to samo co pusty dysk" "1" "$(rc_of disk_contents /dev/sdc)"
lsblk() { :; }
assert_eq "pusta odpowiedź też nie" "1" "$(rc_of disk_contents /dev/sdc)"

echo "=== Dysk z pliku konfiguracji ==="
_problem() { ( OUT="$1"; lsblk() { printf '%b' "${OUT}"; }; disk_problem /dev/x ); }
assert_eq "cały dysk" "" "$(_problem 'PATH="/dev/x" TYPE="disk" RO="0" MOUNTPOINT=""\nPATH="/dev/x1" TYPE="part" RO="0" MOUNTPOINT="/run/media/pendrive"\n')"
assert_eq "partycja zamiast dysku" "is not a whole disk" "$(_problem 'PATH="/dev/x1" TYPE="part" RO="0" MOUNTPOINT=""\n')"
assert_eq "tylko do odczytu" "is read-only" "$(_problem 'PATH="/dev/x" TYPE="disk" RO="1" MOUNTPOINT=""\n')"
for m in / /run/initramfs/live /run/archiso/bootmnt /cdrom; do
    assert_eq "nośnik działającego systemu (${m})" "holds the running live system" \
        "$(_problem "PATH=\"/dev/x\" TYPE=\"disk\" RO=\"0\" MOUNTPOINT=\"\"\nPATH=\"/dev/x1\" TYPE=\"part\" RO=\"0\" MOUNTPOINT=\"${m}\"\n")"
done
# lsblk podaje w MOUNTPOINT tylko jeden z punktów, a / i /home to na btrfs ta sama partycja
assert_eq "działający system, gdy pierwszy z punktów montowania to co innego" "holds the running live system" \
    "$( lsblk() { echo 'PATH="/dev/x" TYPE="disk" RO="0" MOUNTPOINT=""'
                  if [[ "$*" == *MOUNTPOINTS* ]]; then echo 'PATH="/dev/x2" TYPE="part" RO="0" MOUNTPOINTS="/var/lib/docker\x0a/home\x0a/"'; else echo 'PATH="/dev/x2" TYPE="part" RO="0" MOUNTPOINT="/var/lib/docker"'; fi; }; disk_problem /dev/x )"
assert_eq "starszy lsblk nie zna MOUNTPOINTS: pytany po staremu" "holds the running live system" \
    "$( lsblk() { [[ "$*" != *MOUNTPOINTS* ]] || return 1; printf '%s\n' 'PATH="/dev/x" TYPE="disk" RO="0" MOUNTPOINT="/"'; }; disk_problem /dev/x )"
assert_contains "zawartość dysku: wszystkie punkty" "mounted at /home /" \
    "$( lsblk() { printf '%s\n' 'PATH="/dev/x" TYPE="disk" SIZE="1T" FSTYPE="" LABEL="" MOUNTPOINTS=""' 'PATH="/dev/x2" TYPE="part" SIZE="1T" FSTYPE="btrfs" LABEL="" MOUNTPOINTS="/home\x0a/"'; }; disk_contents /dev/x )"
assert_eq "nie da się sprawdzić" "cannot be examined" "$( lsblk() { return 1; }; disk_problem /dev/x )"
unset -f lsblk

echo "=== 32-bitowe UEFI (void#39, gentoo#11) ==="
_efi() { ( export EFI_SYSFS="${T}/efi"; rm -rf "${EFI_SYSFS}"
           if [[ "$1" != "bios" ]]; then mkdir -p "${EFI_SYSFS}"; fi
           if [[ "$1" =~ ^[0-9]+$ ]]; then echo "$1" > "${EFI_SYSFS}/fw_platform_size"; fi
           is_efi && printf efi || printf bios
           is_efi_32bit && echo " 32" || echo " ok" ); }
assert_eq "64-bitowe" "efi ok" "$(_efi 64)"
assert_eq "32-bitowe" "efi 32" "$(_efi 32)"
assert_eq "stare jądro bez fw_platform_size" "efi ok" "$(_efi stare)"
assert_eq "BIOS" "bios ok" "$(_efi bios)"

echo "=== Secure Boot ==="
_sb() { ( export EFI_SYSFS="${T}/sb"; rm -rf "${EFI_SYSFS}"; mkdir -p "${EFI_SYSFS}/efivars"
          if [[ -n "$1" ]]; then printf "\\006\\000\\000\\000\\00$1" > "${EFI_SYSFS}/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"; fi
          if is_secure_boot; then echo tak; else echo nie; fi ); }
assert_eq "włączony" "tak" "$(_sb 1)"
assert_eq "wyłączony" "nie" "$(_sb 0)"
assert_eq "bez zmiennych firmware'u: nie wiadomo, więc nie zatrzymuje" "nie" "$(_sb "")"
_preflight() { ( eval "$(sed -n '/^preflight_checks() {/,/^}/p' "${SCRIPT_DIR}/install.sh")"
    is_root() { :; }; is_supported_arch() { :; }; is_efi() { :; }; is_efi_32bit() { return 1; }; is_secure_boot() { :; }
    ensure_dns() { echo DALEJ; exit 0; }; DRY_RUN=0 FORCE="$1"; preflight_checks 2>&1 ) || true; }
# Trzy odmowy, po których dysk zostaje nietknięty; --force żadnej nie omija
for odmowa in "is_efi() { return 1; }|UEFI boot mode required" "is_efi_32bit() { return 0; }|32-bit UEFI" "is_supported_arch() { return 1; }|Only x86_64"; do
    out=$( ( eval "$(sed -n '/^preflight_checks() {/,/^}/p' "${SCRIPT_DIR}/install.sh")"
             is_root() { :; }; is_supported_arch() { :; }; is_efi() { :; }; is_efi_32bit() { return 1; }; is_secure_boot() { return 1; }
             ensure_dns() { echo DALEJ; exit 0; }; eval "${odmowa%%|*}"; DRY_RUN=0 FORCE=1; preflight_checks ) 2>&1 || true )
    assert_contains "odmowa: ${odmowa#*|}" "${odmowa#*|}" "${out}"
    assert_not_contains "…i dalej nie idzie" "DALEJ" "${out}"
done
assert_contains "instalacja z pliku staje przed dyskiem" "Secure Boot is on" "$(_preflight 0)"
assert_contains "…a --force przepuszcza" "DALEJ" "$(_preflight 1)"

echo "=== Preflight bez sieci i bez zegara ==="
# _bez_sieci <co leży na dysku: "" albo started> — czy wznowienie może iść dalej
_bez_sieci() { ( eval "$(sed -n '/^preflight_checks() {/,/^}/p' "${SCRIPT_DIR}/install.sh")"
    for f in is_root is_supported_arch is_efi ensure_dns; do eval "${f}() { :; }"; done; is_efi_32bit() { return 1; }; is_secure_boot() { return 1; }
    has_network() { return "${SIEC:-1}"; }; mountpoint() { return 0; }; timeout() { shift; "$@"; }; pgrep() { return 1; }; missing_live_tools() { :; }; pkg_probe() { echo SERWER; }
    command() { [[ "$*" != *chronyc ]] && [[ "$*" == *ntpdate || "$*" != "-v "* ]]; }; ntpdate() { return 1; }
    MOUNTPOINT="${T}/bez-sieci"; rm -rf "${MOUNTPOINT}"; mkdir -p "$(_pkg_dir)"; [[ -z "$1" ]] || touch "$(_pkg_dir)/$1"
    DRY_RUN=0 FORCE=0 NON_INTERACTIVE=1; preflight_checks ) 2>&1 || echo STOP; }
source "${LIB_DIR}/pkg.sh"
out=$(_bez_sieci started)
assert_contains "komplet pakietów na dysku: --resume idzie dalej bez sieci" "going on with the packages" "${out}"
assert_contains "…do końca kontroli" "Preflight checks passed" "${out}"
assert_contains "…a bez sieci o czas nawet nie pyta, bo ntpd czekałby bez końca" "Without a network the clock stays" "${out}"
out=$(SIEC=0 _bez_sieci "")
assert_contains "z siecią, ale bez serwera czasu: nie zatrzymuje instalacji bez obsługi" "Preflight checks passed" "${out}"
assert_contains "…tylko mówi o tym" "Could not sync the clock" "${out}"
out=$(_bez_sieci "")
assert_contains "pakietów jeszcze nie ma: stop" "Network connectivity required" "${out}"
assert_contains "…naprawdę" "STOP" "${out}"

echo "=== Karty graficzne ==="
_gpu() { ( GPUS="$1"; lspci() { printf '%s\n' "${GPUS}"; }
           detect_gpu >/dev/null 2>&1
           echo "${GPU_VENDOR}/${HYBRID_GPU}/${IGPU_VENDOR}/${DGPU_VENDOR}" ); }
INTEL="00:02.0 VGA compatible controller [0300]: Intel Corporation Raptor Lake [8086:a7a0]"
NVIDIA="01:00.0 3D controller [0302]: NVIDIA Corporation AD107M [10de:28e0]"
AMD_I="c1:00.0 VGA compatible controller [0300]: AMD Phoenix1 [1002:15bf]"
AMD_D="03:00.0 VGA compatible controller [0300]: AMD Navi 33 [1002:7480]"
QEMU="00:01.0 VGA compatible controller [0300]: Device [1234:1111] (rev 02)"
assert_eq "Intel + NVIDIA" "nvidia/yes/intel/nvidia" "$(_gpu "${INTEL}"$'\n'"${NVIDIA}")"
assert_eq "AMD + NVIDIA: AMD jest zintegrowana mimo wysokiej szyny" "nvidia/yes/amd/nvidia" "$(_gpu "${AMD_I}"$'\n'"${NVIDIA}")"
assert_eq "Intel + AMD" "amd/yes/intel/amd" "$(_gpu "${INTEL}"$'\n'"${AMD_D}")"
assert_eq "dwie AMD" "amd/yes/amd/amd" "$(_gpu "${AMD_I}"$'\n'"${AMD_D}")"
assert_eq "jedna karta" "intel/no//" "$(_gpu "${INTEL}")"
assert_eq "karta maszyny wirtualnej: nieznana, bez obietnicy sterownika (void#38)" "unknown/no//" "$(_gpu "${QEMU}")"
assert_eq "brak karty" "unknown/no//" "$(_gpu "")"
lspci() { echo "${INTEL}"; }
( set -e; detect_gpu ) >/dev/null 2>&1 && rc=0 || rc=$?
assert_eq "pod set -e funkcja kończy się kodem 0" "0" "${rc}"
unset -f lspci
AVAILABLE_DISKS=() DETECTED_OSES=() GPU_VENDOR=unknown GPU_DEVICE_NAME="Device [1234:1111]"
assert_not_contains "podsumowanie sprzętu nie obiecuje sterownika (void#38)" "Driver" "$(get_hardware_summary)"

echo "=== Inne systemy: zapis i odczyt listy ==="
declare -gA DETECTED_OSES=([/dev/sda2]="Windows (system)" [/dev/sda5]="Dziwny|OS=1")
serialize_detected_oses
WINDOWS_DETECTED=0 LINUX_DETECTED=0 DETECTED_OSES=()
deserialize_detected_oses
assert_eq "Windows wraca" "Windows (system)" "${DETECTED_OSES[/dev/sda2]:-}"
assert_eq "znaki | i = w nazwie nie psują zapisu" "Dziwny-OS-1" "${DETECTED_OSES[/dev/sda5]:-}"
assert_eq "flagi odtworzone" "1 1" "${WINDOWS_DETECTED} ${LINUX_DETECTED}"
DETECTED_OSES_SERIALIZED=""; WINDOWS_DETECTED=0; LINUX_DETECTED=0
deserialize_detected_oses
assert_eq "pusta lista" "0" "${#DETECTED_OSES[@]}"

echo "=== Narzędzia na live ISO ==="
mkdir -p "${T}/bin"
_missing() { ( unset -f lsblk; PATH="${T}/bin"; hash -r; missing_live_tools ) | paste -sd' ' -; }
FILESYSTEM=btrfs LUKS_ENABLED=yes SWAP_TYPE=zram
out=$(PATH="${T}/bin:${PATH}" _missing)
assert_contains "brak narzędzi btrfs zgłoszony przed dotknięciem dysku" "mkfs.btrfs" "${out}"
assert_contains "cryptsetup, gdy włączone szyfrowanie" "cryptsetup" "${out}"
FILESYSTEM=ext4 LUKS_ENABLED=no
out=$(_missing)
assert_not_contains "bez szyfrowania cryptsetup nie jest wymagany" "cryptsetup" "${out}"
assert_not_contains "przy ext4 narzędzia btrfs też nie" "btrfs" "${out}"

echo "=== Szukanie innych systemów niczego nie zapisuje ==="
out=$( mkdir -p "${T}/obce"; TMPDIR="${T}"
       lsblk() { printf '%s\n' '/dev/sdb1 ext4' '/dev/sdb2 xfs' '/dev/sdb3 btrfs' '/dev/sdb4 ntfs'; }; findmnt() { return 1; }; umount() { :; }
       blockdev() { if [[ "$1" == --getro ]]; then echo 0; else echo "$1" >> "${T}/obce/opcje"; fi; }
       mount() { echo "$2 $3" >> "${T}/obce/opcje"; return 32; }
       detect_installed_oses >/dev/null 2>&1; paste -sd'|' "${T}/obce/opcje" )
assert_eq "bez odtwarzania dziennika cudzego systemu, a na czas montowania samo urządzenie tylko do odczytu" \
    "--setro|ro,noload /dev/sdb1|--setrw|--setro|ro,norecovery /dev/sdb2|--setrw|--setro|ro,rescue=nologreplay /dev/sdb3|--setrw|--setro|ro,rescue=nologreplay,subvol=@ /dev/sdb3|--setrw|--setro|ro /dev/sdb4|--setrw" "${out}"
out=$( blockdev() { if [[ "$1" == --getro ]]; then echo 1; else echo "$1"; fi; }; mount() { :; }; umount() { :; }; mount_untouched /dev/x ext4 /m; release_untouched /m )
assert_eq "urządzenie, które już było tylko do odczytu, takie zostaje" "" "${out}"
# btrfs na dwóch dyskach: findmnt zna tylko pierwszy. Blokada drugiego psułaby zapisy działającego systemu.
mkdir -p "${T}/sys/fs/btrfs/u-u-i-d/devices" "${T}/sys/class/block/sdx3/holders"; touch "${T}/sys/fs/btrfs/u-u-i-d/devices/sdx2" "${T}/sys/class/block/sdx3/holders/dm-0"
_uzywane() { ( export SYSFS_ROOT="${T}/sys"; findmnt() { [[ "${*: -1}" == /dev/sdx1 ]]; }; mount() { echo "$2"; }; umount() { :; }
               blockdev() { if [[ "$1" == --getro ]]; then echo "${STAN-0}"; else echo "$1"; fi; }; rc=0; mount_untouched "$1" btrfs /m subvol=@ || rc=$?; release_untouched /m || true; echo "kod ${rc}" ) | paste -sd' ' -; }
assert_eq "zamontowane: bez blokady" "ro,subvol=@ kod 0" "$(_uzywane /dev/sdx1)"
assert_eq "drugi dysk zamontowanego btrfs: bez blokady" "ro,subvol=@ kod 0" "$(_uzywane /dev/sdx2)"
assert_eq "partycja pod LUKS albo LVM: bez blokady" "ro,subvol=@ kod 0" "$(_uzywane /dev/sdx3)"
assert_eq "wolna: z blokadą" "--setro ro,rescue=nologreplay,subvol=@ --setrw kod 0" "$(_uzywane /dev/sdx4)"
assert_eq "blokady nie da się założyć: nic nie jest montowane" "kod 1" "$(STAN='' _uzywane /dev/sdx4)"

finish
