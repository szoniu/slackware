#!/bin/sh
# /boot/grub/grub-install-slackware.sh - put GRUB on the EFI partition
#
# Run by the installer, by the grub package when it is upgraded
# (GRUB_INSTALL_SCRIPT in /etc/default/grub) and by slackpkg-snapshot. A power
# cut at any point must leave a loader that starts:
#   - The firmware tries EFI/BOOT/BOOTX64.EFI when the usual loader cannot be
#     read. The working loader is copied there before it is replaced.
#   - A loader takes its modules from /boot/grub, and those of another version do
#     not fit. So everything the menu needs is built into the loader itself.
R="${SLACKPKG_SNAPSHOT_ROOT:-}"
ESP="$R/boot/efi"
ID=Slackware
LOADER="$ESP/EFI/$ID/grubx64.efi"
SPARE="$ESP/EFI/BOOT/BOOTX64.EFI"
MODULES="normal configfile linux echo test true sleep search search_fs_uuid search_fs_file search_label
    part_gpt fat btrfs ext2 xfs gzio zstd all_video efi_gop efi_uga video video_fb gfxterm font terminal loadenv
    minicmd ls cat help halt reboot regexp keystatus
    cryptodisk luks luks2 pbkdf2 argon2 gcry_rijndael gcry_sha256 gcry_sha512"

fail() { echo "grub-install-slackware.sh: $*" >&2; exit 1; }

# As one step: a half-written spare is worse than an old one
copy_to_spare() {
    mkdir -p "${SPARE%/*}" && cp "$LOADER" "$SPARE.new" && sync -f "$SPARE.new" && \
        cmp -s "$LOADER" "$SPARE.new" && mv -f "$SPARE.new" "$SPARE" && sync -f "$SPARE"
}

# Does the firmware start our loader from this partition? grub-install 2.16 only
# compares the path and leaves an entry for a partition that is long gone.
entry_exists() {
    efibootmgr -v 2>/dev/null | grep '^Boot[0-9A-Fa-f]*\* ' | grep -iF "GPT,$1," | \
        grep -iF "\\EFI\\$ID\\grubx64.efi" >/dev/null
}

mountpoint -q "$ESP" || mount "$ESP" || fail "$ESP is not mounted"
settings="$R/etc/geninitrd.d/pre-install/10-slackware-installer.sh"
if [ -x "$settings" ]; then "$settings" || fail "cannot write the settings of GRUB"; fi

if [ -s "$LOADER" ]; then copy_to_spare || fail "cannot save the present loader as $SPARE"; fi

modules=""
for m in $MODULES; do
    if [ -f "$R/usr/lib64/grub/x86_64-efi/$m.mod" ]; then modules="$modules $m"; fi
done
grub-install --target=x86_64-efi --efi-directory="$ESP" --bootloader-id="$ID" --recheck \
    --modules="${modules# }" || fail "grub-install failed; the spare loader $SPARE still works"
sync
[ -s "$LOADER" ] || fail "grub-install left no $LOADER"
copy_to_spare || echo "WARNING: $SPARE could not be updated" >&2

device=$(findmnt -nro SOURCE "$ESP" | tail -n 1)
guid=$(blkid -s PARTUUID -o value "$device")
if [ -n "$guid" ] && ! entry_exists "$guid"; then
    disk=$(lsblk -nrpo PKNAME "$device" | head -n 1)
    efibootmgr --create --disk "$disk" --part "${device##*[!0-9]}" \
        --label "$ID" --loader "\\EFI\\$ID\\grubx64.efi" >/dev/null || \
        echo "WARNING: no EFI boot entry for $device; the firmware has to use $SPARE" >&2
fi
exit 0
