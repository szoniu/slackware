#!/usr/bin/env bash
# tui/filesystem_select.sh — Filesystem selection: ext4 / btrfs / XFS
source "${LIB_DIR}/protection.sh"

screen_filesystem_select() {
    local current="${FILESYSTEM:-btrfs}"
    local on_ext4="off" on_btrfs="off" on_xfs="off"
    case "${current}" in
        ext4)  on_ext4="on" ;;
        btrfs) on_btrfs="on" ;;
        xfs)   on_xfs="on" ;;
    esac

    local choice
    choice=$(dialog_radiolist "Root Filesystem" \
        "btrfs" "snapshots and rollback (recommended)" "${on_btrfs}" \
        "ext4"  "simple, no snapshots" "${on_ext4}" \
        "xfs"   "simple, no snapshots" "${on_xfs}") \
        || return "${TUI_BACK}"

    if [[ -z "${choice}" ]]; then
        return "${TUI_BACK}"
    fi

    FILESYSTEM="${choice}"
    export FILESYSTEM

    if [[ "${FILESYSTEM}" == "btrfs" ]]; then
        _screen_btrfs_layout || return "${TUI_BACK}"
    else
        # Not chosen, as opposed to chosen empty: coming back to btrfs later
        # must offer the default layout again.
        unset BTRFS_SUBVOLUMES
    fi

    _screen_snapshots_prompt || return "${TUI_BACK}"
    _screen_luks_prompt || return "${TUI_BACK}"

    einfo "Filesystem: ${FILESYSTEM}, LUKS: ${LUKS_ENABLED:-no}"
    return "${TUI_NEXT}"
}

# _describe_layout — "name -> mount point" lines, with literal \n for the dialog
_describe_layout() {
    local -a parts
    local i
    if [[ -z "$1" ]]; then
        printf '%s' "  (no subvolumes)\\n"
        return 0
    fi
    IFS=':' read -ra parts <<< "$1"
    for (( i = 0; i < ${#parts[@]}; i += 2 )); do
        printf '  %-12s-> %s\\n' "${parts[i]}" "${parts[i+1]:-?}"
    done
}

# _screen_btrfs_layout — Show the layout, let the user change it
#
# Starts from the layout that is already set. Resetting it to the default first
# lost a custom one from a preset on nothing but Enter (void#41).
_screen_btrfs_layout() {
    local layout="${BTRFS_SUBVOLUMES-${BTRFS_DEFAULT_SUBVOLUMES}}" problems

    while ! dialog_yesno "Btrfs Subvolumes" \
        "The following btrfs subvolumes will be created:\n\n$(_describe_layout "${layout}")\nUse this layout?"; do
        layout=$(dialog_inputbox "Custom Subvolumes" \
            "Enter subvolumes (format: name:mountpoint pairs, colon-separated):\n\
Example: @:/:@home:/home:@var-log:/var/log\n\n\
Leave empty to install without subvolumes (no snapshots)." \
            "${layout}") || return 1

        problems=$(_validate_subvolumes "${layout}")
        if [[ -n "${problems}" ]]; then
            dialog_msgbox "Layout Error" "${problems//$'\n'/\\n}"
            layout="${BTRFS_SUBVOLUMES-${BTRFS_DEFAULT_SUBVOLUMES}}"
        fi
    done

    BTRFS_SUBVOLUMES="${layout}"
    export BTRFS_SUBVOLUMES
}

# _screen_snapshots_prompt — Offer snapshots on btrfs layouts that allow them.
#
# Requires a @snapshots subvolume: inside @ every snapshot would contain the
# previous ones and a rollback could not work.
_screen_snapshots_prompt() {
    if [[ "${FILESYSTEM:-}" != "btrfs" ]]; then
        # Not an answer: back on btrfs the question starts with Yes again
        if [[ "${ENABLE_SNAPSHOTS:-yes}" != "no" ]]; then _SNAPSHOTS_NOT_ASKED=1; fi
        ENABLE_SNAPSHOTS="no"
        export ENABLE_SNAPSHOTS
        return 0
    fi

    if [[ ":${BTRFS_SUBVOLUMES:-}:" != *":@snapshots:/.snapshots:"* ]]; then
        if [[ "${ENABLE_SNAPSHOTS:-yes}" != "no" ]]; then _SNAPSHOTS_NOT_ASKED=1; fi
        ENABLE_SNAPSHOTS="no"
        export ENABLE_SNAPSHOTS
        einfo "No @snapshots subvolume in the layout - snapshots not offered"
        return 0
    fi

    # Keep what a preset said under the cursor
    local default=""
    if [[ "${ENABLE_SNAPSHOTS:-yes}" == "no" && "${_SNAPSHOTS_NOT_ASKED:-0}" != "1" ]]; then default="defaultno"; fi

    # Esc goes back, as with encryption below
    local answer=0
    dialog_yesno "Btrfs Snapshots" \
        "Set up snapshots of the system?\n\n\
  - 'slackpkg-snapshot' takes one before every upgrade\n\
  - it lands in the GRUB menu, kernel included\n\n\
Slackware -current replaces its only kernel on upgrade, so\n\
this is the way back when an upgrade goes wrong." "${default}" || answer=$?
    if [[ ${answer} -gt 1 ]]; then return 1; fi
    _SNAPSHOTS_NOT_ASKED=0
    if [[ ${answer} -eq 0 ]]; then
        ENABLE_SNAPSHOTS="yes"
    else
        ENABLE_SNAPSHOTS="no"
    fi
    export ENABLE_SNAPSHOTS

    return 0
}

# _screen_luks_prompt — Offer encryption of the root partition.
_screen_luks_prompt() {
    local default=""
    [[ "${LUKS_ENABLED:-yes}" == "no" ]] && default="defaultno"

    # Esc goes back instead of counting as "no": leaving the disk unencrypted has
    # to be an answer, not an accident.
    local answer=0
    dialog_yesno "Disk Encryption (LUKS)" \
        "Encrypt the root partition with LUKS?\n\n\
Everything except the EFI partition is encrypted. You type\n\
a passphrase at every boot, before the system starts.\n\n\
There is NO recovery if the passphrase is lost." "${default}" || answer=$?
    [[ ${answer} -gt 1 ]] && return 1

    if [[ ${answer} -eq 0 && "${DRY_RUN:-0}" != "1" ]] && ! command -v cryptsetup >/dev/null 2>&1; then
        # Look again afterwards: "skip this step" also ends with 0
        install_live_tools cryptsetup || true
        if ! command -v cryptsetup >/dev/null 2>&1; then
            dialog_msgbox "Encryption Not Available" \
                "This live medium has no 'cryptsetup', so the disk\n\
will NOT be encrypted.\n\n\
To encrypt it, install cryptsetup and come back to this screen." || return 1
            answer=1
        fi
    fi

    if [[ ${answer} -eq 0 ]]; then
        LUKS_ENABLED="yes"
        export LUKS_ENABLED

        # Esc here goes back; it does not take the "yes" back with it, or the
        # next pass would come up with the cursor on No.
        luks_prompt_passphrase || return 1

        _screen_luks_discards_prompt
    else
        LUKS_ENABLED="no"
        export LUKS_ENABLED
        _luks_discards_off
    fi

    return 0
}

# _luks_discards_off — Keep the discard setting from surviving a path where
# encryption ends up disabled. The variable is in CONFIG_VARS, so a preset or
# an earlier pass through this screen can carry a stale "yes" into a run with
# no container at all — which validate_config then rejects.
_luks_discards_off() {
    LUKS_ALLOW_DISCARDS="no"
    export LUKS_ALLOW_DISCARDS
    return 0
}

# _screen_luks_discards_prompt — TRIM on the encrypted root (void#25).
#
# dm-crypt does not pass discard through unless the mapping is opened with
# allow-discards, so on an encrypted install the weekly fstrim job trims
# nothing but the ESP. Turning it on is a real trade-off, not a detail:
# discard reveals which blocks are in use through the encryption layer, which
# is why cryptsetup and every distribution default to off. Hence an explicit
# question with the selection parked on No, plus a line in the summary.
_screen_luks_discards_prompt() {
    # A spinning disk has nothing to trim, and setup_periodic_trim() returns
    # before it even writes the cron job there — asking would offer a security
    # trade-off in exchange for nothing. Say so rather than presenting a choice
    # whose "yes" branch is inert.
    if declare -F _disk_is_rotational >/dev/null \
        && [[ -n "${TARGET_DISK:-}" ]] \
        && _disk_is_rotational "${TARGET_DISK}"; then
        LUKS_ALLOW_DISCARDS="no"
        export LUKS_ALLOW_DISCARDS
        einfo "${TARGET_DISK} is a rotational disk - TRIM does not apply, not asking"
        return 0
    fi

    # Parked on No unless a preset or an earlier pass already said yes
    local default="defaultno"
    if [[ "${LUKS_ALLOW_DISCARDS:-no}" == "yes" ]]; then default=""; fi

    if dialog_yesno "TRIM on the Encrypted Disk" \
        "Allow TRIM (discard) on the encrypted root?\n\n\
Without it the weekly TRIM job cannot reach anything on\n\
the encrypted disk - on an SSD that means write speed\n\
degrading over time and cells wearing out faster.\n\n\
With it, someone with access to the powered-off disk can\n\
see HOW MUCH space is used and roughly where, and can\n\
often tell the filesystem type - without the passphrase.\n\
The data itself stays encrypted either way.\n\n\
Say yes on a laptop SSD you care about keeping fast.\n\
Say no if the disk may end up in someone else's hands\n\
and even the used-block map matters." "${default}"; then
        LUKS_ALLOW_DISCARDS="yes"
        ewarn "TRIM enabled on the encrypted root - the used-block map is visible"
    else
        LUKS_ALLOW_DISCARDS="no"
    fi
    export LUKS_ALLOW_DISCARDS

    return 0
}
