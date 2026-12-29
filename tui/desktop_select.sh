#!/usr/bin/env bash
# tui/desktop_select.sh — Desktop sessions
source "${LIB_DIR}/protection.sh"

# screen_desktop_select — Plasma always, mango and niri on top of it
#
# Plasma is part of the distribution and stays as the fallback session when a
# source build fails. What a preset or an earlier pass has chosen is shown as
# chosen: walking through the screen with Enter must not change it (void#35).
#
# Nobody asked for a session yet: on when the installer can build it. One without
# code would only send the user into the gate after the last screen.
screen_desktop_select() {
    local selections
    selections=$(dialog_checklist "Sessions Next To KDE Plasma" \
        "mango" "tiling Wayland compositor ($(_session_note mango_build "built on this machine"))" \
            "$(_on_off "${ENABLE_MANGO:-$(_session_ready mango_build)}")" \
        "niri"  "scrollable tiling ($(_session_note niri_build "built on this machine, long build"))" \
            "$(_on_off "${ENABLE_NIRI:-$(_session_ready niri_build)}")") \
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

# _session_ready <build function> — yes or no: does this installer have the code?
_session_ready() { if declare -F "$1" >/dev/null; then echo "yes"; else echo "no"; fi; }
_session_note()  { if declare -F "$1" >/dev/null; then echo "$2"; else echo "NOT AVAILABLE YET"; fi; }

_on_off() {
    if [[ "$1" == "yes" ]]; then echo "on"; else echo "off"; fi
}
