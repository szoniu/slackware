#!/usr/bin/env bash
# tests/e2e/gosc.sh — próby na prawdziwym dysku WEWNĄTRZ maszyny testowej
#
# Uruchamia się w maszynie, na live ISO, jako root:
#   vm.sh wgraj && vm.sh ssh bash /root/slackware/tests/e2e/gosc.sh
# Kasuje /dev/sda, ale tylko dysk z numerem seryjnym nadanym przez vm.sh.
source "$(dirname "${BASH_SOURCE[0]}")/../helpers.sh"

DISK=/dev/sda
[[ $(id -u) -eq 0 ]] || { echo "tylko root w maszynie testowej" >&2; exit 2; }
# Numer seryjny nadaje dyskowi vm.sh; żaden prawdziwy dysk go nie ma.
[[ "$(lsblk -dnro SERIAL "${DISK}" 2>/dev/null)" == "SLACKWARE-TEST" ]] || \
    { echo "${DISK} nie jest dyskiem maszyny testowej — nic nie zrobione" >&2; exit 2; }
if findmnt -rno SOURCE / | grep -q "^${DISK}"; then echo "${DISK} to dysk działającego systemu" >&2; exit 2; fi
[[ -b "${DISK}" ]] || { echo "brak ${DISK}" >&2; exit 2; }

load_libs
source "${TUI_DIR}/progress.sh"
DRY_RUN=0
MOUNTPOINT=/mnt/slackware
_head() { dd if="${DISK}" bs=1M count=8 status=none | sha256sum | cut -c1-16; }

echo "=== Wykrywanie na prawdziwym sprzęcie maszyny ==="
detect_all_hardware >/dev/null 2>&1
printf '  dysk: %s\n' "${AVAILABLE_DISKS[@]}"
printf '  karta: %s (%s)\n' "${GPU_DEVICE_NAME}" "${GPU_VENDOR}"
assert_contains "dysk maszyny na liście" "sda|" "${AVAILABLE_DISKS[*]}"
assert_not_contains "napęd z live ISO nie jest dyskiem docelowym" "sr0" "${AVAILABLE_DISKS[*]}"
assert_true "start w trybie UEFI" is_efi
assert_false "UEFI nie jest 32-bitowe" is_efi_32bit
assert_true "sieć działa" has_network
missing=$(FILESYSTEM=btrfs LUKS_ENABLED=yes missing_live_tools | paste -sd' ' -)
echo "  brakuje na tym live ISO: ${missing:-niczego}"

assert_eq "dysk maszyny może być celem" "" "$(disk_problem "${DISK}")"
assert_eq "nośnik live ISO nie może" "is not a whole disk" "$(disk_problem /dev/sr0)"

echo "=== Niedokończony instalator nie rusza dysku ==="
printf "TARGET_DISK='%s'\nFILESYSTEM='btrfs'\nHOSTNAME='x'\nTIMEZONE='UTC'\nLOCALE='en_US.UTF-8'\nUSERNAME='jan'\nROOT_PASSWORD_HASH='x'\nUSER_PASSWORD_HASH='x'\n" "${DISK}" > "${T}/k.conf"
before=$(_head); rc=0
env -u CHECKPOINT_DIR -u MOUNTPOINT -u DRY_RUN GUM_BACKEND=0 bash "${SCRIPT_DIR}/install.sh" --install --force --config "${T}/k.conf" >/dev/null 2>&1 < /dev/null || rc=$?
assert_eq "kod 1" "1" "${rc}"
assert_eq "początek dysku bez zmian" "${before}" "$(_head)"
rc=0; env -u DRY_RUN bash "${SCRIPT_DIR}/install.sh" __chroot_phase --config "${T}/k.conf" >/dev/null 2>&1 < /dev/null || rc=$?
assert_eq "__chroot_phase na live ISO odmawia" "1" "${rc}"

# _install_disks <hasło LUKS albo ""> — faza disks tak, jak robi ją instalator
_install_disks() {
    _LUKS_PASSPHRASE="$1"
    if [[ -n "$1" ]]; then LUKS_ENABLED=yes; else LUKS_ENABLED=no; fi
    TARGET_DISK="${DISK}" PARTITION_SCHEME=auto LUKS_ALLOW_DISCARDS=no
    HOSTNAME=proba TIMEZONE=UTC LOCALE=en_US.UTF-8 USERNAME=jan ROOT_PASSWORD_HASH=x USER_PASSWORD_HASH=x
    ESP_PARTITION="" ROOT_PARTITION="" SWAP_PARTITION="" LUKS_PARTITION=""
    CHECKPOINT_DIR="${T}/checkpoints"; rm -rf "${CHECKPOINT_DIR}"
    disk_plan_reset
    disk_execute_plan && mount_filesystems && luks_ensure_keyfile && checkpoint_set disks && \
        checkpoint_migrate_to_target && _save_config_to_target
}
# _after_reboot — zapomnij wszystko, co instalator trzyma w pamięci i w /tmp
_after_reboot() {
    unmount_filesystems >/dev/null 2>&1
    CHECKPOINT_DIR="${T}/checkpoints"; rm -rf "${CHECKPOINT_DIR}" "${CONFIG_FILE}"
    unset FILESYSTEM BTRFS_SUBVOLUMES HOSTNAME
}
_sources() { findmnt -rno SOURCE,FSTYPE "${MOUNTPOINT}$1" | tr ' ' ':'; }

echo "=== btrfs bez szyfrowania ==="
FILESYSTEM=btrfs SWAP_TYPE=zram BTRFS_SUBVOLUMES="${BTRFS_DEFAULT_SUBVOLUMES}" SWAP_SIZE_MIB=""
rc=0; _install_disks "" >"${T}/krok.log" 2>&1 || rc=$?
assert_eq "partycje, format, montowanie" "0" "${rc}"
[[ ${rc} -eq 0 ]] || tail -15 "${T}/krok.log"
assert_eq "root na @" "/dev/sda2[/@]:btrfs" "$(_sources "")"
assert_eq "/home na @home" "/dev/sda2[/@home]:btrfs" "$(_sources /home)"
assert_eq "/var/log na @var-log" "/dev/sda2[/@var-log]:btrfs" "$(_sources /var/log)"
assert_eq "ESP" "/dev/sda1:vfat" "$(_sources /boot/efi)"
assert_contains "zawartość dysku do pytania o ERASE" "/dev/sda2:" "$(disk_contents "${DISK}")"
_after_reboot
rc=0; try_resume_from_disk >/dev/null 2>&1 || rc=$?
assert_eq "--resume znajduje instalację w @ (void#36)" "0 /dev/sda2" "${rc} ${RESUME_FOUND_PARTITION}"
config_load "${CONFIG_FILE}" >/dev/null 2>&1
assert_eq "…z konfiguracją z dysku" "proba btrfs" "${HOSTNAME:-} ${FILESYSTEM:-}"
assert_true "…pasującą do znalezionej partycji" rebase_on_found_partition
assert_eq "dane wznowienia tylko dla roota" "rwx------" \
    "$(mount_filesystems >/dev/null 2>&1; file_mode "${MOUNTPOINT}${TARGET_STATE_DIR}"; unmount_filesystems >/dev/null 2>&1)"
assert_eq "po skanie nic nie zostaje zamontowane" "" "$(findmnt -rno TARGET -S /dev/sda2 || true)"

echo "=== ext4 z partycją wymiany (void#42) ==="
FILESYSTEM=ext4 SWAP_TYPE=partition SWAP_SIZE_MIB=512; unset BTRFS_SUBVOLUMES
rc=0; _install_disks "" >"${T}/krok.log" 2>&1 || rc=$?
assert_eq "partycje, format, montowanie" "0" "${rc}"
[[ ${rc} -eq 0 ]] || tail -15 "${T}/krok.log"
uuid=$(get_uuid /dev/sda2)
assert_true "partycja wymiany włączona" swap_is_active /dev/sda2
rc=0; swap_setup >"${T}/krok.log" 2>&1 || rc=$?
assert_eq "faza wymiany przechodzi" "0" "${rc}"
assert_eq "UUID partycji bez zmian" "${uuid}" "$(get_uuid /dev/sda2)"
rc=0; mount_filesystems >/dev/null 2>&1 || rc=$?
assert_eq "ponowne montowanie przechodzi" "0" "${rc}"
_after_reboot

if [[ " ${missing} " == *" cryptsetup "* ]]; then
    echo "  POMINIĘTE: brak cryptsetup na tym live ISO"
else
    echo "=== LUKS, a potem druga instalacja na tym samym dysku ==="
    for pass in "pierwsze haslo" "zupelnie inne"; do
        FILESYSTEM=btrfs SWAP_TYPE=zram SWAP_SIZE_MIB="" BTRFS_SUBVOLUMES="${BTRFS_DEFAULT_SUBVOLUMES}"
        rc=0; _install_disks "${pass}" >"${T}/krok.log" 2>&1 || rc=$?
        assert_eq "hasło '${pass}': partycje, LUKS, montowanie" "0" "${rc}"
        [[ ${rc} -eq 0 ]] || tail -15 "${T}/krok.log"
        assert_true "partycja pod mapperem" same_device "$(luks_backing_device cryptroot)" /dev/sda2
        assert_eq "root na mapperze" "/dev/mapper/cryptroot[/@]:btrfs" "$(_sources "")"
        klucz="${MOUNTPOINT}${LUKS_KEYFILE_TARGET}"
        assert_eq "plik klucza bez praw dla kogokolwiek" "---------" "$(file_mode "${klucz}")"
        assert_true "plik klucza otwiera kontener" cryptsetup open --test-passphrase --key-file "${klucz}" /dev/sda2
        assert_eq "klucza nie ma w /tmp" "" "$(find /tmp /var/tmp -type f -size 4096c -exec cmp -s {} "${klucz}" \; -print 2>/dev/null)"
        rm -f "${klucz}"
        rc=0; luks_ensure_keyfile >"${T}/krok.log" 2>&1 || rc=$?
        assert_eq "zgubiony klucz jest odtwarzany" "0" "${rc}"
        assert_true "…i otwiera kontener" cryptsetup open --test-passphrase --key-file "${klucz}" /dev/sda2
        assert_eq "hasła nie ma w logu" "0" "$(grep -cF "${pass}" "${LOG_FILE}" "${T}/krok.log" | awk -F: '{n+=$2} END {print n}')"
        unmount_filesystems >/dev/null 2>&1
        assert_false "kontener zamknięty" test -b /dev/mapper/cryptroot
    done
    echo "=== Ponowna próba bez sprzątania po nieudanej ==="
    FILESYSTEM=btrfs SWAP_TYPE=zram BTRFS_SUBVOLUMES="${BTRFS_DEFAULT_SUBVOLUMES}"
    _install_disks "zupelnie inne" >/dev/null 2>&1
    truncate -s 0 "${MOUNTPOINT}/plik"; chattr +C "${MOUNTPOINT}/plik" 2>/dev/null || true
    dd if=/dev/zero of="${MOUNTPOINT}/plik" bs=1M count=64 status=none; chmod 600 "${MOUNTPOINT}/plik"
    mkswap "${MOUNTPOINT}/plik" >/dev/null 2>&1; swapon "${MOUNTPOINT}/plik"
    assert_eq "plik wymiany na dysku docelowym aktywny" "1" "$(grep -c "${MOUNTPOINT}/plik" /proc/swaps)"
    rc=0; _install_disks "zupelnie inne" >"${T}/krok.log" 2>&1 || rc=$?
    assert_eq "root z LUKS zamontowany, wymiana włączona: druga próba przechodzi" "0" "${rc}"
    [[ ${rc} -eq 0 ]] || tail -15 "${T}/krok.log"
    unmount_filesystems >/dev/null 2>&1
    printf '%s' "zupelnie inne" | cryptsetup open --key-file - /dev/sda2 innanazwa
    rc=0; _install_disks "zupelnie inne" >"${T}/krok.log" 2>&1 || rc=$?
    assert_eq "kontener otwarty pod inną nazwą: zamknięty i próba przechodzi" "0" "${rc}"
    assert_true "jądro zna zapisaną tablicę" _kernel_sees_table
    unmount_filesystems >/dev/null 2>&1

    # LVM udawany przez dmsetup: tak samo trzyma partycję
    if command -v dmsetup >/dev/null; then
        echo "0 2048 linear /dev/sda2 0" | dmsetup create trzymacz
        table=$(sfdisk --dump "${DISK}" | cksum)
        out=$( ( _install_disks "zupelnie inne" ) 2>&1 ) && rc=0 || rc=$?
        assert_eq "coś innego trzyma partycję: stop" "1" "${rc}"
        assert_contains "…z nazwą" "/dev/mapper/trzymacz" "${out}"
        assert_eq "…i tablica partycji bez zmian" "${table}" "$(sfdisk --dump "${DISK}" | cksum)"
        dmsetup remove trzymacz
    fi

    echo "=== Wznowienie z zamkniętego kontenera (void#44) ==="
    _install_disks "zupelnie inne" >/dev/null 2>&1; _after_reboot
    LUKS_ENABLED=no LUKS_PARTITION=""
    NON_INTERACTIVE=1 _LUKS_PASSPHRASE="pierwsze haslo"
    rc=0; try_resume_from_disk >/dev/null 2>&1 || rc=$?
    assert_eq "złe hasło: kod 3 z nazwą partycji" "3 /dev/sda2" "${rc} ${RESUME_LOCKED}"
    assert_false "…i nic nie zostaje otwarte" test -b /dev/mapper/cryptroot
    _LUKS_PASSPHRASE="zupelnie inne"
    rc=0; try_resume_from_disk >/dev/null 2>&1 || rc=$?
    assert_eq "dobre hasło: instalacja znaleziona" "0 /dev/mapper/cryptroot" "${rc} ${RESUME_FOUND_PARTITION}"
    config_load "${CONFIG_FILE}" >/dev/null 2>&1
    assert_true "…konfiguracja pasuje do partycji" rebase_on_found_partition
    LUKS_ALLOW_DISCARDS=yes
    assert_eq "TRIM z konfiguracji dogania otwarty kontener" "0 1" "$(rc_of luks_open_for_resume) $(cryptsetup status cryptroot | grep -c discards)"
    luks_close; LUKS_ALLOW_DISCARDS=no

    LUKS_ENABLED=yes _LUKS_PASSPHRASE="pierwsze haslo"
    assert_eq "stare hasło już nie otwiera" "1" "$(rc_of luks_open_for_resume)"
    _LUKS_PASSPHRASE="zupelnie inne"
    assert_eq "nowe otwiera" "0" "$(rc_of luks_open_for_resume)"
    luks_close
    LUKS_ENABLED=no
fi

wipefs -qa "${DISK}"
finish
