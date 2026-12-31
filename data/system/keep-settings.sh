#!/bin/sh
# /etc/geninitrd.d/pre-install/10-slackware-installer.sh
#
# Two settings this system cannot do without live in files that belong to
# packages. Accepting the .new version of such a file ("slackpkg new-config")
# loses them without a word: the next kernel would get an initrd from mkinitrd,
# without the key of the encrypted disk, and grub-install would refuse to work.
#
# geninitrd runs this before every initrd, slackpkg-snapshot before and after an
# upgrade. To use another initrd generator, remove this file.
R="${SLACKPKG_SNAPSHOT_ROOT:-}"

# keep <file> <NAME> <value>
keep() {
    [ -f "$1" ] || return 0
    if [ "$(sed -n "s/^[[:space:]]*$2=//p" "$1" | tail -n 1 | tr -d "\"'")" = "$3" ]; then return 0; fi
    sed -i "/^[[:space:]]*$2=/d" "$1" && printf '\n%s=%s\n' "$2" "$3" >> "$1" || return 1
    echo "$1: $2=$3 was missing - restored"
}

keep "$R/etc/default/geninitrd" GENERATOR dracut || exit 1
# The menu is written by our own hook, in one step. geninitrd reads the file again after this
if [ -x "$R/etc/geninitrd.d/post-install/15-grub-menu.sh" ]; then
    keep "$R/etc/default/geninitrd" AUTO_UPDATE_GRUB false || exit 1
elif [ -e "$R/boot/grub/grub.cfg" ] && grep -qs '^[[:space:]]*AUTO_UPDATE_GRUB=false' "$R/etc/default/geninitrd"; then
    echo "NOTE: nobody writes the GRUB menu after a new initrd. Set AUTO_UPDATE_GRUB=true in /etc/default/geninitrd, or run update-grub yourself" >&2
fi
# grub-install reads this file and never the drop-ins next to it
if grep -qs '^GRUB_ENABLE_CRYPTODISK=y' "$R/etc/default/grub.d/slackware-installer.cfg"; then
    keep "$R/etc/default/grub" GRUB_ENABLE_CRYPTODISK y || exit 1
fi
exit 0
