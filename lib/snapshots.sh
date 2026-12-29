#!/usr/bin/env bash
# snapshots.sh — What makes an upgrade reversible on the installed system
#
# The work is done there by data/system/slackpkg-snapshot; this only puts it in
# place. No snapshot is taken here: the first upgrade takes the first one.
source "${LIB_DIR}/protection.sh"

# snapshots_setup — Phase
snapshots_setup() {
    local conf="${SYS_ROOT:-}/etc/default/slackpkg-snapshot" install_new="yes" problem
    # On the short list "new packages" would be half of the distribution
    if [[ "${PACKAGE_SET:-full}" == "minimal" ]]; then install_new="no"; fi

    install_system_file slackpkg-snapshot /usr/local/sbin/slackpkg-snapshot
    install_system_file 43_slackpkg-snapshot /etc/grub.d/43_slackpkg-snapshot
    {
        echo "# Settings of slackpkg-snapshot"
        echo
        echo "# How many snapshots taken before an upgrade to keep. The oldest ones go after a"
        echo "# successful upgrade. Those made by hand and systems replaced by a rollback stay"
        echo "# until you delete them (slackpkg-snapshot list, delete)."
        echo "KEEP=5"
        echo
        echo "# Install packages that were added to Slackware as well (slackpkg install-new)?"
        echo "INSTALL_NEW=${install_new}"
    } > "${conf}"

    # Closed to users: old snapshots hold old suid programs with known holes
    chmod 700 "${SYS_ROOT:-}/.snapshots" || record_problem "Other users can read /.snapshots"

    # The command checks where / and /.snapshots come from before it does anything
    if ! problem=$("${SYS_ROOT:-}/usr/local/sbin/slackpkg-snapshot" list 2>&1); then
        record_problem "Snapshots do not work: ${problem}"
        return 0
    fi
    einfo "Snapshots: upgrade with slackpkg-snapshot"
}
