#!/bin/bash
# /usr/lib/dracut/modules.d/99slackware-hibernation - see drop-image.sh
# Written by the Slackware installer, used when /etc/dracut.conf.d names it
# (hibernation-setup on).

check() { return 255; }

depends() { echo resume; }

install() {
    inst_multiple dd
    # Right after 10-resume.sh of the module "resume", before anything is mounted
    inst_hook pre-mount 11 "$moddir/drop-image.sh"
}
