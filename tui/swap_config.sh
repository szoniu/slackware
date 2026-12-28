#!/usr/bin/env bash
# tui/swap_config.sh — Swap configuration: zram / partition / file / none
source "${LIB_DIR}/protection.sh"

screen_swap_config() {
    # A swap partition next to an encrypted root would hold memory pages in the
    # clear, and btrfs cannot snapshot a subvolume with an active swap file —
    # so neither is offered where validate_config would reject it.
    local allow_partition=1 allow_file=1
    if [[ "${LUKS_ENABLED:-no}" == "yes" ]]; then allow_partition=0; fi
    if [[ "${ENABLE_SNAPSHOTS:-no}" == "yes" ]]; then allow_file=0; fi

    local current="${SWAP_TYPE:-zram}"
    if [[ "${current}" == "partition" && ${allow_partition} -eq 0 ]] || \
       [[ "${current}" == "file" && ${allow_file} -eq 0 ]]; then
        current="zram"
    fi
    local on_zram="off" on_partition="off" on_file="off" on_none="off"
    case "${current}" in
        zram)      on_zram="on" ;;
        partition)  on_partition="on" ;;
        file)       on_file="on" ;;
        none)       on_none="on" ;;
    esac

    local -a items=("zram" "zram — compressed swap in RAM (recommended)" "${on_zram}")
    if [[ ${allow_partition} -eq 1 ]]; then
        items+=("partition" "Swap partition — needed for hibernation" "${on_partition}")
    fi
    if [[ ${allow_file} -eq 1 ]]; then
        items+=("file" "Swap file on the root filesystem" "${on_file}")
    fi
    items+=("none" "No swap — not recommended for low-RAM systems" "${on_none}")

    local choice
    choice=$(dialog_radiolist "Swap Configuration" "${items[@]}") \
        || return "${TUI_BACK}"

    if [[ -z "${choice}" ]]; then
        return "${TUI_BACK}"
    fi

    SWAP_TYPE="${choice}"
    export SWAP_TYPE

    case "${SWAP_TYPE}" in
        zram)
            SWAP_SIZE_MIB=""  # zram auto-sizes
            ;;
        partition)
            local size
            size=$(dialog_inputbox "Swap Partition Size" \
                "Enter swap partition size in MiB:" \
                "${SWAP_SIZE_MIB:-${SWAP_DEFAULT_SIZE_MIB}}") || return "${TUI_BACK}"
            SWAP_SIZE_MIB="${size}"
            ;;
        file)
            local size
            size=$(dialog_inputbox "Swap File Size" \
                "Enter swap file size in MiB:" \
                "${SWAP_SIZE_MIB:-${SWAP_DEFAULT_SIZE_MIB}}") || return "${TUI_BACK}"
            SWAP_SIZE_MIB="${size}"
            ;;
        none)
            SWAP_SIZE_MIB=""
            ;;
    esac

    export SWAP_SIZE_MIB

    einfo "Swap: ${SWAP_TYPE} (${SWAP_SIZE_MIB:-auto})"
    return "${TUI_NEXT}"
}
