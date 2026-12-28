#!/usr/bin/env bash
# tui/desktop_select.sh — Desktop sessions
source "${LIB_DIR}/protection.sh"

# screen_desktop_select — Plasma always, mango and niri on top of it
#
# Plasma is part of the distribution and stays as the fallback session when a
# source build fails. What a preset or an earlier pass has chosen is shown as
# chosen: walking through the screen with Enter must not change it (void#35).
screen_desktop_select() {
    local selections
    selections=$(dialog_checklist "Sessions Next To KDE Plasma" \
        "mango" "mango — tiling Wayland compositor (built on this machine)" \
            "$(_on_off "${ENABLE_MANGO:-yes}")" \
        "niri"  "niri — scrollable tiling (built on this machine, long build)" \
            "$(_on_off "${ENABLE_NIRI:-yes}")") \
        || return "${TUI_BACK}"

    # dialog and whiptail quote the tags, gum does not
    selections=" ${selections//\"/} "
    ENABLE_MANGO="no"
    ENABLE_NIRI="no"
    if [[ "${selections}" == *" mango "* ]]; then ENABLE_MANGO="yes"; fi
    if [[ "${selections}" == *" niri "* ]]; then ENABLE_NIRI="yes"; fi
    export ENABLE_MANGO ENABLE_NIRI

    einfo "Sessions: Plasma, mango=${ENABLE_MANGO}, niri=${ENABLE_NIRI}"
    return "${TUI_NEXT}"
}

_on_off() {
    if [[ "$1" == "yes" ]]; then echo "on"; else echo "off"; fi
}
