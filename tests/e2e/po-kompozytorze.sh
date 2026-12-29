#!/usr/bin/env bash
# tests/e2e/po-kompozytorze.sh <mango|niri> — kontrola sesji jana, uruchamiana w maszynie jako root
# Uruchamia: kompozytory.sh sesja
set -uo pipefail
zle=0
ok()  { if [[ "$2" == "$3" ]]; then echo "  OK   $1: $3"; else echo "  ŹLE  $1: oczekiwano '$2', jest '$3'"; zle=1; fi; }
tak() { local o="$1"; shift; if "$@" >/dev/null 2>&1; then echo "  OK   ${o}"; else echo "  ŹLE  ${o}"; zle=1; fi; }
w()   { /root/w-sesji.sh "$@" 2>/dev/null; }
s=$(loginctl list-sessions --no-legend | awk '$3 == "jan" && $4 == "seat0" { print $1 }' | head -1)
ok "sesja jana w elogind" "sddm wayland user yes" "$(for p in Service Type Class Active; do loginctl show-session "${s}" -p "${p}" --value 2>/dev/null; done | paste -sd' ' -)"
ok "kompozytor" "$1" "$(w printenv XDG_CURRENT_DESKTOP | cut -d: -f1 | tr '[:upper:]' '[:lower:]')"
ok "język z ustawień systemu" "pl_PL.UTF-8" "$(w printenv LANG)"
tak "magistrala D-Bus sesji odpowiada" w gdbus call --session --dest org.freedesktop.DBus --object-path / --method org.freedesktop.DBus.GetId
for p in "$1" waybar qs pipewire wireplumber pipewire-pulse; do
    ok "działa ${p}, jako jan" "jan" "$(ps -o user= -C "${p}" | sort -u | paste -sd' ' -)"
done
tak "jest wyjście dźwięku, nie zaślepka" bash -c '/root/w-sesji.sh wpctl inspect @DEFAULT_AUDIO_SINK@ | grep "alsa_output"'
echo "  udostępnianie ekranu, źródła według portalu: $(w gdbus call --session --dest org.freedesktop.portal.Desktop --object-path /org/freedesktop/portal/desktop \
    --method org.freedesktop.DBus.Properties.Get org.freedesktop.portal.ScreenCast AvailableSourceTypes || echo brak)"
ok "w katalogu domowym nic nie należy do roota" "" "$(find /home/jan ! -user jan | head -5 | paste -sd' ' -)"
tak "są pakiety z wizarda" compgen -G "/var/lib/pkgtools/packages/dotf-*"
ok "programy bez bibliotek" "" "$(for f in /var/lib/pkgtools/packages/dotf-*; do sed '1,/^FILE LIST:/d' "${f}" | grep -E '^usr/(bin|libexec)/.*[^/]$|^usr/lib64/[^/]*\.so' | while IFS= read -r p; do [[ -f "/${p}" ]] && ldd "/${p}" 2>&1 | grep 'not found'; done; done | sort -u | head -3 | paste -sd' ' -)"
echo; if [[ ${zle} -eq 0 ]]; then echo "SESJA $1 OK"; else echo "SĄ BŁĘDY"; fi
exit "${zle}"
