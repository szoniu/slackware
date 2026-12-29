#!/usr/bin/env bash
# disk.sh — Two-phase disk operations (plan -> execute), UUID persistence
# Uses sfdisk (util-linux) for atomic GPT partitioning
source "${LIB_DIR}/protection.sh"

# Action queue for two-phase disk operations
declare -ga DISK_ACTIONS=()
declare -ga DISK_STDIN=()
# Parallel to DISK_STDIN: 1 marks a payload that must never be logged or
# placed on a command line (LUKS passphrase).
declare -ga DISK_SECRET=()

# --- Phase 1: Planning ---

# disk_plan_reset — Clear the action queue
disk_plan_reset() {
    DISK_ACTIONS=()
    DISK_STDIN=()
    DISK_SECRET=()
}

# disk_plan_add — Add an action to the queue (no stdin)
# Usage: disk_plan_add "description" command [args...]
disk_plan_add() {
    local desc="$1"
    shift
    local cmd
    cmd=$(printf '%q ' "$@")
    DISK_ACTIONS+=("${desc}|||${cmd}")
    DISK_STDIN+=("")
    DISK_SECRET+=("0")
}

# disk_plan_add_stdin — Add an action with stdin data
# Usage: disk_plan_add_stdin "description" "stdin_data" command [args...]
disk_plan_add_stdin() {
    local desc="$1" stdin="$2"
    shift 2
    local cmd
    cmd=$(printf '%q ' "$@")
    DISK_ACTIONS+=("${desc}|||${cmd}")
    DISK_STDIN+=("${stdin}")
    DISK_SECRET+=("0")
}

# disk_plan_add_secret_stdin — Same, but the stdin payload is a secret.
# Two things change for secrets: disk_plan_show masks the payload instead of
# writing it to the log, and disk_execute_plan passes it through the
# environment rather than interpolating it into a `bash -c` string (which
# would expose a LUKS passphrase in `ps`).
disk_plan_add_secret_stdin() {
    local desc="$1" stdin="$2"
    shift 2
    local cmd
    cmd=$(printf '%q ' "$@")
    DISK_ACTIONS+=("${desc}|||${cmd}")
    DISK_STDIN+=("${stdin}")
    DISK_SECRET+=("1")
}

# disk_plan_show — Display planned actions
disk_plan_show() {
    local i
    einfo "Planned disk operations:"
    for (( i = 0; i < ${#DISK_ACTIONS[@]}; i++ )); do
        local desc="${DISK_ACTIONS[$i]%%|||*}"
        einfo "  $((i + 1)). ${desc}"
        if [[ -n "${DISK_STDIN[$i]:-}" ]]; then
            if [[ "${DISK_SECRET[$i]:-0}" == "1" ]]; then
                elog "    stdin: (secret withheld)"
            else
                elog "    stdin script: ${DISK_STDIN[$i]}"
            fi
        fi
    done
}

# disk_plan_auto — Generate auto-partitioning plan using sfdisk
disk_plan_auto() {
    # A config may name the disk by a link (/dev/disk/by-id/...). Partition names
    # and the unmounting below need the real device.
    TARGET_DISK=$(readlink -f "${TARGET_DISK}")
    export TARGET_DISK
    local disk="${TARGET_DISK}"
    local fs="${FILESYSTEM:-btrfs}"
    local swap_type="${SWAP_TYPE:-zram}"
    local swap_size="${SWAP_SIZE_MIB:-${SWAP_DEFAULT_SIZE_MIB}}"

    disk_plan_reset
    add_swap_subvolume

    # Leftovers from an earlier config are not in this plan
    SWAP_PARTITION=""
    LUKS_PARTITION=""

    # Build sfdisk script — single atomic operation for all partitions
    local sfdisk_script="label: gpt"$'\n'
    sfdisk_script+="start=1MiB, size=${ESP_SIZE_MIB}MiB, type=${GPT_TYPE_EFI}, name=ESP"$'\n'

    if [[ "${swap_type}" == "partition" ]]; then
        sfdisk_script+="size=${swap_size}MiB, type=${GPT_TYPE_SWAP}, name=swap"$'\n'
    fi

    # Root partition — no size= means remaining space
    sfdisk_script+="type=${GPT_TYPE_LINUX}, name=linux"$'\n'

    disk_plan_add_stdin "Create GPT partition table and partitions on ${disk}" \
        "${sfdisk_script}" \
        sfdisk --force --no-reread "${disk}"

    local part_num=1
    ESP_PARTITION=$(partition_path "${disk}" "${part_num}")
    disk_plan_add "Format ESP as FAT32" \
        mkfs.vfat -F 32 -n EFI "${ESP_PARTITION}"
    (( part_num++ ))

    if [[ "${swap_type}" == "partition" ]]; then
        SWAP_PARTITION=$(partition_path "${disk}" "${part_num}")
        disk_plan_add "Format swap partition" \
            mkswap -L swap "${SWAP_PARTITION}"
        (( part_num++ ))
    fi

    ROOT_PARTITION=$(partition_path "${disk}" "${part_num}")

    # LUKS: the partition itself becomes the container, and everything after
    # this point (mkfs, mount, fstab) works on /dev/mapper/<name> instead.
    if [[ "${LUKS_ENABLED:-no}" == "yes" ]]; then
        LUKS_PARTITION="${ROOT_PARTITION}"
        _plan_luks_setup "${LUKS_PARTITION}"
        ROOT_PARTITION="/dev/mapper/${LUKS_NAME:-cryptroot}"
        export LUKS_PARTITION
    fi

    case "${fs}" in
        ext4)
            disk_plan_add "Format root as ext4" \
                mkfs.ext4 -L slackware "${ROOT_PARTITION}"
            ;;
        btrfs)
            disk_plan_add "Format root as btrfs" \
                mkfs.btrfs -f -L slackware "${ROOT_PARTITION}"
            ;;
        xfs)
            disk_plan_add "Format root as XFS" \
                mkfs.xfs -f -L slackware "${ROOT_PARTITION}"
            ;;
    esac

    export ESP_PARTITION ROOT_PARTITION SWAP_PARTITION

    einfo "Auto-partition plan generated for ${disk}"
}

# --- LUKS helpers ---

# luks_passphrase_problem — Why this passphrase cannot be used (empty = it can)
#
# GRUB reads the keyboard as a US one and knows no other characters: a letter
# from outside ASCII would lock the owner out at the very first start.
luks_passphrase_problem() {
    local LC_ALL=C
    if [[ ${#1} -lt 8 ]]; then
        echo "Use at least 8 characters."
    elif [[ ${#1} -gt 250 ]]; then
        echo "Use at most 250 characters - GRUB reads no more."
    elif [[ "$1" == *[!\ -~]* ]]; then
        echo "Use only unaccented letters, digits, spaces and ASCII symbols. GRUB cannot read anything else, so you could not start the system."
    fi
}

# luks_prompt_passphrase — Ask for the passphrase of a NEW container, twice.
# Sets _LUKS_PASSPHRASE (a plain global, deliberately NOT in CONFIG_VARS:
# config_save would write it to disk, and a passphrase in a file defeats the
# point of encrypting the disk). A resumed run therefore asks again.
luks_prompt_passphrase() {
    local pass1 pass2 problem

    if [[ "${NON_INTERACTIVE:-0}" == "1" ]]; then
        problem=$(luks_passphrase_problem "${_LUKS_PASSPHRASE:-}")
        [[ -n "${problem}" ]] || return 0
        eerror "The passphrase from --passphrase-stdin is missing or cannot be used. ${problem}"
        return 1
    fi

    while true; do
        pass1=$(dialog_passwordbox "LUKS Passphrase" \
            "Enter the passphrase for the encrypted root partition.\n\n\
You will type this at every boot, on a US keyboard layout\n\
whatever layout you choose for the system. There is NO\n\
recovery if you forget it - the data is gone.") || return 1

        problem=$(luks_passphrase_problem "${pass1}")
        if [[ -n "${problem}" ]]; then
            dialog_msgbox "Passphrase Not Usable" "${problem}" || true
            continue
        fi

        pass2=$(dialog_passwordbox "Confirm Passphrase" \
            "Enter the same passphrase again:") || return 1

        if [[ "${pass1}" == "${pass2}" ]]; then
            break
        fi

        dialog_msgbox "Passphrases Differ" "The two entries did not match." || true
    done

    _LUKS_PASSPHRASE="${pass1}"
    return 0
}

# _luks_with_passphrase <cryptsetup arguments...> — passphrase on stdin
# printf is a builtin, so it does not show up in the list of processes either.
_luks_with_passphrase() {
    printf '%s' "${_LUKS_PASSPHRASE:-}" | cryptsetup "$@"
}

# luks_ask_passphrase <partition> <text> — the passphrase of an EXISTING container
# One already in memory is tried first; then three questions, Cancel ends them.
luks_ask_passphrase() {
    local part="$1" text="$2" n known="${_LUKS_PASSPHRASE:-}" entered
    if [[ -n "${known}" ]] && _luks_with_passphrase open --test-passphrase --key-file - "${part}" 2>/dev/null; then
        return 0
    fi
    [[ "${NON_INTERACTIVE:-0}" != "1" ]] || return 1
    for n in 1 2 3; do
        entered=$(dialog_passwordbox "LUKS Passphrase" "${text}\n\n(try ${n} of 3)") || break
        [[ -n "${entered}" ]] || continue
        _LUKS_PASSPHRASE="${entered}"
        if _luks_with_passphrase open --test-passphrase --key-file - "${part}" 2>/dev/null; then return 0; fi
    done
    # It may still be right for another container
    _LUKS_PASSPHRASE="${known}"
    return 1
}

# luks_forget_passphrase — What opened an old container is not the passphrase of a
# new one: that has to be asked for twice and checked for what GRUB can read.
# Unattended there is only the one from --passphrase-stdin, meant for both.
luks_forget_passphrase() {
    if [[ "${NON_INTERACTIVE:-0}" != "1" ]]; then _LUKS_PASSPHRASE=""; fi
}

# _luks_format_args — Fill LUKS_FORMAT_ARGS for the chosen variant
_luks_format_args() {
    case "${LUKS_VARIANT:-${LUKS_VARIANT_DEFAULT}}" in
        # Fixed numbers, the ones measured in docs/luks.md. Left to itself cryptsetup
        # takes up to 1 GB, depending on what is free on the live medium, and GRUB has
        # to get as much from the firmware before any system runs.
        luks2-argon2id) LUKS_FORMAT_ARGS=(--type luks2 --pbkdf argon2id --pbkdf-memory 262144 --pbkdf-parallel 4 --pbkdf-force-iterations 4) ;;
        luks2-pbkdf2)   LUKS_FORMAT_ARGS=(--type luks2 --pbkdf pbkdf2) ;;
        luks1)          LUKS_FORMAT_ARGS=(--type luks1) ;;
        *) die "Unknown LUKS_VARIANT '${LUKS_VARIANT}' - refusing to touch ${TARGET_DISK:-the disk}" ;;
    esac
}

# _plan_luks_setup — Queue LUKS container creation + open.
#
# Two details that are easy to get wrong:
#   - GRUB must open the container itself, because /boot lives on the encrypted
#     root. What it can open was measured, not read: docs/luks.md.
#   - The passphrase is fed through stdin (`--key-file -`), never as an
#     argument, and the plan entry is marked secret so it stays out of the log.
_plan_luks_setup() {
    local part="$1"
    local name="${LUKS_NAME:-cryptroot}"

    if [[ "${DRY_RUN:-0}" == "1" ]]; then
        disk_plan_add "Set up LUKS encryption on ${part}" \
            bash -c "echo '[DRY-RUN] Would set up LUKS on ${part}'"
        return 0
    fi

    if [[ -z "${_LUKS_PASSPHRASE:-}" ]]; then
        # Reached when installing from a saved config (`--install`): the
        # config never carries the passphrase, so ask for it now.
        luks_prompt_passphrase || die "LUKS enabled but no passphrase given"
    fi

    # Always a NEW container. This plan starts by writing a new partition table,
    # so whatever the partition held is gone either way — but blkid would still
    # see the header of a previous encrypted system at the same offset. Opening
    # that one with the new passphrase failed after the table was already
    # rewritten. Keeping an installation on --resume is not decided here: the
    # disks phase never gets to this plan when the disk holds one.
    local -a LUKS_FORMAT_ARGS=()
    _luks_format_args
    disk_plan_add_secret_stdin "Set up LUKS encryption on ${part} (${LUKS_VARIANT:-${LUKS_VARIANT_DEFAULT}})" \
        "${_LUKS_PASSPHRASE}" \
        cryptsetup luksFormat --batch-mode "${LUKS_FORMAT_ARGS[@]}" --key-file - "${part}"

    # The mapping created here is the one mkfs and the whole install run
    # against. Opening it without --allow-discards would leave discard off for
    # the entire installation even though the installed system will have it on
    # (crypttab + cmdline, lib/luks.sh) — mkfs would then skip its initial
    # discard, which is exactly the moment where it is worth the most.
    local -a open_args=(luksOpen --key-file -)
    if [[ "${LUKS_ALLOW_DISCARDS:-no}" == "yes" ]]; then
        open_args+=(--allow-discards)
    fi

    # Paths and the mapping name go in as positional arguments, never pasted into
    # the script text: on --resume the name comes from a crypttab on the disk.
    disk_plan_add_secret_stdin "Open LUKS container as /dev/mapper/${name}" \
        "${_LUKS_PASSPHRASE}" \
        bash -c 'cryptsetup "${@:3}" "$1" "$2"' \
        -- "${part}" "${name}" "${open_args[@]}"
}

# luks_ensure_keyfile — A key of its own for the initrd
#
# GRUB asks for the passphrase to read /boot and passes nothing on, so the initrd
# would ask again. The key is made right on the mounted encrypted root. It used to
# wait in /tmp for the chroot phase: a power cut lost it, the slot stayed behind
# and the finished system asked twice.
#
# Runs after every mount, also on --resume, and does nothing when the key is there
# and fits. File first, slot second: the other way round, a power cut in between
# leaves a slot nobody has the key to.
luks_ensure_keyfile() {
    [[ "${LUKS_ENABLED:-no}" == "yes" && "${DRY_RUN:-0}" != "1" ]] || return 0
    local part="${LUKS_PARTITION}" key="${MOUNTPOINT}${LUKS_KEYFILE_TARGET}"

    mkdir -p "${key%/*}"
    on_luks_container "${key%/*}" || \
        die "${key%/*} is not on the encrypted partition ${part} - a key written there would be readable by anyone"

    if [[ -s "${key}" ]] && cryptsetup open --test-passphrase --key-file "${key}" "${part}" 2>/dev/null; then
        einfo "The key for the initrd is in place"
        return 0
    fi
    luks_ask_passphrase "${part}" "The key that spares the second question at boot is missing.\nEnter the passphrase for ${part} to add it:" || \
        die "Without the passphrase for ${part} the key cannot be added. Nothing was changed - run --resume again."

    try_must "Creating a random key for the initrd" \
        bash -c 'umask 077; rm -f "$1" && dd if=/dev/urandom of="$1" bs=512 count=8 status=none && chmod 000 "$1" && sync -f "${1%/*}"' \
        -- "${key}"
    # 4096 random bytes need no slow key derivation; the passphrase keeps its own
    _SLACKWARE_SECRET_STDIN="${_LUKS_PASSPHRASE}" try_must "Adding the key to the LUKS container" \
        bash -c 'printf "%s" "${_SLACKWARE_SECRET_STDIN}" | cryptsetup luksAddKey --batch-mode --pbkdf pbkdf2 --pbkdf-force-iterations 1000 --key-file - "$1" "$2"' \
        -- "${part}" "${key}"
    _luks_prefer_key "${part}" "${key}"
}

# _luks_prefer_key <partition> <key file> — Try the slot of the key first
#
# The initrd gives no slot number, so cryptsetup would run the slow derivation of
# the passphrase on the key and fail before it got to the right slot: seconds and
# Argon2id's memory at every start. LUKS1 has no priorities. Not worth a stop.
_luks_prefer_key() {
    local slot
    cryptsetup isLuks --type luks2 "$1" 2>/dev/null || return 0
    slot=$( (LC_ALL=C cryptsetup open --test-passphrase --verbose --key-file "$2" "$1" 2>&1 || true) | \
        sed -n 's/^Key slot \([0-9][0-9]*\) unlocked.*/\1/p')
    if [[ -z "${slot}" ]] || ! cryptsetup config --priority prefer --key-slot "${slot}" "$1" 2>/dev/null; then
        ewarn "Could not mark the key slot as preferred - the system starts, only a little slower"
    fi
}

# luks_open_for_resume [question] — Open the container outside the planning path.
# Used by --resume and by the early mount in tui/progress.sh, where the disk
# plan never runs but the filesystem still has to be reachable.
luks_open_for_resume() {
    local part="${LUKS_PARTITION:-}"
    local name="${LUKS_NAME:-cryptroot}"

    [[ "${LUKS_ENABLED:-no}" == "yes" ]] || return 0
    [[ -b "${part}" ]] || return 1
    if [[ -b "/dev/mapper/${name}" ]]; then
        # An open mapping of the same name can belong to another disk
        if ! same_device "$(luks_backing_device "${name}")" "${part}"; then
            eerror "/dev/mapper/${name} is open, but not on ${part}"
            return 1
        fi
        _luks_catch_up_discards "${name}"
        return 0
    fi

    # The config deliberately never stores the passphrase
    luks_ask_passphrase "${part}" "${1:-Enter the passphrase for the encrypted partition\n${part}:}" || return 1

    # Full `if`, not `[[ … ]] && …`: under set -e a false test would make the
    # whole and-list return 1 and take the installer down with it.
    local -a open_args=(luksOpen --key-file -)
    if [[ "${LUKS_ALLOW_DISCARDS:-no}" == "yes" ]]; then
        open_args+=(--allow-discards)
    fi
    _luks_with_passphrase "${open_args[@]}" "${part}" "${name}" || return 1

    # A dry run has to look inside, but may not leave the disk unlocked: the exit
    # trap closes what is named here
    if [[ "${DRY_RUN:-0}" == "1" ]]; then _DRY_LUKS_OPENED="${name}"; fi

    einfo "Opened LUKS container ${part} as /dev/mapper/${name}"
    return 0
}

# _luks_catch_up_discards — --resume opens a container before it has read the
# configuration inside, so it cannot know yet that TRIM was allowed
_luks_catch_up_discards() {
    [[ "${LUKS_ALLOW_DISCARDS:-no}" == "yes" && "${DRY_RUN:-0}" != "1" ]] || return 0
    if cryptsetup status "$1" 2>/dev/null | grep 'discards' >/dev/null; then return 0; fi
    _luks_with_passphrase refresh --allow-discards --key-file - "$1" || \
        ewarn "Could not turn TRIM on for the open container - it works after the reboot"
}

# luks_close — Close the container (used when unmounting the target).
luks_close() {
    local name="${LUKS_NAME:-cryptroot}"
    _DRY_LUKS_OPENED=""
    [[ -b "/dev/mapper/${name}" ]] || return 0
    cryptsetup luksClose "${name}" 2>/dev/null \
        || ewarn "Could not close LUKS container ${name}"
}

# disk_size_bytes — Size of a disk in bytes (empty when unknown)
disk_size_bytes() {
    lsblk -bdno SIZE "$1" 2>/dev/null | tr -d ' ' || true
}

# --- Phase 2: Execution ---

# _devices_on — The disk and everything built on it, children first
# lsblk follows the whole tree: partitions, open LUKS containers, LVM, RAID.
_devices_on() {
    lsblk -nrpo NAME "$1" 2>/dev/null | awk '{ line[NR] = $1 } END { for (i = NR; i > 0; i--) print line[i] }'
}

# _real_devices — device names on stdin, each as the node behind it
_real_devices() {
    local name
    while IFS= read -r name; do readlink -f -- "${name}" 2>/dev/null || printf '%s\n' "${name}"; done
}

# release_other_target — Let go of an interrupted installation on ANOTHER disk
#
# It can still be mounted from an earlier run in this live session. A new
# installation on a different disk then found the mount point taken, wrote its
# packages into the old one, and checkpoint_clear took the checkpoints of the disk
# nobody had agreed to give up. That disk stays as it is, --resume still finds it.
release_other_target() {
    [[ "${DRY_RUN:-0}" != "1" ]] || return 0
    mountpoint -q "${MOUNTPOINT}" 2>/dev/null || return 0

    local source other="" mapping=""
    source=$(findmnt -nro SOURCE "${MOUNTPOINT}" 2>/dev/null | head -1) || source=""
    source="${source%%\[*}"
    if [[ "${source}" == /dev/mapper/* ]]; then
        mapping="${source#/dev/mapper/}"
        source=$(luks_backing_device "${mapping}")
    fi
    if [[ "${source}" == /dev/* ]]; then other=$(partition_to_disk "${source}"); fi
    if same_device "${other}" "${TARGET_DISK}"; then return 0; fi

    if [[ -n "${other}" ]]; then
        ewarn "The interrupted installation on ${other} is left as it is; ./install.sh --resume can still continue it"
        # Only what the installer has put there. cleanup_target_disk would let go of
        # the whole disk, and that one may carry the running system and its /home.
        _unmount_target
        if [[ -n "${mapping}" ]]; then
            cryptsetup luksClose "${mapping}" 2>/dev/null || ewarn "Could not close LUKS container ${mapping}"
        fi
    fi
    if mountpoint -q "${MOUNTPOINT}" 2>/dev/null; then
        die "${MOUNTPOINT} is in use by '${source:-something unknown}', which is not on ${TARGET_DISK}. Unmount it (umount -R ${MOUNTPOINT}) and start again. Nothing was changed."
    fi
}

# cleanup_target_disk — Let go of the target disk before it is repartitioned
#
# Leftovers of an earlier attempt, or what the live medium mounted by itself.
# The mounts to look for are not only those of /dev/sdX1: with LUKS the root is
# mounted from /dev/mapper/<name>, and leaving it there kept the container open
# and made every second attempt fail.
cleanup_target_disk() {
    local disk="${TARGET_DISK}"

    if [[ "${DRY_RUN}" == "1" ]]; then
        einfo "[DRY-RUN] Would cleanup ${disk}"
        return 0
    fi

    einfo "Cleaning up ${disk} (unmounting, deactivating swap)..."

    # The same device has many names (/dev/disk/by-uuid/..., /dev/mapper/... and
    # /dev/dm-0), and /proc shows the one it was mounted by
    local devices dev mnt
    devices=$(_devices_on "${disk}" | _real_devices)

    # Swap: partitions of this disk, and swap files on its filesystems
    local kind
    while read -r dev kind; do
        [[ -z "${dev}" ]] && continue
        printf -v dev '%b' "${dev}"
        if [[ "${kind}" == "file" ]]; then
            local source
            source=$(findmnt -nro SOURCE -T "${dev}" 2>/dev/null) || source=""
            # An empty pattern matches an empty list: somebody else's swap file
            [[ -n "${source}" ]] || continue
            grep -qxF -- "$(_real_devices <<< "${source%%\[*}")" <<< "${devices}" || continue
        else
            grep -qxF -- "$(_real_devices <<< "${dev}")" <<< "${devices}" || continue
        fi
        if swapoff "${dev}" 2>/dev/null; then einfo "Deactivated swap: ${dev}"; fi
    done < <(awk 'NR > 1 {print $1, $2}' "${PROC_SWAPS:-/proc/swaps}" 2>/dev/null)

    # Mounts, nested ones first
    while IFS= read -r mnt; do
        [[ -z "${mnt}" ]] && continue
        printf -v mnt '%b' "${mnt}"    # a space in a mount point is written as \040
        if umount -l "${mnt}" 2>/dev/null; then einfo "Unmounted: ${mnt}"; fi
    done < <(while read -r dev mnt _; do
                 [[ "${dev}" == /dev/* ]] || continue
                 printf -v dev '%b' "${dev}"    # /dev/disk/by-label/MY\134x20DISK
                 if grep -qxF -- "$(_real_devices <<< "${dev}")" <<< "${devices}"; then printf '%s\n' "${mnt}"; fi
             done < "${PROC_MOUNTS:-/proc/mounts}" 2>/dev/null | sort -r)

    # Open LUKS containers, under whatever name
    while read -r dev kind; do
        if [[ "${kind}" == "crypt" ]]; then
            ewarn "Closing LUKS container ${dev}"
            cryptsetup close "${dev##*/}" 2>/dev/null || true
        fi
    done < <(lsblk -nrpo NAME,TYPE "${disk}" 2>/dev/null)

    # Whatever is still stacked on the disk keeps the old partitions busy: the
    # kernel would refuse the new table and formatting would hit the old
    # boundaries. Nothing has been written yet, so this is the moment to stop.
    local holders
    holders=$(lsblk -nrpo NAME,TYPE "${disk}" 2>/dev/null | awk '$2 != "disk" && $2 != "part" {print $1 " (" $2 ")"}' | sort -u | paste -sd' ' -)
    if [[ -n "${holders}" ]]; then
        die "${disk} is still in use by: ${holders}. Release it (LVM: vgchange -an, RAID: mdadm --stop) and start again. Nothing was changed."
    fi

    einfo "Cleanup of ${disk} complete"
}

# wait_for_block_device — wait until a device node actually exists
#
# udev creates nodes asynchronously after partprobe, so "the partition table is
# written" and "the device node is usable" are two different moments. Returns 0
# as soon as the node is there, non-zero if it never shows up within `timeout`
# seconds (default 10) — so the caller can abort instead of formatting a path
# that does not exist.
#
# udevadm is not on every live medium; the [[ -b ]] loop works without it, which
# is why the settle call is tolerant and doubles as the delay when present.
wait_for_block_device() {
    local dev="$1"
    local timeout="${2:-10}"
    local waited=0

    [[ -z "${dev}" ]] && return 0

    while (( waited < timeout )); do
        [[ -b "${dev}" ]] && return 0
        # settle first (it returns as soon as the queue drains), re-check, and
        # only then spend a second. Using settle AS the delay looked tidier but
        # made the timeout meaningless: with an empty udev queue it returns
        # instantly, so the whole loop burned through in microseconds and the
        # helper degenerated into the very race it exists to remove.
        udevadm settle --timeout=1 >/dev/null 2>&1 || true
        [[ -b "${dev}" ]] && return 0
        sleep 1
        (( waited++ )) || true
    done

    [[ -b "${dev}" ]]
}

# _kernel_sees_table — Do the kernel's partitions match the table on the disk?
# SYSFS_BLOCK is overridable for tests.
_kernel_sees_table() {
    local sys="${SYSFS_BLOCK:-/sys/class/block}" dump part start size k_start k_size
    local factor=1 seen=0 re='^(/dev/[^ ]+) *: *start= *([0-9]+), *size= *([0-9]+)'
    dump=$(sfdisk --dump "${TARGET_DISK}" 2>/dev/null) || return 1

    local line
    while IFS= read -r line; do
        # sysfs counts in 512-byte units, sfdisk in sectors of the disk
        if [[ "${line}" =~ ^sector-size:\ *([0-9]+) ]]; then factor=$(( BASH_REMATCH[1] / 512 )); fi
        [[ "${line}" =~ ${re} ]] || continue
        part="${BASH_REMATCH[1]##*/}" start="${BASH_REMATCH[2]}" size="${BASH_REMATCH[3]}"
        seen=1
        read -r k_start 2>/dev/null < "${sys}/${part}/start" || return 1
        read -r k_size 2>/dev/null < "${sys}/${part}/size" || return 1
        [[ "${k_start}" -eq $(( start * factor )) && "${k_size}" -eq $(( size * factor )) ]] || return 1
    done <<< "${dump}"
    [[ ${seen} -eq 1 ]]
}

# _reread_partition_table — make the kernel pick up a freshly written table
#
# A node called /dev/sda2 proves nothing: it may be the OLD second partition.
# The error of partprobe used to be ignored, and mkfs would then have run on the
# old boundaries.
_reread_partition_table() {
    local i
    for i in 1 2 3 4 5; do
        if command -v partprobe &>/dev/null; then
            partprobe "${TARGET_DISK}" 2>/dev/null || true
        else
            blockdev --rereadpt "${TARGET_DISK}" 2>/dev/null || true
        fi
        udevadm settle --timeout=5 >/dev/null 2>&1 || true
        if _kernel_sees_table; then return 0; fi
        sleep 1
    done
    die "The new partition table is written, but the kernel still uses the old one. Formatting now would hit the wrong places. Reboot the live medium and start again."
}

# _wait_for_planned_partitions — block until every partition in the plan exists
#
# Split out of disk_execute_plan so it can be tested for real: the caller runs
# only under DRY_RUN=0, where exercising it in place would mean letting sfdisk
# and mkfs loose on a device. Review found the original assertions were greps
# over `declare -f`, which passed even after the loop was narrowed to the ESP
# alone — i.e. exactly the regression this code exists to prevent.
_wait_for_planned_partitions() {
    local _part
    for _part in "${ESP_PARTITION:-}" "${ROOT_PARTITION:-}" \
                 "${SWAP_PARTITION:-}" "${LUKS_PARTITION:-}"; do
        [[ -z "${_part}" ]] && continue
        # With LUKS, ROOT_PARTITION is /dev/mapper/<name>: cryptsetup creates it
        # later in this same plan, so right after sfdisk it cannot exist yet and
        # waiting for it killed every encrypted install. The partition behind
        # the container is LUKS_PARTITION, which is waited for like any other.
        [[ "${_part}" == /dev/mapper/* ]] && continue
        wait_for_block_device "${_part}" && continue

        die "Partition ${_part} did not appear after partprobe - the kernel has not picked up the new partition table. The next step would operate on a device that does not exist."
    done
}

# disk_execute_plan — Execute all planned disk operations
disk_execute_plan() {
    if [[ ${#DISK_ACTIONS[@]} -eq 0 ]]; then
        # validate_config refuses other schemes; this is the last line of
        # defence before the partition table is overwritten.
        [[ "${PARTITION_SCHEME:-auto}" == "auto" ]] || \
            die "Partition scheme '${PARTITION_SCHEME}' is not supported - refusing to touch ${TARGET_DISK}"
        disk_plan_auto
    fi

    # Clean up any leftover mounts from previous installation attempts
    cleanup_target_disk

    # The plan opens a new container under this name. Whatever still holds it
    # after the cleanup is on another disk: stop while nothing is written yet.
    if [[ "${LUKS_ENABLED:-no}" == "yes" && "${DRY_RUN:-0}" != "1" && -e "/dev/mapper/${LUKS_NAME:-cryptroot}" ]]; then
        die "/dev/mapper/${LUKS_NAME:-cryptroot} is in use by another disk. Close it (cryptsetup close) and start again - nothing was changed."
    fi

    disk_plan_show

    local i
    for (( i = 0; i < ${#DISK_ACTIONS[@]}; i++ )); do
        local entry="${DISK_ACTIONS[$i]}"
        local desc="${entry%%|||*}"
        local cmd="${entry#*|||}"
        local stdin_data="${DISK_STDIN[$i]:-}"

        einfo "[$((i + 1))/${#DISK_ACTIONS[@]}] ${desc}"

        if [[ -n "${stdin_data}" ]]; then
            if [[ "${DISK_SECRET[$i]:-0}" == "1" ]]; then
                # Secret payload (LUKS passphrase): goes through the
                # environment, never the command line — `ps` shows argv to
                # every user, /proc/PID/environ only to root.
                _SLACKWARE_SECRET_STDIN="${stdin_data}" \
                    try "${desc}" bash -c 'printf "%s" "${_SLACKWARE_SECRET_STDIN}" | '"${cmd}"
            else
                try "${desc}" bash -c "printf '%s' $(printf '%q' "${stdin_data}") | ${cmd}"
            fi
        else
            try "${desc}" bash -c "${cmd}"
        fi

        # The race is HERE, not after the loop. sfdisk writes the table and the
        # very next action (mkfs.vfat on the ESP, cryptsetup luksFormat) opens a
        # node udev may not have created yet — both are entries in this same
        # DISK_ACTIONS list. Waiting once the whole plan has run, which is what
        # the old `sleep 2` did and what the first version of this fix kept
        # doing, arrives after the formatting it was meant to protect.
        if [[ "${DRY_RUN}" != "1" && "${cmd}" == *sfdisk* ]]; then
            _reread_partition_table
            _wait_for_planned_partitions
        fi
    done

    # Any system found by the hardware scan is gone now.
    if [[ "${DRY_RUN:-0}" != "1" ]]; then
        declare -gA DETECTED_OSES=()
        WINDOWS_DETECTED=0
        LINUX_DETECTED=0
        DETECTED_OSES_SERIALIZED=""
        export WINDOWS_DETECTED LINUX_DETECTED DETECTED_OSES_SERIALIZED
    fi

    einfo "All disk operations completed"
}

# --- Mount/unmount ---

# _keep_mounts_here — What is mounted below the target stays out of other namespaces
#
# systemd shares all mounts, and every service with a namespace of its own (udev,
# NetworkManager and some twenty more) gets a copy. The copies of /dev and /sys were
# never taken down there, and the LUKS container stayed open after the installation
# (29.12.2026, live medium of Fedora 45). Before anything is mounted below.
_keep_mounts_here() {
    mount --make-private "${MOUNTPOINT}" 2>/dev/null || ewarn "Other programs of the live medium can keep the disk busy"
}

# mount_filesystems — Mount root, ESP, and btrfs subvolumes
mount_filesystems() {
    einfo "Mounting filesystems..."

    if [[ "${DRY_RUN}" == "1" ]]; then
        einfo "[DRY-RUN] Would mount filesystems"
        return 0
    fi

    mkdir -p "${MOUNTPOINT}"

    # Never chosen (unset) means the default, the same as in config_load; only
    # an explicitly empty layout means no subvolumes.
    if [[ "${FILESYSTEM:-}" == "btrfs" ]]; then
        BTRFS_SUBVOLUMES="${BTRFS_SUBVOLUMES-${BTRFS_DEFAULT_SUBVOLUMES}}"
        # Root still mounted from an earlier run: the wizard's config file may
        # say "no subvolumes" although that run found and mounted @.
        if [[ -z "${BTRFS_SUBVOLUMES}" ]] && mountpoint -q "${MOUNTPOINT}" 2>/dev/null && \
           findmnt -no OPTIONS "${MOUNTPOINT}" 2>/dev/null | grep -E 'subvol=/@(,|$)' >/dev/null; then
            BTRFS_SUBVOLUMES="@:/"
        fi
        export BTRFS_SUBVOLUMES
    fi

    local fs="${FILESYSTEM:-btrfs}"

    if [[ "${fs}" == "btrfs" ]]; then
        # Subvolume CREATION only makes sense on a fresh filesystem, so it stays
        # gated on root not being mounted yet. Subvolume MOUNTING must happen
        # unconditionally — see the loop further down.
        if ! mountpoint -q "${MOUNTPOINT}" 2>/dev/null; then
            # Mount btrfs top level to create subvolumes
            try "Mounting btrfs root" mount "${ROOT_PARTITION}" "${MOUNTPOINT}"

            # Failing to read them is not the same as having none: without its @
            # an installation that exists would go on in the top level
            local subvolumes
            subvolumes=$(btrfs subvolume list "${MOUNTPOINT}" 2>>"${LOG_FILE}") || {
                umount "${MOUNTPOINT}" 2>/dev/null || true
                die "The btrfs subvolumes of ${ROOT_PARTITION} cannot be read. Nothing was changed."
            }

            if [[ -n "${BTRFS_SUBVOLUMES:-}" ]]; then
                local -a parts
                IFS=':' read -ra parts <<< "${BTRFS_SUBVOLUMES}"
                local idx
                for (( idx = 0; idx < ${#parts[@]}; idx += 2 )); do
                    local subvol="${parts[$idx]}"
                    if ! awk -v s="${subvol}" '$NF == s { found = 1 } END { exit !found }' <<< "${subvolumes}"; then
                        try "Creating btrfs subvolume ${subvol}" \
                            btrfs subvolume create "${MOUNTPOINT}/${subvol}"
                    fi
                done
            fi

            # An explicitly empty layout means "create nothing", not "there is
            # no @": a resumed run may find one on the disk. Record it, so fstab
            # and GRUB describe the same root.
            if [[ -z "${BTRFS_SUBVOLUMES:-}" ]] && grep ' @$' <<< "${subvolumes}" >/dev/null; then
                BTRFS_SUBVOLUMES="@:/"
                export BTRFS_SUBVOLUMES
                einfo "Found an existing @ subvolume - using it as root"
            fi

            # Unmount the top level and remount the actual root. Without
            # subvolumes that is the top level itself — asking for subvol=@
            # there failed right after mkfs (void#35).
            umount "${MOUNTPOINT}"

            local root_opts="compress=zstd,noatime"
            [[ -n "${BTRFS_SUBVOLUMES:-}" ]] && root_opts="subvol=@,${root_opts}"
            try "Mounting btrfs root (${root_opts})" \
                mount -o "${root_opts}" "${ROOT_PARTITION}" "${MOUNTPOINT}"
            _keep_mounts_here
        fi

        # Mount the non-@ subvolumes ALWAYS — including the --resume path where
        # root came up already mounted. Skipping this let a resumed `users`
        # phase run with @home unmounted: `useradd -m` wrote the home directory
        # into @ instead, and at boot fstab mounted an empty @home over it, so
        # logins failed (SDDM/GDM bounced, SSH could not chdir to home).
        # Caught on a real HP ProBook 450 G8 resume in the Gentoo installer.
        if [[ -n "${BTRFS_SUBVOLUMES:-}" ]]; then
            local -a parts
            IFS=':' read -ra parts <<< "${BTRFS_SUBVOLUMES}"
            local idx
            for (( idx = 0; idx < ${#parts[@]}; idx += 2 )); do
                local subvol="${parts[$idx]}"
                local mpoint="${parts[$((idx + 1))]}"
                [[ "${subvol}" == "@" ]] && continue
                mkdir -p "${MOUNTPOINT}${mpoint}"
                if ! mountpoint -q "${MOUNTPOINT}${mpoint}" 2>/dev/null; then
                    try "Mounting subvolume ${subvol} at ${mpoint}" \
                        mount -o "subvol=${subvol},compress=zstd,noatime" \
                        "${ROOT_PARTITION}" "${MOUNTPOINT}${mpoint}"
                fi
            done
        fi
    else
        # Simple mount for ext4/xfs — no-op when already mounted (resume)
        if ! mountpoint -q "${MOUNTPOINT}" 2>/dev/null; then
            try "Mounting root filesystem" mount "${ROOT_PARTITION}" "${MOUNTPOINT}"
            _keep_mounts_here
        fi
    fi

    # Mount ESP (idempotent — the resume path may already have it)
    local esp_mount="${MOUNTPOINT}/boot/efi"
    mkdir -p "${esp_mount}"
    if ! mountpoint -q "${esp_mount}" 2>/dev/null; then
        try "Mounting ESP" mount "${ESP_PARTITION}" "${esp_mount}"
    fi

    # Activate swap if partition — unless an earlier pass already did: swapon on
    # an active device fails, and the resume path comes through here twice.
    if [[ "${SWAP_TYPE:-}" == "partition" && -n "${SWAP_PARTITION:-}" ]] && \
       ! swap_is_active "${SWAP_PARTITION}"; then
        try "Activating swap" swapon "${SWAP_PARTITION}"
    fi

    einfo "Filesystems mounted at ${MOUNTPOINT}"
}

# _unmount_target — Everything under MOUNTPOINT and nothing else
_unmount_target() {
    # Turned on inside the chroot; while it is active the root filesystem stays
    # busy behind a lazy unmount and the LUKS container cannot be closed
    local file
    for file in "${MOUNTPOINT}/swap/swapfile" "${MOUNTPOINT}/var/swapfile"; do
        if swap_is_active "${file}"; then
            swapoff "${file}" 2>/dev/null || ewarn "Could not turn off the swap file"
        fi
    done

    # In reverse order: nested mounts first
    local -a mounts
    readarray -t mounts < <(awk -v mp="${MOUNTPOINT}" '$2 == mp || index($2, mp "/") == 1 {print $2}' "${PROC_MOUNTS:-/proc/mounts}" 2>/dev/null | sort -r)

    local mnt
    for mnt in "${mounts[@]}"; do
        if [[ -n "${mnt}" ]]; then umount -l "${mnt}" 2>/dev/null || true; fi
    done
}

# unmount_filesystems — Unmount everything in reverse order
unmount_filesystems() {
    einfo "Unmounting filesystems..."

    if [[ "${DRY_RUN}" == "1" ]]; then
        einfo "[DRY-RUN] Would unmount filesystems"
        return 0
    fi

    # Deactivate swap
    if [[ "${SWAP_TYPE:-}" == "partition" && -n "${SWAP_PARTITION:-}" ]]; then
        swapoff "${SWAP_PARTITION}" 2>/dev/null || true
    fi

    # "umount -l" comes back at once, and the next thing may be the power button
    sync
    _unmount_target
    sync

    # Close the LUKS container last — it can only go once nothing is mounted
    # on top of it.
    if [[ "${LUKS_ENABLED:-no}" == "yes" ]]; then
        luks_close
    fi

    einfo "Filesystems unmounted"
}

# get_uuid — Get UUID of a partition (empty when there is none; callers check)
get_uuid() {
    blkid -s UUID -o value "$1" 2>/dev/null || true
}
