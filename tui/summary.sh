#!/usr/bin/env bash
# tui/summary.sh — Full summary + confirmation + countdown for Slackware
source "${LIB_DIR}/protection.sh"

screen_summary() {
    # Validate configuration before showing summary
    local validation_errors
    validation_errors=$(validate_config) || {
        dialog_msgbox "Configuration Errors" \
            "Fix these issues before proceeding:\n\n${validation_errors//$'\n'/\\n}"
        return "${TUI_BACK}"
    }

    # The gate in install.sh would stop this too, but only after the YES, and by
    # ending the installer instead of going back to the choice
    local missing=""
    if [[ "${DRY_RUN:-0}" != "1" && "${MODE:-}" != "configure" ]] && declare -F missing_phase_functions >/dev/null; then
        missing=$(missing_phase_functions)
    fi
    if [[ -n "${missing}" ]]; then
        dialog_msgbox "Not Available Yet" \
            "This installer cannot do everything that was selected:\n\n  ${missing//$'\n'/\\n  }\n\n\
Go back and leave it unselected."
        return "${TUI_BACK}"
    fi

    local summary=""
    summary+="=== Installation Summary ===\n\n"
    summary+="Target disk:  ${TARGET_DISK:-?} (whole disk)\n"
    summary+="Filesystem:   ${FILESYSTEM:-btrfs}\n"
    if [[ "${FILESYSTEM}" == "btrfs" ]]; then
        summary+="Subvolumes:   ${BTRFS_SUBVOLUMES:-none}\n"
        summary+="Snapshots:    ${ENABLE_SNAPSHOTS:-no}\n"
    fi
    if [[ "${LUKS_ENABLED:-no}" == "yes" ]]; then
        summary+="Encryption:   ${LUKS_VARIANT:-${LUKS_VARIANT_DEFAULT}} (passphrase at every boot, US keyboard)\n"
        if [[ "${LUKS_ALLOW_DISCARDS:-no}" == "yes" ]]; then
            summary+="              TRIM allowed - used-block map visible on the disk\n"
        else
            summary+="              TRIM off - weekly fstrim will not reach this disk\n"
        fi
    else
        summary+="Encryption:   NONE\n"
    fi
    summary+="Swap:         ${SWAP_TYPE:-zram}"
    [[ -n "${SWAP_SIZE_MIB:-}" ]] && summary+=" (${SWAP_SIZE_MIB} MiB)"
    summary+="\n"
    summary+="Hibernation:  ${HIBERNATION:-no}\n\n"
    summary+="Hostname:     ${HOSTNAME:-?}\n"
    summary+="Packages:     ${SLACKWARE_TREE}, ${PACKAGE_SET:-full} set\n"
    summary+="Server:       $(slackware_mirror)\n"
    summary+="Timezone:     ${TIMEZONE:-UTC}\n"
    summary+="Locale:       ${LOCALE:-en_US.UTF-8}\n"
    summary+="Keymap:       ${KEYMAP:-us}\n"
    summary+="User:         ${USERNAME:-?}${USER_FULLNAME:+ (${USER_FULLNAME})}\n\n"
    if [[ "${HYBRID_GPU:-no}" == "yes" ]]; then
        summary+="GPU:          ${IGPU_DEVICE_NAME:-?} + ${DGPU_DEVICE_NAME:-?}\n"
    else
        summary+="GPU:          ${GPU_DEVICE_NAME:-unknown}\n"
    fi
    if feature_wanted desktop; then
        summary+="Desktop:      KDE Plasma\n"
    else
        summary+="Desktop:      none, only a console\n"
    fi

    # Show summary
    dialog_msgbox "Installation Summary" "${summary}" || return "${TUI_BACK}"

    local contents
    contents=$(disk_contents "${TARGET_DISK}") || contents="(could not be examined)"
    dialog_msgbox "WARNING" \
        "!!! WARNING: DATA DESTRUCTION !!!\n\n\
The following disk will be COMPLETELY ERASED:\n\n\
  ${TARGET_DISK}\n\n\
${contents:+Now on it:\n  ${contents//$'\n'/\\n  }\n\n}\
This action CANNOT be undone.\n\n\
Type 'YES' in the next dialog to confirm." || return "${TUI_BACK}"

    local confirmation
    confirmation=$(dialog_inputbox "Confirm Installation" \
        "Type YES (all caps) to confirm and begin installation:" \
        "") || return "${TUI_BACK}"

    if [[ "${confirmation}" != "YES" ]]; then
        dialog_msgbox "Cancelled" "Installation cancelled. You typed: '${confirmation}'"
        return "${TUI_BACK}"
    fi

    # Countdown
    einfo "Installation starting in ${COUNTDOWN_DEFAULT} seconds..."
    # whiptail turns Ctrl+C off for as long as its window is open, and this is the
    # last chance to use it
    if [[ "${DIALOG_CMD}" != "gum" ]]; then
        local left
        printf '\033[H\033[2J' >/dev/tty
        for (( left = COUNTDOWN_DEFAULT; left > 0; left-- )); do
            printf '\r  Installation will begin in %2d seconds. Press Ctrl+C to abort. ' "${left}" >/dev/tty
            sleep 1
        done
        echo "" >/dev/tty
        return "${TUI_NEXT}"
    fi
    (
        local i
        for (( i = COUNTDOWN_DEFAULT; i > 0; i-- )); do
            echo "$(( (COUNTDOWN_DEFAULT - i) * 100 / COUNTDOWN_DEFAULT ))"
            sleep 1
        done
        echo "100"
    ) | dialog_gauge "Starting Installation" \
        "Installation will begin in ${COUNTDOWN_DEFAULT} seconds...\nPress Ctrl+C to abort."

    return "${TUI_NEXT}"
}
