#!/usr/bin/env bash
# tests/test_desktop.sh — logowanie graficzne, klawiatura, kolor
#
# Pliki wyjściowe mają treść z pakietów -current z 28.12.2026.
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs
DRY_RUN=0

# _system — każde wywołanie to nowy katalog
_system() {
    R=$(mktemp -d "${T:?}/sys.XXXXXX"); export SYS_ROOT="${R}"
    mkdir -p "${R}"/{etc/{rc.d,polkit-1/rules.d},var/lib/sddm,usr/bin,usr/lib64,usr/share/{wayland-sessions,xkeyboard-config-2/rules,sddm/themes/breeze}} \
        "${R}/usr/share/plasma/shells/org.kde.plasma.desktop/contents/updates"
    touch "${R}"/etc/rc.d/rc.4 "${R}"/usr/bin/{sddm,X,startplasma-wayland} "${R}/usr/lib64/libgallium-26.3.3.so" \
        "${R}/usr/share/wayland-sessions/plasma.desktop"
    printf '# Default runlevel. (Do not set to 0 or 6)\nid:3:initdefault:\n\nsi:S:sysinit:/etc/rc.d/rc.S\nx1:4:respawn:/etc/rc.d/rc.4\n' > "${R}/etc/inittab"
    printf '! model\n  uk  X\n! layout\n  us  A\n  pl  P\n  gb  G\n  de  D\n  ru  R\n  gr  Gr\n  ee  E\n  et  Etiopia\n  la  Laos\n  latam  L\n  jp  J\n  br  B\n! variant\n  sk  us: X\n' \
        > "${R}/usr/share/xkeyboard-config-2/rules/base.lst"
    : > "${SKIPPED_LOG}"
}
_domyslny() { awk -F: '$3 == "initdefault" { print $2 }' "${R}/etc/inittab" | paste -sd' ' -; }

echo "=== Komplet: logowanie graficzne ==="
_system; KEYMAP=pl; desktop_install >/dev/null 2>&1
assert_eq "bez uwag" "" "$(cat "${SKIPPED_LOG}")"
assert_eq "poziom 4, dokładnie jeden wpis" "4" "$(_domyslny)"
assert_eq "pierwsze logowanie idzie do Plasmy na Waylandzie, nie na X11" "/usr/share/wayland-sessions/plasma.desktop" \
    "$(sed -n '/^\[Last\]/,$ s/^Session=//p' "${R}/var/lib/sddm/state.conf")"
assert_eq "reszta inittab bez zmian" "x1:4:respawn:/etc/rc.d/rc.4" "$(tail -1 "${R}/etc/inittab")"
desktop_install >/dev/null 2>&1
assert_eq "drugi przebieg niczego nie psuje" "4 " "$(_domyslny) $(cat "${SKIPPED_LOG}")"

echo "=== Nie ma na czym narysować ekranu logowania: konsola zamiast czarnego ekranu ==="
for f in etc/rc.d/rc.4 usr/bin/sddm usr/bin/X usr/bin/startplasma-wayland usr/share/wayland-sessions/plasma.desktop usr/lib64/libgallium-26.3.3.so; do
    _system; rm "${R:?}/${f}"; _desktop_login >/dev/null 2>&1
    assert_eq "bez ${f}: poziom 3" "3" "$(_domyslny)"
    assert_contains "…i ślad w podsumowaniu" "/${f%-26*}" "$(cut -f2 "${SKIPPED_LOG}")"
done
# void#38: karta, której instalator nie zna, nie może zmieniać wyniku
for gpu in unknown "" nvidia; do
    _system; ( GPU_VENDOR="${gpu}"; desktop_install ) >/dev/null 2>&1
    assert_eq "karta '${gpu}': to samo logowanie graficzne" "4 " "$(_domyslny) $(cat "${SKIPPED_LOG}")"
done
_system; echo "si:S:sysinit:/etc/rc.d/rc.S" > "${R}/etc/inittab"; _desktop_login >/dev/null 2>&1
assert_contains "inittab bez poziomu domyślnego: ślad" "inittab" "$(cut -f2 "${SKIPPED_LOG}")"

echo "=== Klawiatura ==="
_xorg()   { sed -n "s/.*Option \"Xkb$1\" \"\(.*\)\"/\1/p" "${R}/etc/X11/xorg.conf.d/95-keyboard-layout.conf"; }
_plasma() { sed -n "s/^$1=//p" "${R}/etc/xdg/kxkbrc"; }
_klaw()   { _system; ( KEYMAP="$1"; _desktop_keyboard ) >/dev/null 2>&1; echo "$(_xorg Layout)|$(_xorg Variant)|$(_xorg Options)"; }
assert_eq "polska" "pl||" "$(_klaw pl)"
assert_eq "brytyjska ma w XKB inną nazwę" "gb||" "$(_klaw uk)"
assert_eq "niemiecka z wariantem" "de|nodeadkeys|" "$(_klaw de-latin1-nodeadkeys)"
assert_eq "dopisek po cyfrze" "pl||" "$(_klaw pl2)"
assert_eq "estońska, nie etiopska" "ee||" "$(_klaw et)"
assert_eq "latynoamerykańska, nie laotańska" "latam||" "$(_klaw la-latin1)"
assert_eq "dvorak to wariant" "us|dvorak|" "$(_klaw dvorak)"
assert_eq "rosyjska: najpierw US, bo inaczej nie da się wpisać nazwy konta" "us,ru||terminate:ctrl_alt_bksp,grp:alt_shift_toggle" "$(_klaw ru)"
_klaw ru >/dev/null; _system; KEYMAP=ru; _desktop_keyboard >/dev/null 2>&1
assert_eq "Plasma dostaje to samo co ekran logowania" "$(_xorg Layout) $(_plasma Options)" "$(_plasma LayoutList) grp:alt_shift_toggle"
_system; KEYMAP=nie-ma; _desktop_keyboard >/dev/null 2>&1
assert_contains "mapa bez odpowiednika: ślad w podsumowaniu" "nie-ma" "$(cut -f2 "${SKIPPED_LOG}")"
assert_eq "…i żadnych plików, zostaje US" "" "$(find "${R}/etc/X11" "${R}/etc/xdg" -type f 2>/dev/null)"
_system; KEYMAP=sk; _desktop_keyboard >/dev/null 2>&1
assert_contains "nazwa z innej części listy to nie układ" "'sk'" "$(cut -f2 "${SKIPPED_LOG}")"
_system; rm -r "${R}/usr/share/xkeyboard-config-2"; KEYMAP=pl; rc=0; ( _desktop_keyboard ) >/dev/null 2>&1 || rc=$?
assert_eq "brak listy układów nie przerywa instalacji" "0" "${rc}"
# Każda pozycja z ekranu kreatora musi mieć odpowiednik; układy z listy XKB 2.49
_system; printf '! layout\n  %s x\n' us gb de fr es it pl br ru jp > "${R}/usr/share/xkeyboard-config-2/rules/base.lst"
mapy=$(sed -n '/menu_current_first "${KEYMAP/,/"custom"/p' "${TUI_DIR}/locale_config.sh" | sed -n 's/^ *"\([a-z0-9-]*\)" .*/\1/p' | grep -v custom)
assert_eq "kreator ma dziesięć map" "10" "$(wc -w <<< "${mapy}")"
for m in ${mapy}; do ( KEYMAP="${m}"; _desktop_keyboard ) >/dev/null 2>&1; done
assert_eq "…i wszystkie mają układ graficzny" "" "$(cat "${SKIPPED_LOG}")"

echo "=== Kolor ==="
_system; _desktop_color >/dev/null 2>&1
assert_eq "ten sam kolor w obu zapisach" "${DESKTOP_COLOR,,}" "$(printf '#%02x%02x%02x' ${DESKTOP_COLOR_RGB//,/ })"
assert_eq "SDDM" "type=color color=#4682B4" "$(grep '=' "${R}/usr/share/sddm/themes/breeze/theme.conf.user" | paste -sd' ' -)"
assert_contains "blokada" "[Greeter][Wallpaper][org.kde.color][General]
Color=70,130,180" "$(cat "${R}/etc/xdg/kscreenlockerrc")"
js="${R}/usr/share/plasma/shells/org.kde.plasma.desktop/contents/updates/slackware_installer_color.js"
assert_contains "pulpit: skrypt ma kolor" 'writeConfig("Color", "70,130,180")' "$(cat "${js}")"
assert_eq "nic w katalogach domowych" "" "$(find "${R}/home" "${R}/etc/skel" 2>/dev/null)"
if command -v node >/dev/null; then
    # _pulpit <wtyczka> <obraz> — co skrypt robi z jednym pulpitem
    _pulpit() { node -e '
        const [plik, wtyczka, obraz] = process.argv.slice(1);
        const cfg = { "Wallpaper/org.kde.image/General": obraz ? { Image: obraz } : {} };
        const d = { wallpaperPlugin: wtyczka, currentConfigGroup: [],
            readConfig(k, v) { const g = cfg[this.currentConfigGroup.join("/")] || {}; return k in g ? g[k] : v; },
            writeConfig(k, v) { (cfg[this.currentConfigGroup.join("/")] ||= {})[k] = v; } };
        new Function("desktops", require("fs").readFileSync(plik, "utf8"))(() => [d]);
        console.log(d.wallpaperPlugin, (cfg["Wallpaper/org.kde.color/General"] || {}).Color || "-");' "${js}" "$1" "$2"; }
    assert_eq "świeże konto dostaje kolor" "org.kde.color 70,130,180" "$(_pulpit org.kde.image "")"
    assert_eq "wybrany obraz zostaje" "org.kde.image -" "$(_pulpit org.kde.image file:///home/jan/kot.jpg)"
    assert_eq "inna wtyczka zostaje" "org.kde.slideshow -" "$(_pulpit org.kde.slideshow "")"
fi
echo "=== Uprawnienia ==="
_system; _desktop_admin >/dev/null 2>&1
assert_eq "okna administratora: hasło użytkownika z wheel, a polkitd może to przeczytać" 'unix-group:wheel rw-r--r--' \
    "$(grep -o 'unix-group:[a-z]*' "${R}/etc/polkit-1/rules.d/49-wheel.rules") $(file_mode "${R}/etc/polkit-1/rules.d/49-wheel.rules")"
_system; rm -r "${R}/etc/polkit-1"; _desktop_admin >/dev/null 2>&1
assert_contains "bez polkit: ślad" "polkit" "$(cut -f2 "${SKIPPED_LOG}")"

_system; rm -r "${R}/usr/share/plasma"; _desktop_color >/dev/null 2>&1
assert_contains "Plasma gdzie indziej: ślad" "wallpaper" "$(cut -f2 "${SKIPPED_LOG}")"

finish
