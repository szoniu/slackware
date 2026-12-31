#!/usr/bin/env bash
# initrd.sh — The initial ramdisk, built once, after fstab and crypttab
#
# Through Slackware's geninitrd with dracut as its generator, so that a kernel
# update builds the next one exactly the same way.
source "${LIB_DIR}/protection.sh"

# _set_initrd_generator — geninitrd calls mkinitrd unless told otherwise
#
# The file has no drop-in directory; everything else in it stays.
_set_initrd_generator() {
    local conf="${SYS_ROOT:-}/etc/default/geninitrd"
    [[ -f "${conf}" ]] || return 0
    sed -i 's/^[[:space:]]*GENERATOR=.*/GENERATOR=dracut/' "${conf}"
    if ! grep -q '^GENERATOR=dracut$' "${conf}"; then echo 'GENERATOR=dracut' >> "${conf}"; fi
}

# _initrd_hooks — What geninitrd runs before and after every initrd, also on the finished
# system: the same settings again, should the file ever be replaced, and the GRUB menu,
# which update-grub would write in place (#14)
_initrd_hooks() {
    install_system_file keep-settings.sh /etc/geninitrd.d/pre-install/10-slackware-installer.sh
    install_system_file grub-menu.sh /etc/geninitrd.d/post-install/15-grub-menu.sh
}

# initrd_build — Phase
initrd_build() {
    local root="${SYS_ROOT:-}" conf kernel version
    conf="${root}/etc/default/geninitrd"
    [[ -f "${conf}" ]] || die "${conf} is missing - the mkinitrd package is not installed"

    _initrd_hooks
    _set_initrd_generator

    kernel=$(readlink -f "${root}/boot/vmlinuz-generic") || kernel=""
    version="${kernel##*/vmlinuz-}"
    [[ -f "${kernel}" && -d "${root}/lib/modules/${version}" ]] || \
        die "No kernel with its modules in ${root}/boot - the system would not start"

    # The package of dracut has it write the options the root is mounted with into the
    # initrd. Here those are the ones of the live medium: under SELinux "seclabel" is
    # among them, the kernel of Slackware does not know it, and an ext4 root was not
    # mounted (found by multiboot, live medium of Fedora). GRUB passes root=, rootflags=
    # and rd.luks.* anyway. Last by name, as zz-luks.conf.
    mkdir -p "${root}/etc/dracut.conf.d"
    printf '%s\n' "# Written by the Slackware installer: the kernel command line comes from GRUB" \
        'hostonly_cmdline="no"' > "${root}/etc/dracut.conf.d/zz-cmdline.conf"

    # What dracut picks the drivers from. In void a power cut left it empty, and the
    # system did not start; here it is a file of the package, so this is a second net.
    if [[ ! -s "${root}/lib/modules/${version}/modules.dep" ]]; then
        ewarn "The list of kernel modules is empty - making a new one"
        try_must "Listing the kernel modules" depmod "${version}"
        [[ -s "${root}/lib/modules/${version}/modules.dep" ]] || die "There is no list of modules for Linux ${version} - the system would not start"
    fi

    # An old file must not pass for a new one
    rm -f "${root}/boot/initrd-${version}.img"
    try_must "Building the initrd for ${version} (dracut)" _initrd_generate "${version}"
}

# _initrd_generate <version> — Run geninitrd and look at what came out
#
# The status of geninitrd is the one of its last step, not of dracut: a dracut that
# failed looks like success. An initrd that cannot mount the root is a system that does
# not start, so the file is opened and checked.
_initrd_generate() {
    local image="${SYS_ROOT:-}/boot/initrd-$1.img" list
    "${GENINITRD:-/usr/sbin/geninitrd}" || true
    if [[ ! -s "${image}" ]]; then
        eerror "geninitrd did not produce ${image}"
        return 1
    fi
    list=$(lsinitrd "${image}" 2>&1) || { eerror "${image} cannot be read"; return 1; }
    # The dracut hook that mounts the root, and an init to run it
    if ! grep -q 'dracut/hooks/mount' <<< "${list}" || ! grep -qE ' init( |$)' <<< "${list}"; then
        eerror "${image} is incomplete - it could not mount the root filesystem"
        return 1
    fi
    luks_check_initrd "${image}" "${list}" || return 1
    einfo "Initrd: ${image} ($(du -h "${image}" | cut -f1))"
}
