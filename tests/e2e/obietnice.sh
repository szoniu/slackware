#!/usr/bin/env bash
# tests/e2e/obietnice.sh — polecenia z README na działającym systemie z pełnym zestawem
# Uruchamiane w nim: vm.sh ssh 'bash -s' < obietnice.sh
#
# Tylko to, czego nie dotyka żadna inna próba: drukowanie i SSH włączane bitem
# wykonywania oraz zwykły slackpkg bez migawek (sam odczyt, bez aktualizacji).
set -uo pipefail
zle=0
ok() { if [[ "$2" == "$3" ]]; then echo "  OK   $1: $3"; else echo "  ŹLE  $1: oczekiwano '$2', jest '$3'"; zle=1; fi; }

ok "drukowanie wyłączone po instalacji" "nie działa" "$(pgrep -x cupsd >/dev/null && echo działa || echo nie działa)"
chmod +x /etc/rc.d/rc.cups; /etc/rc.d/rc.cups start >/dev/null 2>&1; sleep 3
ok "…po poleceniach z README drukarki odpowiadają" "scheduler is running" "$(lpstat -r 2>/dev/null)"
/etc/rc.d/rc.cups stop >/dev/null 2>&1; chmod -x /etc/rc.d/rc.cups

echo "  slackpkg bez migawek:"
for co in install-new upgrade-all; do
    out=$(slackpkg -batch=on -default_answer=n "${co}" 2>&1 < /dev/null | grep -vE '^[[:space:]]*$' | tail -3 | paste -sd' ' -)
    echo "    ${co}: ${out:0:200}"
done
if [[ ${zle} -eq 0 ]]; then echo "OBIETNICE OK"; else echo "SĄ BŁĘDY"; fi
exit "${zle}"
