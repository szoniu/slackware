#!/bin/sh
# /etc/geninitrd.d/post-install/15-grub-menu.sh - the GRUB menu after every new initrd
#
# geninitrd would run update-grub, and that empties grub.cfg before it writes it again.
# A power cut in between leaves a computer without a menu, and without the snapshots,
# which are in the same file (31.12.2026: such states do reach the disk). Here the new
# menu is made beside the old one and takes its place in one step. After a failure the
# old one stays: it names the kernel by a link, so it starts the new one as well.
#
# AUTO_UPDATE_GRUB=false in /etc/default/geninitrd makes room for this. It is kept by
# pre-install/10-slackware-installer.sh as long as this file is here. To go back to
# update-grub: remove this file and set AUTO_UPDATE_GRUB=true.
#
# Before 20-hibernation.sh, which looks at the finished menu.
R="${SLACKPKG_SNAPSHOT_ROOT:-}"
CFG="$R/boot/grub/grub.cfg"
# A name of its own: slackpkg-snapshot and hibernation-setup write grub.cfg.next, and
# plain slackpkg, which runs this, does not know their lock
NEW="$CFG.geninitrd"
[ -d "${CFG%/*}" ] || exit 0

echo "Writing the GRUB menu (please wait)..."
if out=$(grub-mkconfig -o "$NEW" 2>&1) && [ -s "$NEW" ] && sync -f "$NEW" && mv -f "$NEW" "$CFG"; then
    sync -f "$CFG"
else
    rm -f "$NEW" "$NEW.new"
    printf '%s\n' "$out" >&2
    echo "WARNING: the new GRUB menu could not be written, the old one stays. Correct it, then run update-grub" >&2
fi
exit 0
