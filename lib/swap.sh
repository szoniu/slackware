#!/usr/bin/env bash
# swap.sh — Swap configuration for Slackware (zram, partition, file)
source "${LIB_DIR}/protection.sh"

# swap_setup — Configure swap based on SWAP_TYPE
swap_setup() {
    local swap_type="${SWAP_TYPE:-zram}"    # what the summary says, too

    if [[ "${swap_type}" == "zram" ]]; then _set_zram 1; else _set_zram 0; fi

    case "${swap_type}" in
        zram)
            ;;
        partition)
            _setup_swap_partition
            ;;
        file)
            _setup_swap_file
            ;;
        none)
            einfo "No swap configured"
            ;;
        *)
            ewarn "Unknown swap type: ${swap_type}"
            ;;
    esac
}

# _set_zram — turn Slackware's own zram swap on (1) or off (0)
#
# rc.S reads /etc/default/zram and sets the device up by itself; the file ships
# with ZRAM_ENABLE=1 and zstd. So zram needs no work, and every other choice has
# to switch it off, or the system comes up with a swap nobody asked for.
# ZRAM_ROOT: empty on a real install.
_set_zram() {
    local want="$1" conf="${ZRAM_ROOT:-}/etc/default/zram"

    if [[ ! -f "${conf}" ]]; then
        if [[ "${want}" == "1" ]]; then
            ewarn "No ${conf} - zram swap will NOT be set up"
        fi
        return 0
    fi
    sed -i "s/^[[:space:]#]*ZRAM_ENABLE=.*/ZRAM_ENABLE=${want}/" "${conf}"
    if ! grep -q "^ZRAM_ENABLE=${want}$" "${conf}"; then
        printf 'ZRAM_ENABLE=%s\n' "${want}" >> "${conf}"
    fi
    einfo "zram swap: ZRAM_ENABLE=${want}"
}

# _setup_swap_partition — Make sure the swap partition is usable
#
# The disk plan formats it and mount_filesystems turns it on, so usually there
# is nothing left to do. Formatting it again here failed on the active device
# and stopped a real install; had it worked, the UUID already written to fstab
# would have been wrong (void#42).
_setup_swap_partition() {
    local swap_part="${SWAP_PARTITION:-}"

    if [[ -z "${swap_part}" ]]; then
        ewarn "No swap partition specified"
        return 0
    fi

    if swap_is_active "${swap_part}"; then
        einfo "Swap partition ${swap_part} is already active"
        return 0
    fi

    if [[ "$(blkid -s TYPE -o value "${swap_part}" 2>/dev/null)" != "swap" ]]; then
        try "Formatting swap partition" mkswap -L swap "${swap_part}"
    fi
    try "Activating swap partition" swapon "${swap_part}"
}

# swap_file_path — on its own subvolume when the layout has one (add_swap_subvolume).
# An installation begun by an older version has none and keeps the old place.
swap_file_path() {
    if btrfs_root_on_subvolume && [[ ":${BTRFS_SUBVOLUMES:-}:" == *":/swap:"* ]]; then echo "/swap/swapfile"; else echo "/var/swapfile"; fi
}

# add_swap_subvolume — Complete the btrfs layout before the disk is formatted
#
# From here on it is an ordinary part of the layout: created, mounted and written
# to fstab with the others. A layout that already has something at /swap stays.
add_swap_subvolume() {
    [[ "${SWAP_TYPE:-}" == "file" ]] && btrfs_root_on_subvolume || return 0
    BTRFS_SUBVOLUMES="${BTRFS_SUBVOLUMES-${BTRFS_DEFAULT_SUBVOLUMES}}"
    if [[ ":${BTRFS_SUBVOLUMES}:" != *":/swap:"* ]]; then
        BTRFS_SUBVOLUMES+=":${BTRFS_SWAP_SUBVOLUME}"
    fi
    export BTRFS_SUBVOLUMES
}

# _setup_swap_file — Create and enable swap file
_setup_swap_file() {
    local size_mib="${SWAP_SIZE_MIB:-${SWAP_DEFAULT_SIZE_MIB}}" swap_file
    swap_file=$(swap_file_path)

    if swap_is_active "${swap_file}"; then
        einfo "Swap file ${swap_file} is already active"
        return 0
    fi

    einfo "Creating ${size_mib} MiB swap file..."

    if [[ "${DRY_RUN:-0}" != "1" ]]; then
        # A leftover from an interrupted run: mkswapfile refuses an existing file
        rm -f "${swap_file}"
        if [[ "${FILESYSTEM:-btrfs}" == "btrfs" ]]; then
            # btrfs requires special handling for swap files
            try "Creating btrfs swap file" \
                btrfs filesystem mkswapfile --size "${size_mib}m" "${swap_file}"
        else
            install -m 0600 /dev/null "${swap_file}"
            try "Allocating swap file" \
                dd if=/dev/zero of="${swap_file}" bs=1M count="${size_mib}" status=progress
            try "Formatting swap file" mkswap "${swap_file}"
        fi

        try "Activating swap file" swapon "${swap_file}"

        # Add to fstab, once
        if ! grep -q "^${swap_file}[[:space:]]" /etc/fstab 2>/dev/null; then
            echo "${swap_file}    none    swap    sw    0 0" >> /etc/fstab
        fi
    fi

    einfo "Swap file created: ${swap_file} (${size_mib} MiB)"
}
