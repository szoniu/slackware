#!/usr/bin/env bash
# tests/test_disk.sh — plan partycjonowania, czekanie na węzły, montowanie btrfs
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs constants logging utils resume dialog config hardware disk

_plan() { printf '%s\n' "${DISK_ACTIONS[@]%%|||*}" | paste -sd'|' -; }

echo "=== Plan: cały dysk ==="
TARGET_DISK=/dev/sda FILESYSTEM=ext4 SWAP_TYPE=zram LUKS_ENABLED=no
disk_plan_auto 2>/dev/null
assert_eq "ESP i root" "/dev/sda1 /dev/sda2" "${ESP_PARTITION} ${ROOT_PARTITION}"
assert_eq "kroki" "Create GPT partition table and partitions on /dev/sda|Format ESP as FAT32|Format root as ext4" "$(_plan)"
assert_contains "tablica GPT z ESP i Linuksem" "label: gpt" "${DISK_STDIN[0]}"
assert_contains "typ ESP" "${GPT_TYPE_EFI}" "${DISK_STDIN[0]}"
assert_contains "typ roota" "${GPT_TYPE_LINUX}" "${DISK_STDIN[0]}"

TARGET_DISK=/dev/nvme0n1 FILESYSTEM=btrfs SWAP_TYPE=partition SWAP_SIZE_MIB=2048
disk_plan_auto 2>/dev/null
assert_eq "NVMe: partycje z literą p" "/dev/nvme0n1p1 /dev/nvme0n1p2 /dev/nvme0n1p3" \
    "${ESP_PARTITION} ${SWAP_PARTITION} ${ROOT_PARTITION}"
assert_contains "rozmiar wymiany" "size=2048MiB, type=${GPT_TYPE_SWAP}" "${DISK_STDIN[0]}"
assert_eq "lista stdin równa liście kroków" "${#DISK_ACTIONS[@]}" "${#DISK_STDIN[@]}"
assert_eq "próba na sucho przechodzi" "0" "$(rc_of disk_execute_plan)"

SWAP_TYPE=zram SWAP_PARTITION=/dev/stary5 LUKS_PARTITION=/dev/stary6
disk_plan_auto 2>/dev/null
assert_eq "plan nie dziedziczy starych partycji" "[][]" "[${SWAP_PARTITION}][${LUKS_PARTITION}]"

echo "=== Tylko cały dysk: inny schemat zatrzymuje się przed zapisem ==="
for scheme in dual-boot manual; do
    out=$( ( DRY_RUN=0 DISK_ACTIONS=() PARTITION_SCHEME="${scheme}"
             cleanup_target_disk() { echo RUSZYŁO; }; try() { echo RUSZYŁO; }
             disk_execute_plan ) 2>&1 ) && rc=0 || rc=$?
    assert_eq "${scheme}: kod 1" "1" "${rc}"
    assert_not_contains "${scheme}: nic nie ruszyło" "RUSZYŁO" "${out}"
done

echo "=== Czekanie na węzły partycji ==="
start=$(date +%s)
assert_eq "brak urządzenia: porażka" "1" "$(rc_of wait_for_block_device /nie/ma 2)"
elapsed=$(( $(date +%s) - start ))
assert_true "czeka naprawdę (${elapsed} s)" test "${elapsed}" -ge 2
assert_true "i nie dłużej niż trzeba" test "${elapsed}" -le 8
assert_eq "pusty argument to nic" "0" "$(rc_of wait_for_block_device "")"

# _steps — kolejność prawdziwych kroków disk_execute_plan. Czekanie musi paść
# zaraz po sfdisk: mkfs jest następnym krokiem tej samej listy (void#19).
_steps() {
    ( DRY_RUN=0 DISK_ACTIONS=() PARTITION_SCHEME=auto _LUKS_PASSPHRASE=tajnehaslo
      : > "${T}/steps"
      try() { case "$*" in
                  *sfdisk*) echo sfdisk ;; *luksFormat*) echo luksFormat ;; *luksOpen*) echo luksOpen ;;
                  *luksAddKey*) echo luksAddKey ;; *mkfs*) echo "mkfs:$(grep -oE '/dev/[a-z0-9/]+' <<< "$*" | tail -1)" ;;
                  *) echo "$1" ;; esac >> "${T}/steps"; }
      cleanup_target_disk() { :; }; _reread_partition_table() { :; }
      wait_for_block_device() { echo "czekaj:$1" >> "${T}/steps"; [[ "$1" != "${MISSING:-}" ]]; }
      ( disk_execute_plan ) >/dev/null 2>&1 || echo "STOP" >> "${T}/steps"
      paste -sd' ' "${T}/steps" )
}
TARGET_DISK=/dev/sda FILESYSTEM=btrfs SWAP_TYPE=zram LUKS_ENABLED=no
assert_eq "bez szyfrowania" "sfdisk czekaj:/dev/sda1 czekaj:/dev/sda2 mkfs:/dev/sda1 mkfs:/dev/sda2" "$(_steps)"
LUKS_ENABLED=yes LUKS_NAME=proba0   # nazwa, której maszyna z testami na pewno nie używa
assert_eq "LUKS: czeka na partycję, nie na mapper; mkfs dopiero po otwarciu" \
    "sfdisk czekaj:/dev/sda1 czekaj:/dev/sda2 mkfs:/dev/sda1 luksFormat luksOpen luksAddKey mkfs:/dev/mapper/proba0" "$(_steps)"
# Otwarty kontener o tej nazwie należy do innego dysku (naszego już by nie było
# po sprzątaniu). mkfs sformatowałby tamten.
LUKS_NAME=control    # /dev/mapper/control istnieje na każdym Linuksie z dm
if [[ -e /dev/mapper/control ]]; then
    assert_eq "zajęta nazwa kontenera: stop, zanim cokolwiek zapisano" "STOP" "$(_steps)"
fi
LUKS_ENABLED=no LUKS_NAME=cryptroot
( export MISSING=/dev/sda2; _steps > "${T}/wynik" ) || true
assert_not_contains "węzeł się nie pojawił: nic nie jest formatowane" "mkfs" "$(cat "${T}/steps")"

echo "=== btrfs: z układem i bez subwolumenów (void#35) ==="
# _btrfs_mounts <czy @ jest już na dysku 0/1> — prawdziwy mount_filesystems
# z zaślepkami zamiast mount/umount/btrfs. Wypisuje montowania i układ.
_btrfs_mounts() {
    (
        local has_at="$1"
        CALLS="${T}/mnt.log"; : > "${CALLS}"
        MOUNTPOINT="${T}/target"; rm -rf "${MOUNTPOINT}"
        DRY_RUN=0 FILESYSTEM=btrfs ROOT_PARTITION=/dev/fake2 ESP_PARTITION=/dev/fake1 SWAP_TYPE=zram
        mountpoint() { return 1; }
        # mount_filesystems ma lokalne IFS=":", które widać też tutaj.
        mount() { local IFS=" "; echo "mount ${*//${MOUNTPOINT}/T}" >> "${CALLS}"; }
        umount() { echo "umount" >> "${CALLS}"; }
        btrfs() {
            case "$1 $2" in
                "subvolume list")   [[ "${has_at}" -eq 1 ]] && echo "ID 256 gen 9 top level 5 path @"; return 0 ;;
                "subvolume create") echo "create ${3##*/}" >> "${CALLS}" ;;
            esac
        }
        try() { shift; "$@"; }
        mount_filesystems >/dev/null 2>&1
        grep -v '/dev/fake1' "${CALLS}" | paste -sd'|' -
        echo "układ=[${BTRFS_SUBVOLUMES-unset}]"
    )
}
BTRFS_SUBVOLUMES="@:/:@home:/home"
assert_eq "układ @/@home: utworzony i zamontowany" \
    "mount /dev/fake2 T|create @|create @home|umount|mount -o subvol=@,compress=zstd,noatime /dev/fake2 T|mount -o subvol=@home,compress=zstd,noatime /dev/fake2 T/home
układ=[@:/:@home:/home]" "$(_btrfs_mounts 0)"
assert_contains "nieustawiony układ: domyślny" "układ=[${BTRFS_DEFAULT_SUBVOLUMES}]" "$(unset BTRFS_SUBVOLUMES; _btrfs_mounts 0)"
BTRFS_SUBVOLUMES=""
assert_eq "pusty układ: root bez subvol=, nic nie powstaje" \
    "mount /dev/fake2 T|umount|mount -o compress=zstd,noatime /dev/fake2 T
układ=[]" "$(_btrfs_mounts 0)"
assert_eq "pusty układ, ale @ już jest: montowane @ i zapisane w układzie" \
    "mount /dev/fake2 T|umount|mount -o subvol=@,compress=zstd,noatime /dev/fake2 T
układ=[@:/]" "$(_btrfs_mounts 1)"

# Drugi przebieg w tej samej sesji: root zamontowany, plik kreatora mówi "pusto".
_remounted() {
    ( MOUNTPOINT="${T}/target"; mkdir -p "${MOUNTPOINT}"
      DRY_RUN=0 FILESYSTEM=btrfs ROOT_PARTITION=/dev/fake2 ESP_PARTITION=/dev/fake1 SWAP_TYPE=zram BTRFS_SUBVOLUMES=""
      mountpoint() { return 0; }
      eval "findmnt() { echo 'rw,noatime,subvolid=256,subvol=$1'; }"
      mount_filesystems >/dev/null 2>&1; echo "[${BTRFS_SUBVOLUMES}]" )
}
assert_eq "root już zamontowany z @" "[@:/]" "$(_remounted /@)"
assert_eq "root już zamontowany bez subwolumenu" "[]" "$(_remounted /)"

_on_at() { btrfs_root_on_subvolume && echo tak || echo nie; }
assert_eq "root na @: układ z @" "tak" "$(FILESYSTEM=btrfs BTRFS_SUBVOLUMES="@:/" _on_at)"
assert_eq "root na @: nikt nie wybierał" "tak" "$(unset BTRFS_SUBVOLUMES; FILESYSTEM=btrfs _on_at)"
assert_eq "root na @: pusty układ" "nie" "$(FILESYSTEM=btrfs BTRFS_SUBVOLUMES="" _on_at)"
assert_eq "root na @: ext4" "nie" "$(FILESYSTEM=ext4 BTRFS_SUBVOLUMES="@:/" _on_at)"

echo "=== Ponowne montowanie nie włącza drugi raz aktywnej wymiany ==="
_remount_swap() {
    ( MOUNTPOINT="${T}/target"; mkdir -p "${MOUNTPOINT}"
      DRY_RUN=0 FILESYSTEM=ext4 ROOT_PARTITION=/dev/f3 ESP_PARTITION=/dev/f1 SWAP_TYPE=partition SWAP_PARTITION=/dev/f2
      PROC_SWAPS="${T}/swaps"; printf 'Filename\n%s\n' "$1" > "${PROC_SWAPS}"
      mountpoint() { return 0; }; try() { shift; echo "$*"; }
      mount_filesystems 2>/dev/null )
}
assert_eq "aktywna: bez swapon" "" "$(_remount_swap '/dev/f2 partition 1 0 -2')"
assert_eq "nieaktywna: swapon" "swapon /dev/f2" "$(_remount_swap '')"

finish
