#!/usr/bin/env bash
# tests/e2e/po-zalogowaniu.sh — kontrola sesji graficznej jana, uruchamiana w maszynie jako root
# Uruchamia: pulpit.sh sesja
set -uo pipefail
zle=0
ok()  { if [[ "$2" == "$3" ]]; then echo "  OK   $1: $3"; else echo "  ŹLE  $1: oczekiwano '$2', jest '$3'"; zle=1; fi; }
tak() { local o="$1"; shift; if "$@" >/dev/null 2>&1; then echo "  OK   ${o}"; else echo "  ŹLE  ${o}"; zle=1; fi; }
w()   { /root/w-sesji.sh "$@" 2>/dev/null; }
zmienna() { w printenv "$1"; }

echo "== Sesja"
s=$(loginctl list-sessions --no-legend | awk '$3 == "jan" && $4 == "seat0" { print $1 }' | head -1)
ok "sesja jana w elogind" "sddm wayland user yes" "$(for p in Service Type Class Active; do loginctl show-session "${s}" -p "${p}" --value 2>/dev/null; done | paste -sd' ' -)"
ok "pulpit" "KDE wayland" "$(zmienna XDG_CURRENT_DESKTOP) $(zmienna XDG_SESSION_TYPE)"
ok "język z ustawień systemu" "pl_PL.UTF-8" "$(zmienna LANG)"
ok "katalog sesji" "/run/user/1000 jan 700" "$(zmienna XDG_RUNTIME_DIR) $(stat -c '%U %a' /run/user/1000)"
tak "magistrala D-Bus sesji odpowiada" w gdbus call --session --dest org.freedesktop.DBus --object-path / --method org.freedesktop.DBus.GetId
for p in kwin_wayland plasmashell polkit-kde-auth pipewire wireplumber pipewire-pulse Xwayland; do
    ok "działa ${p}, jako jan" "jan" "$(ps -o user= -C "${p:0:15}" | sort -u | paste -sd' ' -)"
done
echo "  grafika: $(w qdbus6 org.kde.KWin /KWin supportInformation | sed -n 's/^OpenGL renderer string: //p')"
echo "== Dźwięk"
w wpctl status | sed -n '/^Audio/,/Sources/p' | sed 's/^/  /'
tak "jest wyjście dźwięku, nie zaślepka" bash -c '/root/w-sesji.sh wpctl inspect @DEFAULT_AUDIO_SINK@ | grep "alsa_output"'
ok "programy PulseAudio grają przez PipeWire" "PipeWire" "$(w env LC_ALL=C pactl info | sed -n 's/^Server Name:.*on \(PipeWire\).*/\1/p')"
echo "== Klawiatura i kolor"
ok "układ w Plasmie" "pl" "$(w gdbus call --session --dest org.kde.keyboard --object-path /Layouts --method org.kde.KeyboardLayouts.getLayoutsList | sed "s/^(\[('\([^']*\)'.*/\1/")"
ok "kolor w ustawieniach konta, tło gładkie" "org.kde.color 70,130,180" "$(w cat /home/jan/.config/plasma-org.kde.plasma.desktop-appletsrc | sed -n 's/^wallpaperplugin=\(org.kde.color\)/\1/p; s/^Color=//p' | paste -sd' ' -)"
echo "== Porządek"
ok "w katalogu domowym nic nie należy do roota" "" "$(find /home/jan ! -user jan | head -5 | paste -sd' ' -)"
echo "  pamięć: $(free -m | awk 'NR==2 { print $3 " z " $2 " MiB" }')"
echo; if [[ ${zle} -eq 0 ]]; then echo "SESJA OK"; else echo "SĄ BŁĘDY"; fi
exit "${zle}"
