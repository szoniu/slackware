#!/usr/bin/env bash
# preset.sh — Export/import presets with hardware overlay
source "${LIB_DIR}/protection.sh"

# Hardware-specific variables that should be re-detected, not imported
readonly -a PRESET_HW_VARS=(
    GPU_VENDOR
    GPU_DEVICE_ID
    GPU_DEVICE_NAME
    HYBRID_GPU
    IGPU_VENDOR
    IGPU_DEVICE_NAME
    DGPU_VENDOR
    DGPU_DEVICE_NAME
    TARGET_DISK
    ESP_PARTITION
    ROOT_PARTITION
    SWAP_PARTITION
    LUKS_NAME
    LUKS_PARTITION
    WINDOWS_DETECTED
    LINUX_DETECTED
    DETECTED_OSES_SERIALIZED
)

# A preset is meant to be copied to other machines and shown to other people, so
# password hashes never go into it; the wizard asks for the passwords instead
# (gentoo#9). A preset written by hand may still carry them.
readonly -a PRESET_SECRET_VARS=(ROOT_PASSWORD_HASH USER_PASSWORD_HASH)

# _in_list — is $1 among the remaining arguments?
_in_list() {
    local needle="$1" item
    shift
    for item in "$@"; do
        if [[ "${item}" == "${needle}" ]]; then return 0; fi
    done
    return 1
}

# preset_export — Save configuration as a portable preset
preset_export() {
    local file="$1"
    local dir
    dir="$(dirname "${file}")"
    mkdir -p "${dir}" 2>/dev/null || { eerror "Cannot create ${dir}"; return 1; }

    # Owner only, all the same: it names the user and describes the machine.
    # chmod as well as umask: the file may exist already.
    ( umask 077; : >> "${file}" ) 2>/dev/null || { eerror "Cannot write ${file}"; return 1; }
    chmod 600 "${file}" 2>/dev/null || true

    {
        echo "#!/usr/bin/env bash"
        echo "# ${INSTALLER_NAME} preset"
        echo "# Exported: $(date -Iseconds)"
        echo "# Version: ${INSTALLER_VERSION}"
        echo "#"
        echo "# Passwords are not stored here - the installer asks for them."
        echo "# Hardware (disk, partitions, GPU) is detected again on import."
        echo ""

        local var
        for var in "${CONFIG_VARS[@]}"; do
            if _in_list "${var}" "${PRESET_HW_VARS[@]}" "${PRESET_SECRET_VARS[@]}"; then
                continue
            fi
            if [[ -n "${!var+x}" ]]; then
                echo "${var}=${!var@Q}"
            fi
        done
    } > "${file}" || { eerror "Cannot write ${file}"; return 1; }

    einfo "Preset exported to ${file}"
}

# preset_import — Load a preset and re-detect hardware
preset_import() {
    local file="$1"

    if [[ ! -f "${file}" ]]; then
        eerror "Preset file not found: ${file}"
        return 1
    fi

    # Save current hardware values
    local -A saved_hw=()
    local hw_var
    for hw_var in "${PRESET_HW_VARS[@]}"; do
        if [[ -n "${!hw_var+x}" ]]; then
            saved_hw["${hw_var}"]="${!hw_var}"
        fi
    done

    # All or nothing: an unreadable preset changes nothing
    config_load "${file}" || return 1

    # Detected hardware takes priority; a value the preset brought for hardware
    # nobody has detected yet is dropped, not trusted.
    for hw_var in "${PRESET_HW_VARS[@]}"; do
        if [[ -n "${saved_hw[${hw_var}]+x}" ]]; then
            printf -v "${hw_var}" '%s' "${saved_hw[${hw_var}]}"
            # Intentional indirect export of the variable *named* by ${hw_var}.
            # shellcheck disable=SC2163
            export "${hw_var}"
        else
            unset "${hw_var}"
        fi
    done

    einfo "Preset imported from ${file}"
    einfo "Hardware-specific values preserved from current detection"
}
