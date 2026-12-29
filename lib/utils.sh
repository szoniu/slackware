#!/usr/bin/env bash
# utils.sh — Utility functions: try (interactive recovery), countdown, dependency checks
source "${LIB_DIR}/protection.sh"

# btrfs_root_on_subvolume — is the root filesystem the @ subvolume?
#
# Only an explicitly empty layout means "no subvolumes"; an unset one was never
# chosen and gets the default (config_load), which has @.
btrfs_root_on_subvolume() {
    [[ "${FILESYSTEM:-}" == "btrfs" && -n "${BTRFS_SUBVOLUMES-@}" ]]
}

# mount_untouched <partition> <fstype> <dir> [option] — Look at a filesystem of
# somebody else without writing to it. The option is a subvolume, as in
# "subvol=@". Always followed by release_untouched <dir>.
#
# "ro" alone does write: after an unclean shutdown ext4, xfs and btrfs replay their
# journal first, read-only mount or not. Under a system that is only hibernated that
# destroys the filesystem. ext4 also finishes deleting files that were still open, with
# "noload" as well, and notes errors it meets while reading; only a device that is
# read-only itself keeps it from doing so. So the device stays read-only until the
# filesystem is unmounted.
#
# Without a filesystem type the journal is not skipped: the kernel then refuses the
# mount if there is anything in it.
#
# What is seen can be older than what the journal knows. Never take "nothing there" for
# an answer that allows formatting.
mount_untouched() {
    local opts="ro" rc=0
    # In use: whoever mounted it has replayed the journal, and their writes must not fail
    if _device_in_use "$1"; then
        mount -o "ro${4:+,$4}" "$1" "$3" 2>/dev/null || return
        return 0
    fi
    case "$2" in
        ext3|ext4) opts+=",noload" ;;
        xfs)       opts+=",norecovery" ;;
        btrfs)     opts+=",rescue=nologreplay" ;;
    esac
    case "$(blockdev --getro "$1" 2>/dev/null)" in
        0) # Noted first, so that cleanup can give it back after Ctrl+C. In a file,
           # because many looks are taken in a subshell.
           if [[ -z "${UNTOUCHED_LIST:-}" ]]; then UNTOUCHED_LIST=$(mktemp "${TMPDIR:-/tmp}/slackware-untouched.XXXXXX") || return 1; fi
           echo "$1 $3" >> "${UNTOUCHED_LIST}" || return 1
           blockdev --setro "$1" 2>/dev/null || rc=1 ;;
        1) ;;
        *) return 1 ;;    # no way to protect it
    esac
    if [[ ${rc} -eq 0 ]]; then mount -o "${opts}${4:+,$4}" "$1" "$3" 2>/dev/null || rc=$?; fi
    if [[ ${rc} -ne 0 ]]; then _unlock_untouched "$3"; fi
    return "${rc}"
}

# release_untouched <dir> — Unmount it and let the device be written to again
# Fails when it was busy and could only be detached: the filesystem is then still open
# in the kernel, and mounting it once more would show the same view of it.
release_untouched() {
    local rc=0
    umount "$1" 2>/dev/null || { rc=1; umount -l "$1" 2>/dev/null || true; }
    _unlock_untouched "$1"
    return "${rc}"
}

# release_all_untouched — For cleanup: what a look has left behind when it was stopped
release_all_untouched() {
    [[ -n "${UNTOUCHED_LIST:-}" && -f "${UNTOUCHED_LIST}" ]] || return 0
    local dir
    while read -r _ dir; do
        if [[ -z "${dir}" ]]; then continue; fi
        umount "${dir}" 2>/dev/null || umount -l "${dir}" 2>/dev/null || true
        _unlock_untouched "${dir}"
        rmdir "${dir}" 2>/dev/null || true
    done <<< "$(cat "${UNTOUCHED_LIST}")"
    rm -f "${UNTOUCHED_LIST}"
}

# _unlock_untouched <dir> — The devices mount_untouched has locked for this directory
_unlock_untouched() {
    local dev dir rest=""
    [[ -n "${UNTOUCHED_LIST:-}" && -f "${UNTOUCHED_LIST}" ]] || return 0
    while read -r dev dir; do
        if [[ -z "${dev}" ]]; then continue; fi
        if [[ "${dir}" != "$1" ]]; then rest+="${dev} ${dir}"$'\n'; continue; fi
        blockdev --setrw "${dev}" 2>/dev/null || ewarn "${dev} stays read-only until a restart (blockdev --setrw ${dev})"
    done <<< "$(cat "${UNTOUCHED_LIST}")"
    printf '%s' "${rest}" > "${UNTOUCHED_LIST}"
}

# _device_in_use — Is the device part of something that is mounted or open?
#
# findmnt names one device of a btrfs, although others can belong to it: those are in
# sysfs, for as long as it is mounted. Holders are LUKS, LVM and RAID on top of it.
_device_in_use() {
    local name sys="${SYSFS_ROOT:-/sys}"
    findmnt -rn -S "$1" >/dev/null 2>&1 && return 0
    name=$(readlink -f "$1") || return 1
    name="${name##*/}"
    compgen -G "${sys}/fs/btrfs/*/devices/${name}" >/dev/null || compgen -G "${sys}/class/block/${name}/holders/*" >/dev/null
}

# stay_awake — No sleep while the installer works, for as long as this process lives
# A live medium with a desktop puts an idle laptop to sleep, and after that the USB
# stick it runs from may be gone.
stay_awake() {
    local tool
    if [[ "${DRY_RUN:-0}" == "1" ]]; then return 0; fi
    for tool in systemd-inhibit elogind-inhibit; do
        command -v "${tool}" >/dev/null 2>&1 || continue
        "${tool}" --mode=block --what=sleep:idle:handle-lid-switch --who=slackware-installer \
            --why="Slackware is being installed" tail --pid=$$ -f /dev/null > /dev/null 2>&1 < /dev/null &
        return 0
    done
}

# feature_wanted — is an optional part of the system selected?
# "desktop" is everything but the short package list for tests.
feature_wanted() {
    case "$1" in
        luks)      [[ "${LUKS_ENABLED:-no}" == "yes" ]] ;;
        snapshots) [[ "${ENABLE_SNAPSHOTS:-no}" == "yes" ]] ;;
        desktop)   [[ "${PACKAGE_SET:-full}" != "minimal" ]] ;;
        *)         return 0 ;;
    esac
}

# record_problem — Something is missing, but the system will work without it
# Ends up in the summary and in a file on the installed system.
record_problem() {
    ewarn "$1"
    { printf '%s\t%s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || echo '?')" "$1" \
        >> "${SKIPPED_LOG}"; } 2>/dev/null || true
}

# install_system_file <name in data/system> <path on the system> [mode]
# Programs the installed system keeps. SYS_ROOT is empty in production.
install_system_file() {
    local target="${SYS_ROOT:-}$2"
    mkdir -p "${target%/*}" && install -m "${3:-755}" "${DATA_DIR}/system/$1" "${target}" || \
        die "Cannot write ${target}"
}

# try_must — try() without the "skip this step" answer
# For steps an installation cannot do without. A failed VERIFICATION does not
# belong here either: that ends in die, with no menu at all.
try_must() {
    _TRY_NO_SKIP=1 try "$@"
}

# try — Execute a command with interactive recovery on failure
# Usage: try "description" command [args...]
try() {
    local desc="$1"
    shift

    if [[ "${DRY_RUN:-0}" == "1" ]]; then
        einfo "[DRY-RUN] Would execute: $*"
        return 0
    fi

    while true; do
        einfo "Running: ${desc}"
        elog "Command: $*"

        local exit_code=0
        if [[ "${LIVE_OUTPUT:-0}" == "1" ]]; then
            # Show output on terminal AND log to file. The whole chroot phase
            # runs with LIVE_OUTPUT=1, so EVERY command goes through this pipe.
            # Capture the COMMAND's exit code via PIPESTATUS[0] — `tee`'s exit
            # (broken pipe / disk full) must not mask a real command
            # success/failure. The `if` also stops `set -e` from aborting on a
            # failed pipeline before we read PIPESTATUS.
            if "$@" 2>&1 | tee -a "${LOG_FILE}"; then
                exit_code=0
            else
                exit_code=${PIPESTATUS[0]}
            fi
        else
            "$@" >> "${LOG_FILE}" 2>&1 || exit_code=$?
        fi

        if [[ ${exit_code} -eq 0 ]]; then
            einfo "Success: ${desc}"
            return 0
        fi
        eerror "Failed (exit ${exit_code}): ${desc}"
        eerror "Command: $*"

        if [[ "${NON_INTERACTIVE:-0}" == "1" ]]; then
            die "Non-interactive mode - aborting on failure: ${desc} (see ${LOG_FILE})"
        fi

        # Restore stderr for dialog UI if it was redirected (fd 4 saved by screen_progress)
        local _stderr_redirected=0
        if { true >&4; } 2>/dev/null; then
            exec 2>&4
            _stderr_redirected=1
        fi

        local choice

        # Only a backend init_dialog has set up. In the chroot there is none, and
        # finding Slackware's own `dialog` on the PATH led into functions that
        # died on the unset DIALOG_CMD instead of offering a choice.
        if [[ -n "${DIALOG_CMD:-}" ]] && command -v "${DIALOG_CMD}" &>/dev/null; then
            # Full dialog UI available
            local -a answers=(
                "retry"    "Retry the command"
                "shell"    "Drop to a shell (type 'exit' to return)"
                "continue" "Skip this step and continue"
                "log"      "View last 50 lines of log"
                "abort"    "Abort installation"
            )
            if [[ "${_TRY_NO_SKIP:-0}" == "1" ]]; then answers=("${answers[@]:0:4}" "${answers[@]:6}"); fi
            choice=$(dialog_menu "Command Failed: ${desc}" "${answers[@]}") || choice="abort"
        else
            # No dialog (e.g. inside chroot) — simple text menu
            echo "" >&2
            echo "=== FAILED: ${desc} ===" >&2
            local _reply="" _keys="r/s/c/a"
            if [[ "${_TRY_NO_SKIP:-0}" == "1" ]]; then
                _keys="r/s/a"
                echo "  (r)etry  | (s)hell  | (a)bort     This step cannot be skipped." >&2
            else
                echo "  (r)etry  | (s)hell  | (c)ontinue  | (a)bort" >&2
            fi
            read -r -p "Choice [${_keys}]: " _reply < /dev/tty || _reply="a"
            case "${_keys}:${_reply}" in
                *:r*)        choice="retry" ;;
                *:s*)        choice="shell" ;;
                r/s/c/a:c*)  choice="continue" ;;
                *)           choice="abort" ;;
            esac
        fi

        case "${choice}" in
            retry)
                ewarn "Retrying: ${desc}"
                [[ ${_stderr_redirected} -eq 1 ]] && exec 2>>"${LOG_FILE}"
                continue
                ;;
            shell)
                ewarn "Dropping to shell. Type 'exit' to return to installer."
                # The failed command may have had a passphrase in its environment
                PS1="(slackware-installer rescue) \w \$ " \
                    env -u _SLACKWARE_SECRET_STDIN -u _PASSWORD_HASH bash --norc --noprofile || true
                [[ ${_stderr_redirected} -eq 1 ]] && exec 2>>"${LOG_FILE}"
                continue
                ;;
            continue)
                ewarn "Skipping: ${desc} (user chose to continue)"
                # A "continue" swallows the failure and the phase still sets
                # its checkpoint, so without a durable record an incomplete
                # install looks complete. run_post_install surfaces this file.
                { printf '%s\t%s\tcmd: %s\n' \
                    "$(date -u '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || echo '?')" \
                    "${desc}" "$*" >> "${SKIPPED_LOG}"; } 2>/dev/null || true
                [[ ${_stderr_redirected} -eq 1 ]] && exec 2>>"${LOG_FILE}"
                return 0
                ;;
            log)
                local _tmplog
                _tmplog=$(mktemp) && tail -50 "${LOG_FILE}" > "${_tmplog}" 2>/dev/null || true
                dialog_textbox "Log (last 50 lines)" "${_tmplog}" || true
                rm -f "${_tmplog}" 2>/dev/null
                [[ ${_stderr_redirected} -eq 1 ]] && exec 2>>"${LOG_FILE}"
                continue
                ;;
            abort)
                die "Aborted by user after failure: ${desc}"
                ;;
        esac
    done
}

# countdown — Display a countdown timer
# Usage: countdown <seconds> <message>
countdown() {
    local seconds="${1:-${COUNTDOWN_DEFAULT}}"
    local msg="${2:-Continuing in}"

    if [[ "${NON_INTERACTIVE:-0}" == "1" ]]; then
        return 0
    fi

    local i
    for ((i = seconds; i > 0; i--)); do
        printf "\r%s %d seconds... " "${msg}" "${i}" >&2
        sleep 1
    done
    printf "\r%s\n" "$(printf '%-60s' '')" >&2
}

# missing_live_tools — commands the outer process needs and this live medium lacks
#
# "Any live ISO" means no assumption about what is on it. Everything is checked
# before the first destructive step: finding out about a missing mkfs.btrfs
# right after sfdisk leaves an empty disk.
missing_live_tools() {
    local -a need=(
        sfdisk blkid lsblk mount umount mountpoint findmnt chroot
        mkfs.vfat curl xz gpg md5sum awk sed split find xargs
        blockdev
        flock numfmt tput du unshare
    )   # the last line is what installpkg runs
    case "${FILESYSTEM:-btrfs}" in
        btrfs) need+=(mkfs.btrfs btrfs) ;;
        ext4)  need+=(mkfs.ext4) ;;
        xfs)   need+=(mkfs.xfs fsfreeze) ;;
    esac
    if [[ "${SWAP_TYPE:-}" == "partition" ]]; then need+=(mkswap swapon); fi
    if [[ "${LUKS_ENABLED:-no}" == "yes" ]]; then need+=(cryptsetup); fi

    local tool
    for tool in "${need[@]}"; do
        command -v "${tool}" &>/dev/null || printf '%s\n' "${tool}"
    done
    # installpkg uses options only GNU tar has; busybox and bsdtar call themselves tar too
    [[ "$(tar --version 2>/dev/null)" == *"GNU tar"* ]] || echo "tar"
}

# is_efi — Check if booted in EFI mode
# EFI_SYSFS is overridable so the checks can be tested off a UEFI machine.
is_efi() {
    [[ -d "${EFI_SYSFS:-/sys/firmware/efi}" ]]
}

# is_efi_32bit — 64-bit CPU with 32-bit UEFI firmware (many Atom tablets and
# early Intel Macs). grub-install --target=x86_64-efi succeeds there and the
# machine then never boots, so it has to be refused up front (void#39).
# Kernels without fw_platform_size say nothing; that is not a "yes".
is_efi_32bit() {
    local size=""
    read -r size 2>/dev/null < "${EFI_SYSFS:-/sys/firmware/efi}/fw_platform_size" || true
    [[ "${size}" == "32" ]]
}

# is_secure_boot — does the firmware start signed boot loaders only?
#
# A live medium with a signed loader starts there; the GRUB of Slackware is not
# signed and would be refused after the whole installation (README_UEFI.TXT). The
# value follows four bytes of attributes. No such file: not known, so "no".
is_secure_boot() {
    local value
    value=$(od -An -tu1 -j4 -N1 \
        "${EFI_SYSFS:-/sys/firmware/efi}/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c" 2>/dev/null) || value=""
    [[ "${value//[[:space:]]/}" == "1" ]]
}

# is_root — Check if running as root
is_root() {
    [[ "$(id -u)" -eq 0 ]]
}

# slackware_mirror — Return the configured mirror, coerced to https://
# Packages are verified by GPG signature, so a rewritten download is caught
# either way; https keeps the list of what is being installed private and fails
# early on a captive portal. Non-http(s) schemes are rejected by validate_config
# (die in a $() subshell would not abort the parent, so this never dies).
slackware_mirror() {
    local m="${MIRROR_URL:-${DEFAULT_MIRROR}}"
    m="${m%/}"
    case "${m}" in
        https://*) printf '%s' "${m}" ;;
        http://*)
            ewarn "Mirror uses http:// - upgrading to https://"
            printf '%s' "https://${m#http://}" ;;
        *)
            ewarn "Mirror '${m}' is not http(s) - falling back to ${DEFAULT_MIRROR}"
            printf '%s' "${DEFAULT_MIRROR}" ;;
    esac
}

# is_supported_arch — Everything this installer puts on the disk (slackware64
# packages, grub x86_64-efi, the bundled gum binary) is x86_64. On any other CPU
# it would wipe the disk and die on the first chroot. NOT bypassable by --force.
is_supported_arch() {
    case "$(uname -m 2>/dev/null)" in
        x86_64|amd64) return 0 ;;
        *) return 1 ;;
    esac
}

# ensure_dns — Add fallback nameserver if DNS resolution fails
ensure_dns() {
    if ! ping -c 1 -W 3 slackware.com &>/dev/null && ! ping -c 1 -W 3 google.com &>/dev/null; then
        # Ping failed — check if it's a DNS issue (raw IP works?)
        if ping -c 1 -W 3 8.8.8.8 &>/dev/null; then
            ewarn "DNS resolution failed, adding fallback nameserver 8.8.8.8"
            if ! grep -q '8.8.8.8' /etc/resolv.conf 2>/dev/null; then
                echo "nameserver 8.8.8.8" >> /etc/resolv.conf
            fi
        fi
    fi
}

# has_network — Can we reach the outside?
# https first: some networks (and QEMU's user-mode one) drop ICMP, and https is
# what the installer needs anyway. A live medium may have no curl yet, hence the
# bare connection: refusing to start there would also prevent installing curl.
has_network() {
    curl -fsS -o /dev/null --max-time 10 "${DEFAULT_MIRROR}/" &>/dev/null || \
    ping -c 1 -W 3 slackware.com &>/dev/null || \
    ping -c 1 -W 3 google.com &>/dev/null || \
    timeout 10 bash -c 'exec 3<>"/dev/tcp/$1/443"' _ "${NETWORK_PROBE_HOST:-mirrors.slackware.com}" &>/dev/null
}

# on_terminal — Run with stderr on the screen while a phase sends it to the log
on_terminal() {
    if { true >&4; } 2>/dev/null; then "$@" 2>&4; else "$@"; fi
}

# _keep_skipped_log — What did not work goes to the disk together with the checkpoint
# Outside the chroot the record lies in /tmp of the live medium. After a power cut
# --resume does not repeat the phase, and nobody would hear of it.
_keep_skipped_log() {
    local kept="${MOUNTPOINT}/var/log/slackware-installer-skipped.log"
    if [[ "${DRY_RUN:-0}" == "1" ]]; then return 0; fi    # its target is thrown away
    [[ -s "${SKIPPED_LOG}" && "${CHECKPOINT_DIR}" == "$(_target_checkpoint_dir)" && "${SKIPPED_LOG}" != "${kept}" ]] || return 0
    mkdir -p "${kept%/*}" 2>/dev/null || true
    if { cat "${SKIPPED_LOG}" >> "${kept}"; } 2>/dev/null; then : > "${SKIPPED_LOG}"; fi
}

# checkpoint_set — Mark a phase as completed
# Optional 2nd arg is stored as the checkpoint file's content so a later
# resume can tell *what* was done, not just *that* it was done (e.g. which
# kernel type was built — see checkpoint_validate "kernel").
checkpoint_set() {
    local name="$1"
    local meta="${2:-}"
    mkdir -p "${CHECKPOINT_DIR}"
    # What the checkpoint stands for goes to the disk first. In void a checkpoint
    # survived a power cut and 1174 files of its phase were empty.
    _keep_skipped_log
    sync -f "${CHECKPOINT_DIR}" 2>/dev/null || sync
    if [[ -n "${meta}" ]]; then
        printf '%s\n' "${meta}" > "${CHECKPOINT_DIR}/${name}"
    else
        touch "${CHECKPOINT_DIR}/${name}"
    fi
    einfo "Checkpoint set: ${name}"
}

# checkpoint_reached — Check if a phase is already completed
checkpoint_reached() {
    local name="$1"
    [[ -f "${CHECKPOINT_DIR}/${name}" ]]
}

# completed_checkpoints — list for a dialog, with literal \n between the lines
completed_checkpoints() {
    local name
    for name in "${CHECKPOINTS[@]}"; do
        if checkpoint_reached "${name}"; then printf '%s' "  - ${name}\\n"; fi
    done
}

# _target_checkpoint_dir — the checkpoints on the disk being installed
_target_checkpoint_dir() {
    printf '%s' "${MOUNTPOINT}${CHECKPOINT_DIR_SUFFIX}"
}

# checkpoint_forget — Drop one checkpoint everywhere it is kept
#
# There can be two copies: the working one and the one on the target disk.
# Removing only the first let the phase come back as "done" on the next
# --resume, with nothing behind it (void#36, gentoo#12).
checkpoint_forget() {
    local name="$1"
    rm -f "${CHECKPOINT_DIR}/${name}" "$(_target_checkpoint_dir)/${name}"
}

# checkpoint_clear — Remove all checkpoints, on the target disk as well
checkpoint_clear() {
    rm -rf "${CHECKPOINT_DIR}" "$(_target_checkpoint_dir)"
    # Notes of the attempt that is given up; they would turn up in the next summary
    rm -f "${SKIPPED_LOG}"
    einfo "All checkpoints cleared"
}

# checkpoint_validate — Check if a checkpoint's artifact actually exists
# Returns 0 if checkpoint is valid, 1 if it should be re-run
checkpoint_validate() {
    local name="$1"
    case "${name}" in
        preflight)
            return 1 ;;  # always re-run (fast)
        disks)
            [[ -b "${ROOT_PARTITION:-}" ]] && mountpoint -q "${MOUNTPOINT}" 2>/dev/null ;;
        pkg_index|pkg_download|pkg_verify)
            # Only good until the packages are installed. If that has not
            # finished, run them again: they pick up what is already there, and
            # a signature checked before the crash says nothing about the file now.
            checkpoint_reached "pkg_install" && checkpoint_validate "pkg_install" ;;
        pkg_install)
            [[ -d "${MOUNTPOINT}/var/lib/pkgtools/packages" && -x "${MOUNTPOINT}/bin/bash" ]] ;;
        chroot)
            [[ -f "$(_target_checkpoint_dir)/finalize" ]] ;;
        *)
            return 0 ;;  # trust checkpoint for the rest
    esac
}

# checkpoint_migrate_to_target — Move checkpoints from /tmp to target disk
# Called after mounting filesystems so checkpoints survive a reboot.
#
# The working set REPLACES what is on the disk instead of being merged into it:
# on --resume it is a copy of the disk's set minus whatever failed validation,
# and a merge would bring exactly those entries back.
checkpoint_migrate_to_target() {
    local target_dir
    target_dir="$(_target_checkpoint_dir)"
    [[ "${CHECKPOINT_DIR}" == "${target_dir}" ]] && return 0
    rm -rf "${target_dir}"
    ( umask 077; mkdir -p "${target_dir}" )
    chmod 700 "${MOUNTPOINT}${TARGET_STATE_DIR}" 2>/dev/null || true
    if [[ -d "${CHECKPOINT_DIR}" ]]; then
        cp -a "${CHECKPOINT_DIR}/." "${target_dir}/" || \
            ewarn "Could not copy checkpoints to the target disk"
    fi
    rm -rf "${CHECKPOINT_DIR}"
    CHECKPOINT_DIR="${target_dir}"
    export CHECKPOINT_DIR
    # --resume looks for this directory without replaying a journal. xfs keeps there what
    # sync has written, for up to half a minute; freezing it puts everything in its place.
    # Only a mounted target: fsfreeze takes any directory and freezes what it lies on, in
    # a dry run the disk of the running system. Ctrl+C must not come in between.
    if [[ "${FILESYSTEM:-}" == "xfs" && "${DRY_RUN:-0}" != "1" ]] && mountpoint -q "${MOUNTPOINT}" 2>/dev/null; then
        ( trap '' INT TERM HUP; if fsfreeze -f "${MOUNTPOINT}" 2>/dev/null; then fsfreeze -u "${MOUNTPOINT}"; fi ) || \
            die "Cannot thaw ${MOUNTPOINT}: fsfreeze -u ${MOUNTPOINT}"
    fi
}

# partition_to_disk — Strip partition suffix to get disk device
# /dev/sda2 -> /dev/sda, /dev/nvme0n1p3 -> /dev/nvme0n1, /dev/mmcblk0p1 -> /dev/mmcblk0
partition_to_disk() {
    local part="$1"
    if [[ "${part}" =~ ^(/dev/(nvme[0-9]+n|mmcblk|loop|nbd)[0-9]+)p[0-9]+$ ]]; then
        echo "${BASH_REMATCH[1]}"
    elif [[ "${part}" =~ ^(/dev/[a-z]+)[0-9]+$ ]]; then
        echo "${BASH_REMATCH[1]}"
    else
        echo "${part}"
    fi
}

# partition_path — Device path of partition number $2 on disk $1
partition_path() {
    if [[ "$1" =~ [0-9]$ ]]; then echo "$1p$2"; else echo "$1$2"; fi
}

# luks_backing_device — The partition under an open mapping (empty if not open)
luks_backing_device() {
    # status exits non-zero for a closed mapping; "not open" is an answer here
    { cryptsetup status "$1" 2>/dev/null || true; } | sed -n 's/^[[:space:]]*device:[[:space:]]*//p' | head -1
}

# on_luks_container <path> — does this path lie inside OUR container?
on_luks_container() {
    local source name="${LUKS_NAME:-cryptroot}"
    source=$(findmnt -nro SOURCE -T "$1" 2>/dev/null | head -1) || return 1
    same_device "${source%%\[*}" "/dev/mapper/${name}" && \
        same_device "$(luks_backing_device "${name}")" "${LUKS_PARTITION:-}"
}

# same_device — do two paths name the same device?
same_device() {
    [[ -n "$1" && -n "$2" && "$(readlink -f "$1" 2>/dev/null)" == "$(readlink -f "$2" 2>/dev/null)" ]]
}

# swap_is_active — is this partition or file in use as swap right now?
# /proc/swaps lists resolved paths, hence readlink.
swap_is_active() {
    local real
    real=$(readlink -f "$1" 2>/dev/null) || real="$1"
    awk -v dev="${real}" 'NR > 1 && $1 == dev { found = 1 } END { exit !found }' \
        "${PROC_SWAPS:-/proc/swaps}" 2>/dev/null
}

# generate_password_hash — Create SHA-512 password hash
generate_password_hash() {
    local password="$1"
    openssl passwd -6 -stdin <<< "${password}" 2>/dev/null || \
    mkpasswd -m sha-512 --stdin <<< "${password}" 2>/dev/null || \
    { eerror "Cannot generate password hash: neither openssl nor mkpasswd available"; return 1; }
}

# is_dm_name — a device-mapper name that is safe in a path and on a command line
is_dm_name() {
    [[ "$1" =~ ^[A-Za-z0-9_][A-Za-z0-9_-]*$ ]]
}
