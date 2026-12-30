#!/bin/sh
# /boot/grub/grub-install-slackware.sh - put GRUB on the EFI partition
#
# Run by the installer, by the grub package when it is upgraded
# (GRUB_INSTALL_SCRIPT in /etc/default/grub) and by slackpkg-snapshot. A power
# cut at any point must leave a loader that starts:
#   - The firmware tries EFI/BOOT/BOOTX64.EFI when the usual loader cannot be
#     read. That is a copy of the last one that has started this machine. It can
#     also be chosen in the menu of the firmware (the disk instead of "Slackware"),
#     should a new GRUB start and then not open the encrypted disk.
#   - A loader takes its modules from /boot/grub, and those of another version do
#     not fit. So everything the menu needs is built into the loader itself.
R="${SLACKPKG_SNAPSHOT_ROOT:-}"
ESP="$R/boot/efi"
ID=Slackware
LOADER="$ESP/EFI/$ID/grubx64.efi"
SPARE="$ESP/EFI/BOOT/BOOTX64.EFI"
# "<checksum of the loader> <boot id>": what was installed, and during which run of
# the system. Next to the modules, because a rollback takes those along.
RECORD="$R/boot/grub/x86_64-efi/slackware-loader"
# "<pending|done> <boot id>": does EFI/BOOT still have to get the new loader, and during
# which run of the system was the copy beside it (.old) made
SPARE_STATE="$R/boot/grub/x86_64-efi/slackware-spare"
BOOT_ID=$(cat "${R}/proc/sys/kernel/random/boot_id" 2>/dev/null)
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

# The loader looks for its menu in the system it was installed from. From a snapshot
# that would stay so after the snapshot has been made the system again.
loader_sum() { sha256sum < "$LOADER" | cut -d ' ' -f 1; }

# Was this machine started through our entry? Then the firmware keeps it.
started_by_entry() {
    current=$(efibootmgr 2>/dev/null | sed -n 's/^BootCurrent: //p')
    [ -n "$current" ] && efibootmgr -v 2>/dev/null | grep "^Boot$current" | \
        grep -iF "\\EFI\\$ID\\grubx64.efi" >/dev/null
}

# Has the present loader started this machine? It is whole, it was there before the
# system was started, and the firmware says that it took this entry.
loader_is_proven() {
    [ -s "$LOADER" ] && [ -r "$RECORD" ] && read -r sum id < "$RECORD" || return 1
    [ -n "$BOOT_ID" ] && [ "$id" != "$BOOT_ID" ] && [ "$sum" = "$(loader_sum)" ] || return 1
    started_by_entry
}

case "$(findmnt -nro FSROOT -M / | tail -n 1)" in
    /@snapshots/*) fail "this is a snapshot - GRUB is only installed from the system itself" ;;
esac

mountpoint -q "$ESP" || mount "$ESP" || fail "$ESP is not mounted"
settings="$R/etc/geninitrd.d/pre-install/10-slackware-installer.sh"
if [ -x "$settings" ]; then "$settings" || fail "cannot write the settings of GRUB"; fi

if loader_is_proven; then copy_to_spare || fail "cannot save the present loader as $SPARE"; fi

device=$(findmnt -nro SOURCE -M "$ESP" | tail -n 1)
guid=$(blkid -s PARTUUID -o value "$device")
# Installed before, and the entry is gone: this firmware forgets them. Noted, because the
# entry made below is there until the restart, also for a second try.
spare="" old_id=""
if [ -r "$SPARE_STATE" ]; then read -r spare old_id < "$SPARE_STATE"; fi
if started_by_entry; then spare=""; fi
if [ -s "$RECORD" ] && [ -n "$guid" ] && ! entry_exists "$guid"; then
    spare=pending
    echo "$spare $old_id" > "$SPARE_STATE" || fail "cannot write $SPARE_STATE"
fi

modules=""
for m in $MODULES; do
    if [ -f "$R/usr/lib64/grub/x86_64-efi/$m.mod" ]; then modules="$modules $m"; fi
done
put_loader() {
    grub-install --target=x86_64-efi --efi-directory="$ESP" --bootloader-id="$ID" --recheck \
        --modules="${modules# }" "$@"
}
# Some firmware takes no boot entries (full, read-only, or it wants EFI/BOOT only).
# grub-install then fails with the loader in place and no copy in EFI/BOOT yet.
if ! put_loader; then
    echo "grub-install failed - once more, without a boot entry in the firmware" >&2
    put_loader --no-nvram || {
        if [ -s "$SPARE" ]; then fail "grub-install failed; the spare loader $SPARE still works"; fi
        fail "grub-install failed and there is no spare loader"
    }
fi
sync
[ -s "$LOADER" ] || fail "grub-install left no $LOADER"
# The very first one: nothing better to keep
if [ ! -s "$SPARE" ]; then copy_to_spare || echo "WARNING: $SPARE could not be written" >&2; fi

if [ -n "$guid" ] && ! entry_exists "$guid"; then
    disk=$(lsblk -nrpo PKNAME "$device" | head -n 1)
    efibootmgr --create --disk "$disk" --part "${device##*[!0-9]}" \
        --label "$ID" --loader "\\EFI\\$ID\\grubx64.efi" >/dev/null || \
        echo "WARNING: no EFI boot entry for $device; the firmware has to use $SPARE" >&2
fi
# Without a lasting entry the firmware starts the spare, at every start. It would keep
# the GRUB of the first day, so it gets the new one; the one before it stays beside it.
# After a second new one without a restart that is still the one the machine was started by.
if [ -n "$guid" ] && ! cmp -s "$LOADER" "$SPARE" && { [ "$spare" = pending ] || ! entry_exists "$guid"; }; then
    if [ ! -s "$SPARE.old" ] || [ "$old_id" != "$BOOT_ID" ]; then
        if cp "$SPARE" "$SPARE.old"; then old_id="$BOOT_ID"; else rm -f "$SPARE.old"; fi
        echo "pending $old_id" > "$SPARE_STATE"
    fi
    copy_to_spare || { echo "$SPARE could not be replaced, the machine starts with the old GRUB" >&2; exit 1; }
fi
if [ -e "$SPARE_STATE" ]; then echo "done $old_id" > "$SPARE_STATE"; fi
# Last: slackpkg-snapshot takes this for the proof that all of it is done
echo "$(loader_sum) $BOOT_ID" > "$RECORD" || fail "cannot write $RECORD"
sync -f "$RECORD"
exit 0
