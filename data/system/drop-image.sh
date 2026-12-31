#!/bin/sh
# /etc/dracut/hooks/pre-mount/11-drop-image.sh - an image of the memory that was not
# resumed must not stay
#
# Runs in the initrd after the attempt to resume and before the root is mounted. Who
# gets here starts afresh, and the disk is about to change. An image that is still
# there remembers the disk as it was: resumed one start later, it writes its old state
# over the new one. In the test machine everything written in between was gone without a
# word (30.12.2026); the kernel's documentation warns of a destroyed filesystem.
#
# The kernel takes the mark off when it reads an image. It does not read any when the
# start says "noresume", as the snapshots in the GRUB menu do, and swapon, which would
# clear it as well, comes only after the disks have been mounted.
#
# The mark is the end of the first page of the swap area: ten bytes of what was there
# before, then "S1SUSPEND" and a zero. Putting the former back is what the kernel does.
# Sourced by the init of dracut: no exit, no set.
command -v getarg > /dev/null || . /lib/dracut-lib.sh

_drop_image() {
    local dev offset at
    dev=$(getarg resume=) || return 0
    [ -n "$dev" ] || return 0
    dev=$(label_uuid_to_dev "$dev")
    # With "noresume" nobody has waited for a partition other than the root
    [ -b "$dev" ] || udevadm settle --timeout=10 > /dev/null 2>&1
    if ! [ -b "$dev" ]; then
        warn "Hibernation: $dev is not there, a saved session on it would stay"
        return 0
    fi
    offset=$(getarg resume_offset=) || offset=0
    # A number that begins with 0 would be read as octal here, and as decimal by the kernel
    case "$offset" in '' | 0* | *[!0-9]*) offset=0 ;; esac
    at=$((offset * 4096 + 4086))

    [ "$(dd if="$dev" bs=1 skip="$at" count=9 2> /dev/null)" = "S1SUSPEND" ] || return 0
    warn "Hibernation: the saved session was not resumed and is dropped now"
    dd if="$dev" bs=1 skip="$((at - 10))" count=10 2> /dev/null \
        | dd of="$dev" bs=1 seek="$at" conv=notrunc,fsync 2> /dev/null
    if [ "$(dd if="$dev" bs=1 skip="$at" count=9 2> /dev/null)" = "S1SUSPEND" ]; then
        warn "Hibernation: it could NOT be dropped. The next start would bring it back over the changed disk: run mkswap on the swap area before that"
    fi
}
_drop_image
