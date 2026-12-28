#!/usr/bin/env bash
# tui/disk_select.sh — Target disk selection
#
# The first version uses the whole disk. Dual-boot, shrinking and manual
# partitioning are left out on purpose (docs/projekt.md, "Poza zakresem").
source "${LIB_DIR}/protection.sh"

screen_disk_select() {
    local -a disk_items=()
    local entry
    for entry in "${AVAILABLE_DISKS[@]}"; do
        local name size model tran
        IFS='|' read -r name size model tran <<< "${entry}"
        disk_items+=("/dev/${name}" "${size} ${model} (${tran})")
    done

    if [[ ${#disk_items[@]} -eq 0 ]]; then
        dialog_msgbox "No Disks" "No suitable disks found. Cannot continue."
        return "${TUI_ABORT}"
    fi

    local selected
    selected=$(dialog_menu "Select Target Disk (WHOLE disk will be used)" "${disk_items[@]}") \
        || return "${TUI_BACK}"

    _confirm_disk_erase "${selected}" || return "${TUI_BACK}"

    TARGET_DISK="${selected}"
    PARTITION_SCHEME="auto"
    # Left over from another disk or an earlier config
    ESP_PARTITION="" ROOT_PARTITION="" SWAP_PARTITION="" LUKS_PARTITION=""
    export TARGET_DISK PARTITION_SCHEME ESP_PARTITION ROOT_PARTITION SWAP_PARTITION LUKS_PARTITION

    einfo "Disk: ${TARGET_DISK} (whole disk)"
    return "${TUI_NEXT}"
}

# _confirm_disk_erase — Returns 0 only when the user agreed to lose the contents
#
# A disk with anything on it takes typing ERASE; Enter is enough only for an
# empty one.
_confirm_disk_erase() {
    local disk="$1" contents
    contents=$(disk_contents "${disk}") || contents="${disk}: could not be examined, assume it holds data"

    if [[ -z "${contents}" ]]; then
        dialog_yesno "Confirm Disk" \
            "${disk} looks empty.\n\nUse the whole disk for Slackware?" || return 1
        return 0
    fi

    dialog_msgbox "WARNING: The Disk Is Not Empty" \
        "!!! DANGER !!!\n\n\
Installing on ${disk} will PERMANENTLY DESTROY:\n\n\
  ${contents//$'\n'/\\n  }\n\n\
Type ERASE in the next dialog to confirm." || return 1

    local answer
    answer=$(dialog_inputbox "Confirm Destruction" \
        "Type ERASE to wipe ${disk} and everything on it:" "") || return 1

    if [[ "${answer}" != "ERASE" ]]; then
        dialog_msgbox "Cancelled" "Nothing was changed. You typed: '${answer}'"
        return 1
    fi
    return 0
}
