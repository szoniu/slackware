#!/usr/bin/env bash
# tui/preset_load.sh — Optional preset loading screen
source "${LIB_DIR}/protection.sh"

# _forget_preset — "Start fresh" after a preset was loaded and then given up
# Its values would stay, and some have no screen of their own (PACKAGE_SET, LUKS_VARIANT).
# What the hardware detection found is not from the preset.
_forget_preset() {
    local name
    if [[ "${_PRESET_LOADED:-0}" != "1" ]]; then return 0; fi
    for name in "${CONFIG_VARS[@]}"; do
        if ! _in_list "${name}" "${PRESET_HW_VARS[@]}"; then unset "${name}"; fi
    done
    _PRESET_LOADED=0
    einfo "The settings of the preset are forgotten"
}

screen_preset_load() {
    # Consent from an earlier visit must not skip a configuration started fresh
    unset _PRESET_SKIP_TO_USER

    local choice
    choice=$(dialog_menu "Load Preset" \
        "skip"   "Start fresh configuration" \
        "file"   "Load preset from file" \
        "browse" "Browse example presets") || return "${TUI_BACK}"

    case "${choice}" in
        skip)
            _forget_preset
            return "${TUI_NEXT}"
            ;;
        file)
            local default_preset=""
            local latest
            latest=$(ls -t "${SCRIPT_DIR}/presets/"custom-*.conf /root/slackware-preset*.conf 2>/dev/null | head -1) || true
            [[ -n "${latest}" ]] && default_preset="${latest}"
            : "${default_preset:=${SCRIPT_DIR}/presets/custom.conf}"

            local file
            file=$(dialog_inputbox "Preset File" \
                "Enter the path to your preset file:" \
                "${default_preset}") || return "${TUI_BACK}"

            if [[ ! -f "${file}" ]]; then
                dialog_msgbox "Error" "File not found: ${file}"
                return "${TUI_BACK}"
            fi

            _forget_preset
            _PRESET_LOADED=1
            if ! preset_import "${file}"; then
                dialog_msgbox "Error" "The preset could not be read - see ${LOG_FILE}.\n\nNothing was loaded from it."
                return "${TUI_BACK}"
            fi

            local skip_rc=0
            dialog_yesno "Preset Loaded" \
                "Preset loaded from: ${file}\n\nSkip to password setup + summary?\n\nChoose 'No' to review all settings." \
                || skip_rc=$?
            if [[ ${skip_rc} -eq 0 ]]; then
                # Skip configuration screens, jump to user_config (passwords)
                # hw_detect (index 2) will run next, then we jump past config screens
                _PRESET_SKIP_TO_USER=1
                export _PRESET_SKIP_TO_USER
            fi
            return "${TUI_NEXT}"
            ;;
        browse)
            local -a presets=()
            local f
            for f in "${SCRIPT_DIR}/presets/"*.conf; do
                [[ -f "${f}" ]] || continue
                presets+=("${f}" "$(basename "${f}")")
            done

            if [[ ${#presets[@]} -eq 0 ]]; then
                dialog_msgbox "No Presets" "No example presets found in ${SCRIPT_DIR}/presets/"
                return "${TUI_BACK}"
            fi

            local selected
            selected=$(dialog_menu "Select Preset" "${presets[@]}") || return "${TUI_BACK}"

            _forget_preset
            _PRESET_LOADED=1
            if ! preset_import "${selected}"; then
                dialog_msgbox "Error" "The preset could not be read - see ${LOG_FILE}.\n\nNothing was loaded from it."
                return "${TUI_BACK}"
            fi

            local skip_rc=0
            dialog_yesno "Preset Loaded" \
                "Preset loaded: $(basename "${selected}")\n\nSkip to password setup + summary?\n\nChoose 'No' to review all settings." \
                || skip_rc=$?
            if [[ ${skip_rc} -eq 0 ]]; then
                _PRESET_SKIP_TO_USER=1
                export _PRESET_SKIP_TO_USER
            fi
            return "${TUI_NEXT}"
            ;;
    esac
}
