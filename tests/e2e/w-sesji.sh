#!/bin/bash
# tests/e2e/w-sesji.sh <polecenie...> — w maszynie, jako root: polecenie jako jan w środowisku
# jego sesji graficznej. Środowisko jest z procesu pulpitu, czyli takie, jakie dał SDDM,
# a nie z logowania przez SSH. Proces nie należy jednak do sesji elogind, więc zgód polkit
# tak się nie sprawdza: do tego są kliknięcia w pulpit.sh.
p=$(pgrep -u jan -xo 'plasmashell|waybar') || { echo "nie ma sesji jana" >&2; exit 97; }
mapfile -d '' -t srodowisko < "/proc/${p}/environ"
exec setpriv --reuid "$(id -u jan)" --regid "$(id -g jan)" --init-groups env -i "${srodowisko[@]}" "$@"
