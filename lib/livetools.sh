#!/usr/bin/env bash
# livetools.sh — Install tools the live medium lacks, with its own package manager
#
# "Any live ISO" includes ones without curl, xz or gpg (Void base). Only the
# running live session changes, which is gone after a reboot.
#
# Package names checked on 28.12.2026: Void in the test machine, the others in the
# package lists of Debian, Fedora, Arch, openSUSE Tumbleweed and Alpine.
source "${LIB_DIR}/protection.sh"

# live_package_manager — the first one found, in the order below
live_package_manager() {
    local manager
    for manager in xbps-install apt-get dnf pacman zypper apk; do
        if command -v "${manager}" &>/dev/null; then echo "${manager}"; return 0; fi
    done
    return 1
}

# _live_package_for <manager> <tool> — the package that has the tool
_live_package_for() {
    local pkg
    case "$2" in
        curl|xz|tar|sed|cryptsetup) pkg="$2" ;;
        gpg)                        pkg="gnupg" ;;
        mkfs.vfat)                  pkg="dosfstools" ;;
        mkfs.btrfs|btrfs)           pkg="btrfs-progs" ;;
        mkfs.ext4)                  pkg="e2fsprogs" ;;
        mkfs.xfs)                   pkg="xfsprogs" ;;
        awk)                        pkg="gawk" ;;
        tput)                       pkg="ncurses" ;;
        find|xargs)                 pkg="findutils" ;;
        chroot|md5sum|split|numfmt|du) pkg="coreutils" ;;
        sfdisk|blkid|lsblk|findmnt|flock|mount|umount|mountpoint|mkswap|swapon|unshare|blockdev|fsfreeze) pkg="util-linux" ;;
        *) return 1 ;;
    esac
    case "$1:${pkg}" in
        apt-get:xz)          pkg="xz-utils" ;;
        apt-get:cryptsetup)  pkg="cryptsetup-bin" ;;
        apt-get:ncurses)     pkg="ncurses-bin" ;;
        apt-get:util-linux)  case "$2" in
                                 sfdisk) pkg="fdisk" ;;
                                 mount|umount|swapon) pkg="mount" ;;
                             esac ;;
        dnf:gnupg)           pkg="gnupg2" ;;
        zypper:gnupg)        pkg="gpg2" ;;
        zypper:btrfs-progs)  pkg="btrfsprogs" ;;
        zypper:ncurses)      pkg="ncurses-utils" ;;
        apk:util-linux)      case "$2" in    # one small package per tool
                                 mountpoint|mkswap|swapon|unshare|blockdev|fsfreeze) pkg="util-linux-misc" ;;
                                 *) pkg="$2" ;;
                             esac ;;
    esac
    printf '%s\n' "${pkg}"
}

# install_live_tools <tools, one per line>
# Returns 1 when nothing was done; the caller checks what is still missing.
install_live_tools() {
    local manager tool pkg
    local -a packages=()
    manager=$(live_package_manager) || { eerror "No known package manager on this live medium"; return 1; }
    while IFS= read -r tool; do
        [[ -n "${tool}" ]] || continue
        pkg=$(_live_package_for "${manager}" "${tool}") || continue
        if [[ " ${packages[*]} " != *" ${pkg} "* ]]; then packages+=("${pkg}"); fi
    done <<< "$1"
    [[ ${#packages[@]} -gt 0 ]] || return 1

    if [[ "${NON_INTERACTIVE:-0}" != "1" ]]; then
        on_terminal dialog_yesno "Missing Tools" \
            "This live medium lacks tools the installation needs:\n\n  ${1//$'\n'/ }\n\n\
Install them now with ${manager}?\n\n  ${packages[*]}\n\n\
Only the running live session changes, no disk is touched." || return 1
    fi

    einfo "Installing on the live medium: ${packages[*]}"
    case "${manager}" in
        xbps-install)
            # While the repository has a newer xbps, it installs nothing else
            try "Updating xbps on the live medium" xbps-install -Syu xbps
            try "Installing missing tools" xbps-install -Sy "${packages[@]}" ;;
        apt-get)
            try "Reading package lists" apt-get update
            try "Installing missing tools" env DEBIAN_FRONTEND=noninteractive \
                apt-get install -y --no-install-recommends "${packages[@]}" ;;
        dnf)
            try "Installing missing tools" dnf install -y "${packages[@]}" ;;
        pacman)
            try "Installing missing tools" pacman -Sy --noconfirm --needed "${packages[@]}" ;;
        zypper)
            try "Installing missing tools" zypper --non-interactive install --no-recommends "${packages[@]}" ;;
        apk)
            try "Installing missing tools" apk add "${packages[@]}" ;;
    esac
    hash -r
}
