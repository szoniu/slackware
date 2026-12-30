#!/usr/bin/env bash
# resume.sh — Find an interrupted installation on the disks and read its state
source "${LIB_DIR}/protection.sh"

# Where the outer process leaves the configuration on the target disk. A fixed
# name, not $(basename "${CONFIG_FILE}"): with `--config my.conf` the copy was
# saved under that name and --resume never found it.
readonly CONFIG_ON_TARGET="${TARGET_STATE_DIR}/config"

# The Wi-Fi network of the wizard, kept there for the same reason
readonly WIFI_ON_TARGET="${TARGET_STATE_DIR}/wifi.nmconnection"

# Results of the scan
RESUME_FOUND_PARTITION=""
RESUME_FOUND_FSTYPE=""
RESUME_HAS_CONFIG=0
# Encrypted partitions that nobody could look into
RESUME_LOCKED=""
# Partitions with a filesystem that could not be mounted for a look
RESUME_UNREADABLE=""

# _mount_installed_root — Mount the root of an installed system read-only
#
# Untouched first: this looks at every disk of the computer, and most of what is
# there belongs to others. Only an interrupted installation of ours is mounted again
# with its journal replayed, because after a power cut part of it is still in there.
# Its directory is found without that, see checkpoint_migrate_to_target.
#
# btrfs: subvol=@ FIRST. Mounting the top level of the filesystem always
# succeeds, so trying it first never got to @, and an installation living in @
# was invisible to --resume (void#36).
_mount_installed_root() {
    local part="$1" fstype="$2" mp="$3" subvol=""
    if [[ "${fstype}" == "btrfs" ]] && mount_untouched "${part}" "${fstype}" "${mp}" subvol=@; then
        subvol="@"
    else
        mount_untouched "${part}" "${fstype}" "${mp}" || return 1
    fi
    # Not "are there checkpoints": those can be in the journal only
    [[ -d "${mp}${TARGET_STATE_DIR}" && ! -L "${mp}${TARGET_STATE_DIR}" ]] || return 0
    release_untouched "${mp}" || return 1
    mount -o "ro${subvol:+,subvol=${subvol}}" "${part}" "${mp}" 2>/dev/null
}

# with_installed_root — Run a function with the root directory of a partition
# Usage: with_installed_root /dev/sdX2 btrfs function [args...]
# The function gets the directory as its last argument. Uses an existing mount
# if there is one; a live medium may have mounted the top level of a btrfs, so
# @ is looked for there too. Returns 1 when the partition cannot be mounted.
with_installed_root() {
    local part="$1" fstype="$2"
    shift 2

    local mp rc=0
    mp=$(findmnt -rn -o TARGET -S "${part}" 2>/dev/null | head -1) || true
    if [[ -n "${mp}" ]]; then
        if [[ -d "${mp}/@/etc" && ! -d "${mp}/etc" ]]; then mp="${mp}/@"; fi
        "$@" "${mp}" || rc=$?
        return "${rc}"
    fi

    mp=$(mktemp -d "${TMPDIR:-/tmp}/slackware-resume.XXXXXX") || return 1
    if ! _mount_installed_root "${part}" "${fstype}" "${mp}"; then
        rmdir "${mp}" 2>/dev/null || true
        # What is on top of it (LVM, RAID, the live medium itself) is looked at by its own name
        if ! compgen -G "${SYSFS_ROOT:-/sys}/class/block/$(basename "$(readlink -f "${part}")")/holders/*" >/dev/null; then
            RESUME_UNREADABLE+="${RESUME_UNREADABLE:+ }${part}"
        fi
        return 1
    fi
    "$@" "${mp}" || rc=$?
    release_untouched "${mp}" || true
    rmdir "${mp}" 2>/dev/null || true
    return "${rc}"
}

# _has_checkpoints — does this root directory hold installer checkpoints?
# Only a real directory of root's counts: what is read here steers the install.
_has_checkpoints() {
    local dir="$1${TARGET_STATE_DIR}"
    [[ -d "${dir}" && ! -L "${dir}" && -O "${dir}" ]] || return 1
    [[ ! -L "$1${CHECKPOINT_DIR_SUFFIX}" && ! -L "$1${CONFIG_ON_TARGET}" ]] || return 1
    compgen -G "$1${CHECKPOINT_DIR_SUFFIX}/*" >/dev/null
}

# _copy_resume_data — Bring checkpoints (and the config, if any) off the disk
# Sets RESUME_HAS_CONFIG.
_copy_resume_data() {
    local root="$1"
    _has_checkpoints "${root}" || return 1

    # A stale working set must not mix with the one from the disk.
    rm -rf "${CHECKPOINT_DIR}"
    mkdir -p "${CHECKPOINT_DIR}"
    cp -a "${root}${CHECKPOINT_DIR_SUFFIX}/." "${CHECKPOINT_DIR}/" || return 1

    RESUME_HAS_CONFIG=0
    if [[ -f "${root}${CONFIG_ON_TARGET}" ]]; then
        # It carries password hashes. A new file, never one that is already there:
        # that could belong to somebody else, or be a link to another place.
        rm -f "${CONFIG_FILE}"
        ( umask 077; cp "${root}${CONFIG_ON_TARGET}" "${CONFIG_FILE}" ) || return 1
        RESUME_HAS_CONFIG=1
    fi
    # Not over one that was set up just now
    local wifi="${WIFI_PROFILE_STAGE:-/tmp/slackware-installer-wifi.nmconnection}"
    if [[ -f "${root}${WIFI_ON_TARGET}" && ! -L "${root}${WIFI_ON_TARGET}" && ! -e "${wifi}" ]]; then
        ( umask 077; cp "${root}${WIFI_ON_TARGET}" "${wifi}" ) || ewarn "The Wi-Fi network of the interrupted installation cannot be read"
    fi
    return 0
}

# _scan_filesystems [device] — Look at every filesystem the kernel can see now,
# or only at those on this device
_scan_filesystems() {
    local part fstype
    while IFS=' ' read -r part fstype; do
        case "${fstype}" in
            ext4|xfs|btrfs) ;;
            *) continue ;;
        esac
        if with_installed_root "${part}" "${fstype}" _copy_resume_data; then
            RESUME_FOUND_PARTITION="${part}"
            RESUME_FOUND_FSTYPE="${fstype}"
            return 0
        fi
    done < <(lsblk -lno PATH,FSTYPE "$@" 2>/dev/null || true)
    return 1
}

# _closed_luks_partitions — LUKS containers nobody has opened yet
_closed_luks_partitions() {
    local part fstype
    while IFS=' ' read -r part fstype; do
        [[ "${fstype}" == "crypto_LUKS" ]] || continue
        if lsblk -lno TYPE "${part}" 2>/dev/null | grep -x 'crypt' >/dev/null; then continue; fi
        echo "${part}"
    done < <(lsblk -lno PATH,FSTYPE 2>/dev/null || true)
}

# resume_open_luks — Unlock closed containers one by one and look inside (void#44)
#
# A closed container is all a reboot leaves of an encrypted installation. "Not
# here" is said only about containers that were really opened; the others end up
# in RESUME_LOCKED. The right one stays open, the rest is closed again.
resume_open_luks() {
    local part
    local -a parts=()
    readarray -t parts < <(_closed_luks_partitions)
    [[ -n "${parts[*]}" ]] || return 1
    # Without cryptsetup every passphrase would look like a wrong one. Look again
    # after installing it: "skip this step" also ends with 0.
    command -v cryptsetup >/dev/null 2>&1 || install_live_tools cryptsetup || true
    if ! command -v cryptsetup >/dev/null 2>&1; then
        ewarn "This live medium has no cryptsetup - encrypted partitions cannot be opened"
        RESUME_LOCKED="${parts[*]}"
        return 1
    fi
    # A taken name would look like a wrong passphrase for every container in turn
    if _luks_name_taken; then
        die "/dev/mapper/${LUKS_NAME:-cryptroot} is already open and holds no interrupted installation. Close it (cryptsetup close ${LUKS_NAME:-cryptroot}) and run --resume again. Nothing was changed."
    fi
    for part in "${parts[@]}"; do
        [[ -n "${part}" ]] || continue
        if ! _resume_unlock "${part}"; then
            RESUME_LOCKED+="${RESUME_LOCKED:+ }${part}"
            continue
        fi
        if _scan_filesystems "${part}"; then return 0; fi
        luks_close
        # Somebody else's container with LVM inside: the live medium may have put
        # it to use at once. Going on, the right container would find its name taken.
        if _luks_name_taken; then
            die "${part} holds no interrupted installation, but cannot be closed again: something on it is in use (see lsblk). Release it (LVM: vgchange -an; then cryptsetup close ${LUKS_NAME:-cryptroot}), run --resume again and press Cancel for ${part}. Nothing was changed."
        fi
        luks_forget_passphrase
    done
    return 1
}

# _luks_name_taken — is there a mapping under the name this installer uses?
_luks_name_taken() { [[ -b "/dev/mapper/${LUKS_NAME:-cryptroot}" ]]; }

# _resume_unlock <partition> — ask, open, wait until lsblk knows what is inside
_resume_unlock() {
    LUKS_ENABLED=yes LUKS_PARTITION="$1" luks_open_for_resume \
        "$1 is encrypted. If the interrupted installation is on it,\nenter its passphrase. Cancel = leave it alone." || return 1
    udevadm settle --timeout=5 >/dev/null 2>&1 || true
}

# try_resume_from_disk — Scan all partitions for resume data (checkpoints + config)
# Returns: 0 = config + checkpoints found, 1 = only checkpoints, 2 = nothing found,
#          3 = nothing found, but some partitions stayed locked or could not be read
try_resume_from_disk() {
    RESUME_FOUND_PARTITION=""
    RESUME_FOUND_FSTYPE=""
    RESUME_HAS_CONFIG=0
    RESUME_LOCKED=""
    RESUME_UNREADABLE=""

    # Without it no partition can be looked at safely, and every one would seem unreadable
    command -v blockdev >/dev/null 2>&1 || install_live_tools blockdev || true
    command -v blockdev >/dev/null 2>&1 || \
        die "This live medium has no blockdev (package util-linux). Install it and run --resume again. Nothing was changed."

    einfo "Scanning partitions for previous installation data..."

    _scan_filesystems || resume_open_luks || true
    export RESUME_FOUND_PARTITION RESUME_FOUND_FSTYPE RESUME_HAS_CONFIG

    if [[ -z "${RESUME_FOUND_PARTITION}" ]]; then
        ewarn "No previous installation data found on any partition"
        if [[ -n "${RESUME_LOCKED}${RESUME_UNREADABLE}" ]]; then return 3; fi
        return 2
    fi
    if [[ ${RESUME_HAS_CONFIG} -eq 0 ]]; then
        ewarn "Resume: checkpoints recovered from ${RESUME_FOUND_PARTITION}, but no config there"
        return 1
    fi
    einfo "Resume: config and checkpoints recovered from ${RESUME_FOUND_PARTITION}"
    return 0
}

# rebase_on_found_partition — Make the recovered config describe THIS boot
#
# The config names devices as they were when the installation started. After a
# reboot with a USB disk plugged in, /dev/sda can be a different disk — and the
# config would point every later step at it. The partition the data was found on
# is the only reliable anchor, so all names are recomputed from it.
# Returns 1 when the config and the disk do not add up.
rebase_on_found_partition() {
    local found="${RESUME_FOUND_PARTITION:-}" old="${ROOT_PARTITION:-}"
    [[ -n "${found}" ]] || return 1

    if [[ "${found}" == /dev/mapper/* ]]; then
        LUKS_NAME="${found#/dev/mapper/}"
        is_dm_name "${LUKS_NAME}" || return 1
        found=$(luks_backing_device "${LUKS_NAME}")
        old="${LUKS_PARTITION:-}"
        ROOT_PARTITION="${RESUME_FOUND_PARTITION}"
        export LUKS_NAME ROOT_PARTITION
    elif [[ "${LUKS_ENABLED:-no}" == "yes" ]]; then
        eerror "The config says the root is encrypted, but ${found} is not"
        return 1
    fi

    local old_disk new_disk var num
    old_disk=$(partition_to_disk "${old}")
    new_disk=$(partition_to_disk "${found}")
    num="${found##*[!0-9]}"
    if [[ -z "${num}" || "${old##*[!0-9]}" != "${num}" ]]; then
        eerror "Config says the root is '${old:-unset}', the installation is on '${found:-unknown}'"
        return 1
    fi

    if [[ "${old_disk}" != "${new_disk}" ]]; then
        ewarn "The disk is now ${new_disk} (it was ${old_disk} when the installation started)"
        for var in ESP_PARTITION ROOT_PARTITION SWAP_PARTITION LUKS_PARTITION; do
            [[ "$(partition_to_disk "${!var:-}")" == "${old_disk}" ]] || continue
            num="${!var##*[!0-9]}"
            printf -v "${var}" '%s' "$(partition_path "${new_disk}" "${num}")"
            # shellcheck disable=SC2163  # eksport zmiennej o nazwie z ${var}
            export "${var}"
        done
    fi
    TARGET_DISK="${new_disk}"
    export TARGET_DISK
}

# --- Config inference from an installed system ---
#
# Used when the disk has checkpoints but no config. Each reader is defensive:
# a missing file means "nothing learned", never an error. Values that are
# already set win, except the ones that describe the disk itself.

# _resolve_uuid — UUID to device path
_resolve_uuid() {
    blkid -U "$1" 2>/dev/null || true
}

# _infer_from_fstab — partitions, filesystem, btrfs layout, swap partition
_infer_from_fstab() {
    local fstab="$1/etc/fstab"
    [[ -f "${fstab}" ]] || return 0

    local dev mpoint fstype opts _rest
    local layout="" root_seen=0
    while read -r dev mpoint fstype opts _rest || [[ -n "${dev}" ]]; do
        [[ -z "${dev}" || "${dev}" == \#* || -z "${mpoint}" ]] && continue

        if [[ "${dev}" == UUID=* ]]; then
            dev=$(_resolve_uuid "${dev#UUID=}")
        fi

        case "${mpoint}" in
            /)
                root_seen=1
                [[ -n "${dev}" ]] && ROOT_PARTITION="${dev}"
                case "${fstype}" in
                    ext4|xfs|btrfs) FILESYSTEM="${fstype}" ;;
                esac
                ;;
            /boot/efi)
                [[ -n "${dev}" && "${fstype}" == "vfat" ]] && ESP_PARTITION="${dev}"
                ;;
        esac

        if [[ "${fstype}" == "btrfs" && "${opts}" =~ (^|,)subvol=/?([^,]+) ]]; then
            layout+="${layout:+:}${BASH_REMATCH[2]}:${mpoint}"
        fi

        if [[ "${fstype}" == "swap" && "${dev}" == /dev/* ]]; then
            SWAP_PARTITION="${dev}"
            SWAP_TYPE="partition"
        fi
    done < "${fstab}"

    # An empty layout is information as well: installed without subvolumes. Left
    # unset, the default layout would be filled in by config_load and fstab
    # rewritten for a @ that is not there.
    if [[ ${root_seen} -eq 1 && "${FILESYSTEM:-}" == "btrfs" ]]; then
        BTRFS_SUBVOLUMES="${layout}"
        export BTRFS_SUBVOLUMES
    fi
    export ROOT_PARTITION FILESYSTEM ESP_PARTITION SWAP_PARTITION SWAP_TYPE
}

# _infer_from_slackpkg — the one uncommented line of /etc/slackpkg/mirrors
_infer_from_slackpkg() {
    local file="$1/etc/slackpkg/mirrors" url
    [[ -f "${file}" && -z "${MIRROR_URL:-}" ]] || return 0
    url=$(sed -n 's|^[[:space:]]*\(https\{0,1\}://.*\)/slackware64-[^/]*/*[[:space:]]*$|\1|p' "${file}" | head -1)
    if [[ -n "${url}" ]]; then
        MIRROR_URL="${url}"
        export MIRROR_URL
    fi
}

# _infer_from_hostname — /etc/HOSTNAME holds a full name (darkstar.example.net)
_infer_from_hostname() {
    local file="$1/etc/HOSTNAME" name
    [[ -f "${file}" && -z "${HOSTNAME:-}" ]] || return 0
    name=$(sed -n '/^[[:space:]]*\(#\|$\)/d; s/^[[:space:]]*\([^[:space:].]*\).*/\1/p; q' "${file}")
    if [[ -n "${name}" ]]; then
        HOSTNAME="${name}"
        export HOSTNAME
    fi
}

# _infer_from_timezone — /etc/localtime is a symlink, or a copy with
# /etc/localtime-copied-from pointing at the original
_infer_from_timezone() {
    [[ -z "${TIMEZONE:-}" ]] || return 0
    local link target
    for link in "$1/etc/localtime-copied-from" "$1/etc/localtime"; do
        target=$(readlink "${link}" 2>/dev/null) || continue
        if [[ "${target}" == *zoneinfo/* ]]; then
            TIMEZONE="${target#*zoneinfo/}"
            export TIMEZONE
            return 0
        fi
    done
}

# _infer_from_locale — the LANG that /etc/profile.d/lang.sh exports
_infer_from_locale() {
    local file="$1/etc/profile.d/lang.sh" lang
    [[ -f "${file}" && -z "${LOCALE:-}" ]] || return 0
    lang=$(sed -n 's/^[[:space:]]*export[[:space:]]\{1,\}LANG=["'\'']\{0,1\}\([A-Za-z0-9_.@-]*\).*/\1/p' "${file}" | tail -1)
    if [[ -n "${lang}" ]]; then
        LOCALE="${lang}"
        export LOCALE
    fi
}

# _infer_from_keymap — the map /etc/rc.d/rc.keymap loads
_infer_from_keymap() {
    local file="$1/etc/rc.d/rc.keymap" map
    [[ -f "${file}" && -z "${KEYMAP:-}" ]] || return 0
    map=$(sed -n 's/^[^#]*loadkeys[[:space:]]\{1,\}\([A-Za-z0-9_-][A-Za-z0-9_.-]*\).*/\1/p' "${file}" | head -1)
    map="${map%.gz}"
    map="${map%.map}"
    if [[ -n "${map}" && "${map}" != -* ]]; then
        KEYMAP="${map}"
        export KEYMAP
    fi
}

# _infer_swap_type — only when fstab did not already name a swap partition.
# Slackware enables zram out of the box, so the file is looked for first.
_infer_swap_type() {
    [[ -z "${SWAP_TYPE:-}" ]] || return 0
    # /swap is a subvolume of its own and not mounted here, so fstab has to do
    if [[ -f "$1/var/swapfile" ]] || grep -qE '^/swap/swapfile[[:space:]]' "$1/etc/fstab" 2>/dev/null; then
        SWAP_TYPE="file"
    elif grep -q '^[[:space:]]*ZRAM_ENABLE=1' "$1/etc/default/zram" 2>/dev/null; then
        SWAP_TYPE="zram"
    else
        SWAP_TYPE="none"
    fi
    export SWAP_TYPE
}

# _infer_hibernation — the swap phase leaves this file when it was chosen. Taken for
# "no", a resumed run would switch it off again.
_infer_hibernation() {
    if [[ -z "${HIBERNATION:-}" && -f "$1/etc/default/grub.d/zz-hibernation.cfg" ]]; then
        HIBERNATION="yes"
        export HIBERNATION
    fi
}

# _infer_luks_from_installed — Recover LUKS settings from /etc/crypttab.
# A resumed run has to know the raw container partition: ROOT_PARTITION is the
# mapper device, and the GRUB cmdline plus crypttab both need the UUID of the
# partition underneath it.
_infer_luks_from_installed() {
    local crypttab="$1/etc/crypttab"
    [[ -f "${crypttab}" ]] || return 0

    local name source_field _keyfile options
    while read -r name source_field _keyfile options || [[ -n "${name}" ]]; do
        [[ -z "${name}" || "${name}" == \#* ]] && continue

        # The name ends up in cryptsetup calls and /dev/mapper paths, and this
        # file comes from a disk nobody has vouched for.
        if ! is_dm_name "${name}"; then
            ewarn "Ignoring crypttab entry with an unusable name: ${name}"
            continue
        fi

        LUKS_ENABLED="yes"
        LUKS_NAME="${name}"
        if [[ "${source_field}" == UUID=* ]]; then
            LUKS_PARTITION=$(_resolve_uuid "${source_field#UUID=}")
        elif [[ "${source_field}" == /dev/* ]]; then
            LUKS_PARTITION="${source_field}"
        fi

        # The discard decision has to survive a resume, or the run would rewrite
        # crypttab without it and silently revoke a choice already made. Both
        # spellings count: dracut's `allow-discards` and the `discard` that
        # rc.luks and systemd use.
        case ",${options//[[:space:]]/}," in
            *,allow-discards,*|*,discard,*) LUKS_ALLOW_DISCARDS="yes" ;;
            *)                              LUKS_ALLOW_DISCARDS="no" ;;
        esac

        export LUKS_ENABLED LUKS_NAME LUKS_PARTITION LUKS_ALLOW_DISCARDS
        einfo "Inferred LUKS: ${LUKS_NAME} on ${LUKS_PARTITION:-unknown} (discard: ${LUKS_ALLOW_DISCARDS})"
        break
    done < "${crypttab}"
}

# _infer_all — run every reader against one root directory
_infer_all() {
    local root="$1"
    _infer_from_fstab "${root}"
    _infer_from_slackpkg "${root}"
    _infer_from_hostname "${root}"
    _infer_from_timezone "${root}"
    _infer_from_locale "${root}"
    _infer_from_keymap "${root}"
    _infer_swap_type "${root}"
    _infer_hibernation "${root}"
    _infer_luks_from_installed "${root}"
    return 0
}

# infer_config_from_partition — Read config from an installed system's files
# Usage: infer_config_from_partition /dev/sdX2 ext4
# Returns: 0 = sufficient config inferred, 1 = insufficient
infer_config_from_partition() {
    local part="$1" fstype="$2"

    ROOT_PARTITION="${part}"
    FILESYSTEM="${fstype}"
    PARTITION_SCHEME="auto"

    with_installed_root "${part}" "${fstype}" _infer_all || true

    # With LUKS the root is /dev/mapper/<name>; the disk is under the container.
    TARGET_DISK=$(partition_to_disk "${LUKS_PARTITION:-${ROOT_PARTITION}}")
    export ROOT_PARTITION FILESYSTEM PARTITION_SCHEME TARGET_DISK

    if [[ -n "${ROOT_PARTITION}" && -n "${ESP_PARTITION:-}" && -n "${FILESYSTEM}" ]]; then
        einfo "Config inference: sufficient configuration inferred from ${part}"
        return 0
    fi
    ewarn "Config inference: insufficient data from ${part}"
    return 1
}
