#!/usr/bin/env bash
# tui/user_config.sh — Root password, user creation, groups for Slackware
source "${LIB_DIR}/protection.sh"

screen_user_config() {
    # Typed here, read by the installed system. Unlike the passphrase of the disk,
    # which GRUB always reads as US, these follow the keyboard chosen a moment ago.
    local keyboard="Typed on the keyboard of this live medium. The installed\nsystem will use '${KEYMAP:-us}': if that is a different one, take\ncharacters that sit on the same keys on both."

    # Root password
    local root_pass1 root_pass2
    while true; do
        root_pass1=$(dialog_passwordbox "Root Password" \
            "Enter root password:\n\n${keyboard}") || return "${TUI_BACK}"

        if [[ -z "${root_pass1}" ]]; then
            dialog_msgbox "Error" "Password cannot be empty."
            continue
        fi

        root_pass2=$(dialog_passwordbox "Root Password" \
            "Confirm root password:") || return "${TUI_BACK}"

        if [[ "${root_pass1}" != "${root_pass2}" ]]; then
            dialog_msgbox "Error" "Passwords do not match. Try again."
            continue
        fi

        break
    done

    ROOT_PASSWORD_HASH=$(generate_password_hash "${root_pass1}")

    # Regular user
    local username
    username=$(dialog_inputbox "Username" \
        "Enter username for the regular user:" \
        "${USERNAME:-user}") || return "${TUI_BACK}"

    USERNAME="${username}"
    export USERNAME

    # Full name (GECOS) — optional. Without it SDDM greets you by login name.
    local fullname
    while true; do
        fullname=$(dialog_inputbox "Full Name" \
            "Full name of ${USERNAME} (optional, shown on the login screen):" \
            "${USER_FULLNAME:-}") || return "${TUI_BACK}"
        [[ "${fullname}" != *:* ]] && break
        dialog_msgbox "Error" "The full name cannot contain a colon (:)."
    done
    USER_FULLNAME="${fullname}"
    export USER_FULLNAME

    # User password
    local user_pass1 user_pass2
    while true; do
        user_pass1=$(dialog_passwordbox "User Password" \
            "Enter password for ${USERNAME}:\n\n${keyboard}") || return "${TUI_BACK}"

        if [[ -z "${user_pass1}" ]]; then
            dialog_msgbox "Error" "Password cannot be empty."
            continue
        fi

        user_pass2=$(dialog_passwordbox "User Password" \
            "Confirm password for ${USERNAME}:") || return "${TUI_BACK}"

        if [[ "${user_pass1}" != "${user_pass2}" ]]; then
            dialog_msgbox "Error" "Passwords do not match. Try again."
            continue
        fi

        break
    done

    USER_PASSWORD_HASH=$(generate_password_hash "${user_pass1}")

    USER_GROUPS="${USER_GROUPS:-${DEFAULT_USER_GROUPS}}"
    local groups
    groups=$(dialog_inputbox "User Groups" \
        "Additional groups for ${USERNAME}:" \
        "${USER_GROUPS}") || return "${TUI_BACK}"
    USER_GROUPS="${groups}"
    export USER_GROUPS

    einfo "User: ${USERNAME}, Groups: ${USER_GROUPS}"
    return "${TUI_NEXT}"
}
