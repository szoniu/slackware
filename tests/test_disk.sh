#!/usr/bin/env bash
# tests/test_disk.sh — plan partycjonowania, czekanie na węzły, montowanie btrfs
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs constants logging utils resume dialog config hardware disk swap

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
                  *mkfs*) echo "mkfs:$(grep -oE '/dev/[a-z0-9/]+' <<< "$*" | tail -1)" ;;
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
    "sfdisk czekaj:/dev/sda1 czekaj:/dev/sda2 mkfs:/dev/sda1 luksFormat luksOpen mkfs:/dev/mapper/proba0" "$(_steps)"
# Otwarty kontener o tej nazwie należy do innego dysku (naszego już by nie było
# po sprzątaniu). mkfs sformatowałby tamten.
LUKS_NAME=control    # /dev/mapper/control istnieje na każdym Linuksie z dm
if [[ -e /dev/mapper/control ]]; then
    assert_eq "zajęta nazwa kontenera: stop, zanim cokolwiek zapisano" "STOP" "$(_steps)"
fi
LUKS_ENABLED=no LUKS_NAME=cryptroot
assert_eq "węzeł się nie pojawił: stop, nic nie jest formatowane" "sfdisk czekaj:/dev/sda1 czekaj:/dev/sda2 STOP" "$(MISSING=/dev/sda2 _steps)"

echo "=== Zwolnienie dysku przed partycjonowaniem ==="
# Dysk po nieudanej próbie z LUKS: root zamontowany z mappera, plik wymiany
# włączony w chroocie, dwa kontenery. /dev/sdaa to inny dysk.
printf '%s\n' '/dev/sda1 /mnt/s/boot/efi vfat rw 0 0' '/dev/mapper/cryptroot /mnt/s btrfs rw 0 0' \
    '/dev/mapper/cryptroot /mnt/s/home btrfs rw 0 0' '/dev/sda3 /run/media/Moj\040dysk ext4 rw 0 0' \
    '/dev/sdaa1 /mnt/inny ext4 rw 0 0' '/dev/mapper/inny /srv ext4 rw 0 0' > "${T}/mounts"
printf '%s\n' 'Filename Type' '/mnt/s/var/swapfile file 1 0 -2' '/dev/sda4 partition 1 0 -3' '/dev/sdaa2 partition 1 0 -4' '/inny/swapfile file 1 0 -5' > "${T}/swaps"
# _cleanup <urządzenia po zamknięciu kontenerów> — ślad poleceń
_cleanup() {
    ( LEFT="$1" DRY_RUN=0 PROC_MOUNTS="${T}/mounts" PROC_SWAPS="${T}/swaps" TARGET_DISK=/dev/sda
      rm -f "${T}/closed" "${T}/slad"
      lsblk() {
          printf '%s\n' '/dev/sda disk' '/dev/sda1 part' '/dev/sda2 part'
          if [[ -e "${T}/closed" ]]; then [[ -z "${LEFT}" ]] || echo "${LEFT}"; else echo '/dev/mapper/cryptroot crypt'; echo '/dev/mapper/stary crypt'; fi
          printf '%s\n' '/dev/sda3 part' '/dev/sda4 part'
      }
      findmnt() { case "$*" in */mnt/s/*) echo '/dev/mapper/cryptroot[/@]' ;; *) echo /dev/sdb1 ;; esac; }
      umount() { echo "umount:${*: -1}" >> "${T}/slad"; }
      swapoff() { echo "swapoff:$1" >> "${T}/slad"; }
      cryptsetup() { echo "$1:$2" >> "${T}/slad"; touch "${T}/closed"; }
      cleanup_target_disk ) > /dev/null 2>"${T}/err" && echo ok || echo stop
}
assert_eq "dysk zwolniony" "ok" "$(_cleanup '')"
assert_eq "wymiana, potem montowania od najgłębszych, na końcu kontenery; inne dyski nietknięte" \
    "swapoff:/mnt/s/var/swapfile swapoff:/dev/sda4 umount:/run/media/Moj dysk umount:/mnt/s/home umount:/mnt/s/boot/efi umount:/mnt/s close:cryptroot close:stary" \
    "$(paste -sd' ' "${T}/slad")"
assert_eq "aktywny LVM: stop przed zapisem" "stop" "$(_cleanup '/dev/mapper/vg-root lvm')"
assert_contains "…z nazwą tego, co trzyma dysk" "/dev/mapper/vg-root (lvm)" "$(cat "${T}/err")"

# Ta sama partycja pod inną nazwą: /proc pokazuje tę, pod którą ją zamontowano (#11)
mkdir -p "${T}/dev/by-uuid"; touch "${T}/dev/sda1" "${T}/dev/dm-0" "${T}/dev/sdb1"
ln -s ../sda1 "${T}/dev/by-uuid/AAAA"; ln -s dm-0 "${T}/dev/cryptroot"; ln -s ../sdb1 "${T}/dev/by-uuid/BBBB"
out=$( DRY_RUN=0 TARGET_DISK="${T}/dev/sda" PROC_MOUNTS="${T}/mounts-uuid" PROC_SWAPS="${T}/swaps-dm"
       printf '%s\n' "${T}/dev/by-uuid/AAAA /mnt/uuid ext4 rw 0 0" "${T}/dev/by-uuid/BBBB /mnt/inny ext4 rw 0 0" "tmpfs /tmp tmpfs rw 0 0" > "${PROC_MOUNTS}"
       printf 'Filename\n%s partition 1 0 -2\n' "${T}/dev/dm-0" > "${PROC_SWAPS}"
       eval "$(declare -f cleanup_target_disk | sed "s#/dev/\\*#${T}/dev/*#")"
       lsblk() { case "$*" in *TYPE*) echo "${T}/dev/sda disk" ;; *) printf '%s\n' "${T}/dev/sda" "${T}/dev/sda1" "${T}/dev/cryptroot" ;; esac; }
       umount() { echo "umount:${*: -1}"; }; swapoff() { echo "swapoff:${1##*/}"; }
       cleanup_target_disk 2>/dev/null | grep -E '^(umount|swapoff)' | paste -sd' ' - )
assert_eq "zamontowane przez by-uuid i wymiana pod nazwą dm: zwolnione, cudzy dysk nie" "swapoff:dm-0 umount:/mnt/uuid" "${out}"
# udev pisze spację w etykiecie jako \x20, a /proc każdy ukośnik jako \134
mkdir -p "${T}/dev/by-label"; ln -s ../sda1 "${T}/dev/by-label/MOJ\\x20DYSK"
out=$( DRY_RUN=0 TARGET_DISK="${T}/dev/sda" PROC_MOUNTS="${T}/mounts-label" PROC_SWAPS="${T}/brak"
       printf '%s\n' "${T}/dev/by-label/MOJ\\134x20DYSK /mnt/etykieta ext4 rw 0 0" > "${PROC_MOUNTS}"
       eval "$(declare -f cleanup_target_disk | sed "s#/dev/\\*#${T}/dev/*#")"
       lsblk() { case "$*" in *TYPE*) echo "${T}/dev/sda disk" ;; *) printf '%s\n' "${T}/dev/sda" "${T}/dev/sda1" ;; esac; }
       umount() { echo "umount:${*: -1}"; }; cleanup_target_disk 2>/dev/null | grep '^umount' )
assert_eq "partycja zamontowana po etykiecie ze spacją" "umount:/mnt/etykieta" "${out}"

echo "=== Jądro musi znać nową tablicę ==="
# _sees <początek i rozmiar sda2 w sysfs> <rozmiar sektora>
_sees() {
    ( SYSFS_BLOCK="${T}/sys" TARGET_DISK=/dev/sda; rm -rf "${T:?}/sys"; mkdir -p "${T}/sys/sda1" "${T}/sys/sda2"
      echo 2048 > "${T}/sys/sda1/start"; echo 1048576 > "${T}/sys/sda1/size"
      if [[ -n "$1" ]]; then echo "${1% *}" > "${T}/sys/sda2/start"; echo "${1#* }" > "${T}/sys/sda2/size"; fi
      SEC="$2" F=$(( $2 / 512 ))
      sfdisk() {
          printf 'label: gpt\nunit: sectors\nsector-size: %s\n\n' "${SEC}"
          printf '/dev/sda%s : start= %8s, size= %8s, type=X\n' 1 $(( 2048 / F )) $(( 1048576 / F )) 2 $(( 1050624 / F )) $(( 8192 / F ))
      }
      _kernel_sees_table && echo zgodna || echo stara )
}
assert_eq "nowe granice" "zgodna" "$(_sees '1050624 8192' 512)"
assert_eq "dysk z sektorem 4096" "zgodna" "$(_sees '1050624 8192' 4096)"
assert_eq "węzeł o tej samej nazwie, ale stare granice" "stara" "$(_sees '1050624 999' 512)"
assert_eq "partycji jeszcze nie ma" "stara" "$(_sees '' 512)"
out=$( ( TARGET_DISK=/dev/sda; _kernel_sees_table() { return 1; }; partprobe() { return 1; }; blockdev() { return 1; }; udevadm() { :; }; sleep() { :; }
         _reread_partition_table ) 2>&1 ) && rc=0 || rc=$?
assert_eq "jądro zostaje przy starej: stop zamiast formatowania" "1" "${rc}"
assert_contains "…z powodem" "still uses the old one" "${out}"

echo "=== Dysk podany dowiązaniem ==="
ln -s /dev/sda "${T}/by-id"
assert_eq "dysk podany dowiązaniem: partycje od prawdziwej nazwy" "/dev/sda /dev/sda1" \
    "$(TARGET_DISK="${T}/by-id"; disk_plan_auto 2>/dev/null; echo "${TARGET_DISK} ${ESP_PARTITION}")"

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
        # Bez własnego IFS: dwukropek z układu nie może wyciekać do wołanych funkcji
        mount() { echo "mount ${*//${MOUNTPOINT}/T}" >> "${CALLS}"; }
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
    "mount /dev/fake2 T|create @|create @home|umount|mount -o subvol=@,compress=zstd,noatime /dev/fake2 T|mount --make-private T|mount -o subvol=@home,compress=zstd,noatime /dev/fake2 T/home
układ=[@:/:@home:/home]" "$(_btrfs_mounts 0)"
assert_contains "nieustawiony układ: domyślny" "układ=[${BTRFS_DEFAULT_SUBVOLUMES}]" "$(unset BTRFS_SUBVOLUMES; _btrfs_mounts 0)"
BTRFS_SUBVOLUMES=""
assert_eq "pusty układ: root bez subvol=, nic nie powstaje" \
    "mount /dev/fake2 T|umount|mount -o compress=zstd,noatime /dev/fake2 T|mount --make-private T
układ=[]" "$(_btrfs_mounts 0)"
assert_eq "pusty układ, ale @ już jest: montowane @ i zapisane w układzie" \
    "mount /dev/fake2 T|umount|mount -o subvol=@,compress=zstd,noatime /dev/fake2 T|mount --make-private T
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

assert_contains "kropka w nazwie subwolumenu to kropka, nie dowolny znak" "create @a.b" \
    "$( BTRFS_SUBVOLUMES="@:/:@a.b:/srv" DRY_RUN=0 FILESYSTEM=btrfs ROOT_PARTITION=/dev/f2 ESP_PARTITION=/dev/f1 SWAP_TYPE=zram MOUNTPOINT="${T}/kropka"
        mountpoint() { return 1; }; mount() { :; }; umount() { :; }; try() { shift; "$@"; }
        btrfs() { case "$2" in list) echo "ID 256 gen 9 top level 5 path @"; echo "ID 257 gen 9 top level 5 path @axb" ;; create) echo "create ${3##*/}" ;; esac; }
        mount_filesystems 2>/dev/null )"

# Nieudany odczyt to nie to samo co brak subwolumenów (#11)
_bez_listy() {
    ( BTRFS_SUBVOLUMES="$1" DRY_RUN=0 FILESYSTEM=btrfs ROOT_PARTITION=/dev/f2 ESP_PARTITION=/dev/f1 SWAP_TYPE=zram MOUNTPOINT="${T}/bez-listy"
      mountpoint() { return 1; }; mount() { echo "mount $*"; }; umount() { echo umount; }; try() { shift; "$@"; }
      btrfs() { case "$2" in list) return 1 ;; create) echo UTWORZONY ;; esac; }
      mount_filesystems 2>/dev/null | grep -vF 'INFO' ) || true
}
for uklad in "" "@:/"; do
    assert_eq "subwolumenów nie da się odczytać (układ '${uklad}'): stop, odmontowane, nic nie powstaje" "mount /dev/f2 ${T}/bez-listy umount" "$(_bez_listy "${uklad}" | paste -sd' ' -)"
done

out=$( DRY_RUN=0 FILESYSTEM=ext4 ROOT_PARTITION=/dev/f2 ESP_PARTITION=/dev/f1 SWAP_TYPE=zram MOUNTPOINT="${T}/ext"
       mountpoint() { return 1; }; mount() { echo "mount ${*//${T}\/ext/T}"; }; try() { shift; "$@"; }
       mount_filesystems 2>/dev/null | grep -v INFO | paste -sd'|' - )
assert_eq "ext4: cel prywatny, zanim cokolwiek trafi pod niego" "mount /dev/f2 T|mount --make-private T|mount /dev/f1 T/boot/efi" "${out}"

echo "=== Odmontowanie na koniec wyłącza plik wymiany ==="
out=$( DRY_RUN=0 SWAP_TYPE=file LUKS_ENABLED=yes PROC_SWAPS="${T}/swaps2" MOUNTPOINT="${T}/cel"
       printf 'Filename\n%s\n' "${T}/cel/var/swapfile file 1 0 -2" > "${PROC_SWAPS}"
       swapoff() { echo "swapoff"; }; luks_close() { echo "luks_close"; }; umount() { :; }
       unmount_filesystems 2>/dev/null | paste -sd' ' - )
assert_eq "przed zamknięciem kontenera" "swapoff luks_close" "${out}"
out=$( DRY_RUN=0 SWAP_TYPE=file PROC_SWAPS="${T}/swaps2" MOUNTPOINT="${T}/cel"
       printf 'Filename\n%s\n' "${T}/cel/swap/swapfile file 1 0 -2" > "${PROC_SWAPS}"
       swapoff() { echo "swapoff ${1#"${T}/cel"}"; }; umount() { :; }
       unmount_filesystems 2>/dev/null )
assert_eq "także z własnego subwolumenu" "swapoff /swap/swapfile" "${out}"

out=$( DRY_RUN=0 SWAP_TYPE=zram LUKS_ENABLED=yes; sync() { echo sync; }; _unmount_target() { echo odmontowanie; }; luks_close() { echo zamkniecie; }
       unmount_filesystems 2>/dev/null | grep -v INFO | paste -sd' ' - )
assert_eq "wszystko na dysku, zanim ktoś wciśnie wyłącznik" "sync odmontowanie sync zamkniecie" "${out}"

echo "=== Plik wymiany dostaje własny subwolumen ==="
_uklad() { ( export DRY_RUN=1 TARGET_DISK=/dev/sdz FILESYSTEM="$1" SWAP_TYPE="$2"; if [[ "$3" == brak ]]; then unset BTRFS_SUBVOLUMES; else BTRFS_SUBVOLUMES="$3"; fi
             disk_plan_auto >/dev/null 2>&1; disk_plan_auto >/dev/null 2>&1; echo "${BTRFS_SUBVOLUMES-brak} $(swap_file_path)" ); }
assert_eq "układ domyślny, dwa razy" "${BTRFS_DEFAULT_SUBVOLUMES}:@swap:/swap /swap/swapfile" "$(_uklad btrfs file brak)"
assert_eq "własny układ" "@:/:@swap:/swap /swap/swapfile" "$(_uklad btrfs file "@:/")"
assert_eq "coś już jest w /swap" "@:/:@w:/swap /swap/swapfile" "$(_uklad btrfs file "@:/:@w:/swap")"
assert_eq "bez subwolumenów: zwykły plik" " /var/swapfile" "$(_uklad btrfs file "")"
assert_eq "instalacja zaczęta starszą wersją, bez @swap: stare miejsce" "/var/swapfile" "$(FILESYSTEM=btrfs BTRFS_SUBVOLUMES="@:/" swap_file_path)"
assert_eq "zram: układ bez zmian" "@:/ /var/swapfile" "$(_uklad btrfs zram "@:/")"
assert_eq "ext4: bez subwolumenów" "brak /var/swapfile" "$(_uklad ext4 file brak)"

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
