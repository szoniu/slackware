#!/usr/bin/env bash
# tui/swap_config.sh — Swap configuration: zram / partition / file / none
source "${LIB_DIR}/protection.sh"

screen_swap_config() {
    # A swap partition next to an encrypted root would hold memory pages in the
    # clear, so it is not offered where validate_config would reject it.
    local allow_partition=1
    if [[ "${LUKS_ENABLED:-no}" == "yes" ]]; then allow_partition=0; fi

    local current="${SWAP_TYPE:-zram}"
    if [[ "${current}" == "partition" && ${allow_partition} -eq 0 ]]; then current="zram"; fi
    local on_zram="off" on_partition="off" on_file="off" on_none="off"
    case "${current}" in
        zram)      on_zram="on" ;;
        partition)  on_partition="on" ;;
        file)       on_file="on" ;;
        none)       on_none="on" ;;
    esac

    local -a items=("zram" "compressed, in memory; no hibernation (recommended)" "${on_zram}")
    if [[ ${allow_partition} -eq 1 ]]; then
        items+=("partition" "separate partition; hibernation possible" "${on_partition}")
    fi
    items+=("file" "on the root filesystem; hibernation possible" "${on_file}")
    items+=("none" "not recommended for low-RAM systems" "${on_none}")

    local choice
    choice=$(dialog_radiolist "Swap Configuration" "${items[@]}") \
        || return "${TUI_BACK}"

    if [[ -z "${choice}" ]]; then
        return "${TUI_BACK}"
    fi

    SWAP_TYPE="${choice}"
    export SWAP_TYPE

    case "${SWAP_TYPE}" in
        partition|file)
            _screen_hibernation_prompt || return "${TUI_BACK}"
            _screen_swap_size || return "${TUI_BACK}"
            ;;
        *)
            SWAP_SIZE_MIB=""    # zram sizes itself
            HIBERNATION="no"    # and memory cannot be saved to memory
            export HIBERNATION
            ;;
    esac

    export SWAP_SIZE_MIB

    einfo "Swap: ${SWAP_TYPE} (${SWAP_SIZE_MIB:-auto}), hibernation: ${HIBERNATION}"
    return "${TUI_NEXT}"
}

# _screen_hibernation_prompt — Off unless somebody asks for it: it takes as much of the
# disk as the computer has memory, and nobody can try it on this very machine before.
_screen_hibernation_prompt() {
    local default="defaultno" answer=0 locked="The session is saved on this disk WITHOUT encryption, open\n\
files and passwords in memory included."
    if [[ "${HIBERNATION:-no}" == "yes" ]]; then default=""; fi
    if [[ "${LUKS_ENABLED:-no}" == "yes" ]]; then
        locked="The session is saved inside the encrypted partition, and the\n\
next start asks for the passphrase."
    fi
    # Esc goes back, as with snapshots and encryption
    dialog_yesno "Hibernation" \
        "Set the computer up for hibernation?\n\n\
The memory is saved to the swap area and the computer switches\n\
off completely. The next start brings the session back, also\n\
after days without power. Sleep works without it.\n\n\
${locked}\n\n\
It needs swap as large as the memory: $(( $(hibernation_swap_mib) / 1024 )) GiB of the disk." "${default}" || answer=$?
    if [[ ${answer} -gt 1 ]]; then return 1; fi
    if [[ ${answer} -eq 0 ]]; then HIBERNATION="yes"; else HIBERNATION="no"; fi
    export HIBERNATION
}

# _screen_swap_size — With hibernation the proposal is the memory of this computer,
# unless something larger is already set
_screen_swap_size() {
    local size="${SWAP_SIZE_MIB:-${SWAP_DEFAULT_SIZE_MIB}}" title="Swap File Size"
    if [[ "${SWAP_TYPE}" == "partition" ]]; then title="Swap Partition Size"; fi
    if [[ "${HIBERNATION}" == "yes" ]] && { [[ ! "${size}" =~ ^[1-9][0-9]{0,8}$ ]] || (( size < $(hibernation_swap_mib) )); }; then
        size=$(hibernation_swap_mib)
    fi
    while true; do
        size=$(dialog_inputbox "${title}" "Enter the size of the swap area in MiB:" "${size}") || return 1
        SWAP_SIZE_MIB="${size}"
        if [[ "${HIBERNATION}" != "yes" ]]; then return 0; fi
        if [[ -z "$(hibernation_problem)" ]]; then return 0; fi
        dialog_msgbox "Too Small for Hibernation" \
            "Hibernation needs at least $(memory_mib) MiB of swap, as much as this computer has memory. You entered: ${size}\n\nEnter another size, or go back and choose no hibernation." || return 1
        size=$(hibernation_swap_mib)
    done
}
