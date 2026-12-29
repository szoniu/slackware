#!/usr/bin/env bash
# desktop.sh — Graphical login and the defaults of KDE Plasma
#
# Slackware brings nearly all of it: rc.4 starts SDDM, /etc/xdg/autostart starts
# PipeWire and the polkit agent, rc.bluetooth is on. Missing is what its own
# installer never asks about: the runlevel, the keyboard outside the console and
# the wallpaper. All of it goes into system-wide defaults, never into a home
# directory: accounts made later get the same, and what a user chooses wins.
source "${LIB_DIR}/protection.sh"

# SteelBlue, the desktop of the first releases: "xsetroot -solid SteelBlue" in
# xinitrc.fvwm of Slackware 1.1.2 (slackware#9)
readonly DESKTOP_COLOR="#4682B4"
readonly DESKTOP_COLOR_RGB="70,130,180"    # the same, as KDE writes it

# desktop_install — Phase
# _desktop_no_hibernation — Not offered, because nothing would wake up from it
#
# With swap on the disk Plasma shows "Hibernate" and may choose it by itself when the
# battery runs out. The kernel is not told where to resume from, so the computer would
# save its memory, switch off and then start afresh, with the unsaved work gone. An
# owner who sets that up (resume= and dracut) removes the file.
_desktop_no_hibernation() {
    local dir="${SYS_ROOT:-}/etc/elogind/sleep.conf.d"
    mkdir -p "${dir}"
    printf '%s\n' "# Written by the Slackware installer: no resume= is set up, so a hibernated" \
        "# system would start afresh. Remove this file after setting it up." \
        "[Sleep]" AllowHibernation=no AllowSuspendThenHibernate=no AllowHybridSleep=no > "${dir}/10-no-hibernation.conf"
}

desktop_install() {
    _desktop_keyboard
    _desktop_color
    _desktop_admin
    _desktop_no_hibernation
    _desktop_login
}

# _xkb_for_keymap <console map> — "layout variant" of the same keyboard in XKB
#
# "-" is no variant. A "~" at the end: only the nearest one, some keys differ.
# Mostly the layout is the name up to the first digit or separator, and what follows
# is a character set (de-latin1, ru-cp1251, mk-utf). Listed are the others, among
# them those that would silently become something else: XKB calls Ethiopia "et" and
# Laos "la", and its "cz", "sk" and "hu" have y and z the other way round.
_xkb_for_keymap() {
    local base rest
    case "$1" in
        uk)                 echo "gb -" ;;
        us-acentos)         echo "us intl" ;;
        dvorak|ANSI-dvorak) echo "us dvorak" ;;
        colemak)            echo "us colemak" ;;
        jp106)              echo "jp -" ;;
        azerty)             echo "fr -" ;;
        fr-bepo)            echo "fr bepo" ;;
        fr-bepo-latin9)     echo "fr bepo_latin9" ;;
        br-abnt*|br-latin1-abnt2) echo "br -" ;;
        cf)                 echo "ca -" ;;
        bg-cp*|bg_pho-*)    echo "bg phonetic" ;;
        bg_bds-*)           echo "bg -" ;;
        il-phonetic)        echo "il phonetic" ;;
        lv-tilde)           echo "lv tilde" ;;
        ro_std)             echo "ro std" ;;
        cz-qwerty)          echo "cz qwerty" ;;
        cz-lat2*|cz-cp1250) echo "cz qwerty ~" ;;
        sk-qwerty|sk-prog-qwerty) echo "sk qwerty ~" ;;
        hu101)              echo "hu qwerty" ;;
        et)                 echo "ee -" ;;
        et-nodeadkeys)      echo "ee nodeadkeys" ;;
        la-*)               echo "latam -" ;;
        sv-*|se-*)          echo "se -" ;;
        sr-*)               echo "rs -" ;;
        slovene)            echo "si -" ;;
        croat)              echo "hr -" ;;
        trf*|tr_f*)         echo "tr f" ;;
        trq|tr_q*|tralt)    echo "tr -" ;;
        fr_CH*)             echo "ch fr" ;;
        de_CH*|sg|sg-*)     echo "ch -" ;;
        *-nodeadkeys)       echo "${1%%[-_.0-9]*} nodeadkeys" ;;
        *)
            base="${1%%[-_.0-9]*}"
            rest="${1#"${base}"}"
            if [[ "${rest,,}" =~ ^([-_.]?((latin|lat|cp)?[0-9]+|utf(-?8)?))*$ ]]; then echo "${base} -"; else echo "${base} - ~"; fi ;;
    esac
}

# _desktop_keyboard — the console keyboard also on the login screen and in Plasma
#
# rc.keymap only reaches the console. Without this a password with "z" on a German
# keyboard is right there and wrong in SDDM.
_desktop_keyboard() {
    local root="${SYS_ROOT:-}" map="${KEYMAP:-us}" layout variant near options="" list
    IFS=' ' read -r layout variant near <<< "$(_xkb_for_keymap "${map}")"
    variant="${variant#-}"

    list=$(cat "${root}"/usr/share/{X11/xkb,xkeyboard-config-2}/rules/base.lst 2>/dev/null) || true
    if ! awk -v layout="${layout}" '/^!/ { on = ($2 == "layout"); next } on && $1 == layout { ok = 1 } END { exit !ok }' <<< "${list}"; then
        record_problem "No graphical keyboard layout for the console map '${map}' - login screen and desktop use the US layout"
        return 0
    fi
    if [[ -n "${near}" ]]; then
        record_problem "The console map '${map}' has no exact match for the login screen and the desktop: '${layout}${variant:+ ${variant}}' is the nearest, some keys differ"
    fi
    case "${layout}" in
        # A user name and most passwords cannot be typed on these: US first, both
        # Alt+Shift to switch
        ru|ua|by|bg|gr|il|mk|rs|ge|am|kz|kg|tj)
            layout="us,${layout}"
            variant="${variant:+,${variant}}"
            options="grp:alt_shift_toggle" ;;
    esac

    # SDDM draws on an X server. The later of two matching sections wins, option by
    # option, and /usr/share/X11/xorg.conf.d has its own up to 91.
    mkdir -p "${root}/etc/X11/xorg.conf.d" "${root}/etc/xdg"
    {
        echo "# Written by the Slackware installer: keyboard of the login screen and of X11 sessions"
        echo 'Section "InputClass"'
        echo '    Identifier "keyboard layout"'
        echo '    MatchIsKeyboard "on"'
        echo "    Option \"XkbLayout\" \"${layout}\""
        echo "    Option \"XkbVariant\" \"${variant}\""
        if [[ -n "${options}" ]]; then echo "    Option \"XkbOptions\" \"terminate:ctrl_alt_bksp,${options}\""; fi
        echo 'EndSection'
    } > "${root}/etc/X11/xorg.conf.d/95-keyboard-layout.conf"

    # Plasma on Wayland does not ask the X server. This is only the default: System
    # Settings writes ~/.config/kxkbrc, which comes first.
    {
        echo "[Layout]"
        echo "Use=true"
        echo "LayoutList=${layout}"
        echo "VariantList=${variant}"
        if [[ -n "${options}" ]]; then printf 'ResetOldOptions=true\nOptions=%s\n' "${options}"; fi
    } > "${root}/etc/xdg/kxkbrc"
    einfo "Graphical keyboard: ${layout}${variant:+ (${variant})}"
}

# _desktop_color — one plain colour behind the login screen, the lock screen and
# the desktop of an account that has not chosen anything yet
_desktop_color() {
    local root="${SYS_ROOT:-}" theme shell
    theme="${root}/usr/share/sddm/themes/breeze"
    shell="${root}/usr/share/plasma/shells/org.kde.plasma.desktop/contents/updates"
    if [[ ! -d "${theme}" || ! -d "${shell}" ]]; then
        record_problem "Plasma is not where it is expected - the desktop keeps its own wallpaper"
        return 0
    fi

    mkdir -p "${root}/etc/xdg"
    # The name SDDM reads on top of theme.conf; System Settings writes the same file
    printf '[General]\ntype=color\ncolor=%s\n' "${DESKTOP_COLOR}" > "${theme}/theme.conf.user"
    printf '[Greeter]\nWallpaperPlugin=org.kde.color\n\n[Greeter][Wallpaper][org.kde.color][General]\nColor=%s\n' \
        "${DESKTOP_COLOR_RGB}" > "${root}/etc/xdg/kscreenlockerrc"

    # The default wallpaper is in the theme packages, where an upgrade would bring it
    # back. Plasma runs each script in this directory once per account.
    sed "s/@COLOR@/${DESKTOP_COLOR_RGB}/" "${DATA_DIR}/system/plasma-color.js" > "${shell}/slackware_installer_color.js"
    einfo "Desktop colour: ${DESKTOP_COLOR}"
}

# _desktop_admin — the password sudo takes is also the one Plasma asks for
#
# Slackware's 50-default.rules makes root the only administrator. The first user has
# sudo with a password of their own and would be asked for the other one in every
# window that needs rights. The first rule with an answer counts, in order of names.
_desktop_admin() {
    local dir="${SYS_ROOT:-}/etc/polkit-1/rules.d"
    # Exists already with an owner of its own; polkitd has to be able to read it
    if [[ ! -d "${dir}" ]]; then
        record_problem "polkit is not installed - windows that need administrator rights will not open"
        return 0
    fi
    cat > "${dir}/49-wheel.rules" <<'RULES'
// Written by the Slackware installer: members of wheel have sudo, so windows
// asking for administrator rights take their password as well
polkit.addAdminRule(function(action, subject) {
    return ["unix-group:wheel"];
});
RULES
    chmod 644 "${dir}/49-wheel.rules"
}

# _desktop_login — start to SDDM instead of the console, if it can draw anything
#
# In void a graphics card the installer did not know got no driver, and the machine
# came up with a black screen instead of a login (void#38). Here the packages do not
# depend on the card, so what counts is whether they are there: without one of these
# the system starts to the console, where it can be repaired.
_desktop_login() {
    local root="${SYS_ROOT:-}" file missing=""
    for file in etc/rc.d/rc.4 usr/bin/sddm usr/bin/X usr/bin/startplasma-wayland \
                usr/share/wayland-sessions/plasma.desktop var/lib/sddm "usr/lib64/libgallium-*.so"; do
        if ! compgen -G "${root}/${file}" >/dev/null; then missing+=" /${file}"; fi
    done
    if [[ -n "${missing}" ]]; then
        record_problem "The system starts to the console, the graphical login lacks:${missing}"
        return 0
    fi
    sed -i 's/^id:[0-9]:initdefault:/id:4:initdefault:/' "${root}/etc/inittab"
    if ! grep '^id:4:initdefault:' "${root}/etc/inittab" >/dev/null; then
        record_problem "/etc/inittab has no default runlevel - the system starts to the console"
        return 0
    fi
    # SDDM lists the X11 sessions first, so the first login would be Plasma on X11.
    # What it preselects is the last session used; from then on it writes this itself.
    printf '[Last]\nSession=/usr/share/wayland-sessions/plasma.desktop\n' > "${root}/var/lib/sddm/state.conf"
    einfo "Graphical login: SDDM, runlevel 4"
}
