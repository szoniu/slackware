#!/usr/bin/env bash
# tests/e2e/fazy.sh — zasilanie odcięte w każdej fazie, --resume i porównanie z pakietami
#
# Przedtem: vm.sh setup i vm.sh drzewo.
#   fazy.sh wzorzec <dysk> [ZMIENNA=w...]          instalacja bez awarii i jej różnice względem pakietów
#   fazy.sh lancuch <dysk> <moment> [ZMIENNA=w...] JEDNA instalacja, prąd odcięty w każdej fazie po kolei;
#                                                  na końcu zimny start i te same różnice co we wzorcu
#   fazy.sh zgodnosc <plik>                        różnice działającego systemu względem pakietów
# Momenty: przed  zaraz po zapisaniu punktu kontrolnego poprzedniej fazy
#          w      w środku fazy (po czasie z CZAS_FAZY)
#          po     faza zrobiona, jej punkt jeszcze nie
# FAZY="initrd bootloader" zawęża łańcuch, CZAS_FAZY="pkg_install=300" zmienia moment "w".
#
# Prąd odcina hak instalatora w samej maszynie: sysrq "b" startuje ją od nowa bez
# zapisu tego, co jest w pamięci, z dokładnością, której polecenie z zewnątrz nie ma.
# Dysk maszyny nie gubi przy tym własnej pamięci podręcznej, prawdziwy mógłby.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VM_DIR="${VM_DIR:-${HOME}/vm/slackware}"
vm()   { bash "${HERE}/vm.sh" "$@"; }
inst() { bash "${HERE}/instalacja.sh" "$@"; }
die()  { echo "fazy.sh: $*" >&2; exit 1; }
mkdir -p "${VM_DIR}/log"

declare -A CZAS=( [preflight]=0.5 [disks]=1.5 [pkg_index]=0.3 [pkg_download]=2 [pkg_verify]=0.5 [pkg_install]=40
    [system_config]=0.5 [users]=0.2 [fstab]=0.2 [initrd]=6 [bootloader]=2 [swap]=0.3 [services]=0.05 [desktop]=0.05 [snapshots]=0.05 [finalize]=0.05 )
for _kv in ${CZAS_FAZY:-}; do CZAS["${_kv%%=*}"]="${_kv#*=}"; done
FAZY="${FAZY:-preflight disks pkg_index pkg_download pkg_verify pkg_install system_config users fstab swap initrd bootloader services desktop snapshots finalize}"

# gotowe_live — live ISO po starcie albo po odcięciu: klucz, instalator, hasło, konfiguracja
gotowe_live() {
    vm wpusc >/dev/null; vm wgraj >/dev/null
    vm ssh 'umask 077; cat > /root/.haslo' < "${VM_DIR}/haslo.tmp"
    vm ssh 'umask 077; cat > /root/k.conf' < "${VM_DIR}/konf.tmp"
}
# przygotuj <dysk> [ZMIENNA=w...]
przygotuj() {
    local dysk="$1"; shift
    ( umask 077; sed -n 's/^HASLO_LUKS="\(.*\)" .*/\1/p' "${HERE}/instalacja.sh" | tr -d '\n' > "${VM_DIR}/haslo.tmp"
      bash "${HERE}/konf.sh" "$@" > "${VM_DIR}/konf.tmp" )
    [[ -s "${VM_DIR}/haslo.tmp" ]] || die "nie znam hasła z instalacja.sh"
    printf '%s\n' "$@" | grep -E '^(LUKS_|SWAP_TYPE|HIBERNATION|PACKAGE_SET|FILESYSTEM)' > "${VM_DIR}/konf.txt" || true
    vm stop >/dev/null; rm -f "${VM_DIR}/${dysk}.qcow2" "${VM_DIR}/${dysk}.vars.fd"
    vm live "${dysk}"; gotowe_live
}

# uruchom_do <--install|--resume> — wynik: "prąd" albo "kod N"
uruchom_do() {
    local cicho=0 kod koniec=$(( SECONDS + ${LIMIT:-900} ))
    if [[ "$1" == --install ]]; then inst start --install --config /root/k.conf; else inst start --resume; fi
    while [[ ${SECONDS} -lt ${koniec} ]]; do
        sleep 1
        if kod=$(vm ssh "sed -n 's/^KOD //p' /root/wynik.log 2>/dev/null; echo jest"); then
            cicho=0
            if [[ "${kod}" != jest ]]; then echo "kod ${kod%%$'\n'*}"; return 0; fi
        else
            # Po starcie od nowa nie ma ani klucza, ani serwera SSH
            cicho=$(( cicho + 1 ))
            if [[ ${cicho} -ge 2 ]]; then echo "prąd"; return 0; fi
        fi
    done
    echo "limit czasu"
}
uuid_roota() { vm ssh 'P=/dev/sda2; [ -b $P ] || exit 0; if [ "$(blkid -s TYPE -o value $P)" = crypto_LUKS ]; then cryptsetup luksUUID $P; else blkid -s UUID -o value $P; fi' 2>/dev/null || true; }

# zgodnosc <plik> — pliki inne niż w pakietach i pliki z bazy, których nie ma
zgodnosc() {
    local s="${VM_DIR}/sumy-${DRZEWO:-drzewo}.tsv" t="${VM_DIR}/log/zgodnosc"
    [[ -s "${s}" ]] || python3 -I "${HERE}/pakiety.py" spis "${VM_DIR}/${DRZEWO:-drzewo}" "${s}"
    vm ssh 'command ls -1 /var/lib/pkgtools/packages' > "${t}.pakiety"
    python3 -I "${HERE}/pakiety.py" sciezki "${s}" "${t}.pakiety" > "${t}.sciezki"
    vm ssh 'cd / && tr "\n" "\0" | xargs -0 md5sum 2>/dev/null; true' < "${t}.sciezki" > "${t}.sumy"
    { python3 -I "${HERE}/pakiety.py" porownaj "${s}" "${t}.pakiety" "${t}.sumy"
      sed 's/^/pakiet /' "${t}.pakiety"
      # Wszystko, co nie należy do roota albo ma prawa specjalne: skrypty pakietów nadają to
      # po nazwach, a te na live ISO mają inne numery
      vm ssh 'find / /var/log -xdev ! -type l \( ! -uid 0 -o ! -gid 0 -o -perm /7000 \) -printf "wlasciciel %U:%G %m %p\n" 2>/dev/null' | \
          grep -vE ' /(home|root|tmp|run|proc|sys|dev|usr/doc|var/(tmp|cache|run|lib/(sddm|NetworkManager|AccountsService|colord|dbus)))(/|$)'
      vm ssh 'cd / && sed -s "1,/^FILE LIST:/d" var/lib/pkgtools/packages/* | grep -vE "^(\./|install/)|\.new$|/$" | LC_ALL=C sort -u | while IFS= read -r f; do [ -e "$f" ] || [ -L "$f" ] || echo "z-bazy-brak $f"; done'
      # lastlog zapisuje każde logowanie na konsoli
    } | grep -vx 'inny var/log/lastlog' | LC_ALL=C sort > "$1"
    echo "różnic względem pakietów: $(grep -cvE '^(pakiet|bez-plików|wlasciciel) ' "$1" || true), pustych: $(grep -c '^pusty ' "$1" || true), pakietów: $(wc -l < "${t}.pakiety")"
}

wzorzec() {
    local dysk="$1"; shift
    przygotuj "${dysk}" "$@"
    [[ "$(uruchom_do --install)" == "kod 0" ]] || die "instalacja bez awarii się nie udała"
    inst zimny "${dysk}" >/dev/null; inst sprawdz | tail -1
    zgodnosc "${VM_DIR}/log/${dysk}-wzorzec.txt"
    vm ssh 'grep -hE "Phase|Checkpoint set" /var/log/slackware-installer-outer.log /var/log/slackware-installer.log' > "${VM_DIR}/log/${dysk}-fazy.txt" || true
}

lancuch() {
    local dysk="$1" moment="$2" faza wynik uuid="" teraz jak pakietow gotowa=0
    shift 2
    [[ "${moment}" =~ ^(przed|w|po)$ ]] || die "moment: przed, w albo po"
    przygotuj "${dysk}" "$@"
    for faza in ${FAZY}; do
        vm ssh "bash /root/slackware/tests/e2e/w-gosciu.sh odetnij ${faza} ${moment} ${CZAS[${faza}]:?nieznana faza}"
        jak=--resume
        teraz=$(uuid_roota)
        # Najkrótsze fazy kończą się, zanim zegar z poprzedniej odetnie prąd
        if [[ -n "${uuid}" && "$(vm ssh "bash /root/slackware/tests/e2e/w-gosciu.sh punkt ${faza}")" == zapisany ]]; then
            printf '  %-14s %-5s pominięta: poprzednie odcięcie trafiło już za nią\n' "${faza}" "${moment}"; continue
        fi
        if [[ -z "${uuid}" ]]; then
            # Nic jeszcze nie wiadomo o dysku: --resume ma powiedzieć, że nie ma czego wznawiać
            wynik=$(uruchom_do --resume)
            if [[ "${wynik}" == "kod "* ]]; then
                vm ssh 'grep -E "^\[(ERR|FATAL|WARN)" /root/wynik.log | tail -1' | cut -c1-150 | sed 's/^/      --resume bez instalacji: /'
                [[ "$(uuid_roota)" == "${teraz}" ]] || die "${faza}: --resume bez instalacji zmienił dysk"
                jak=--install
            fi
        fi
        if [[ "${jak}" == --install || -n "${uuid}" ]]; then wynik=$(uruchom_do "${jak}"); fi
        if [[ "${wynik}" == "kod 0" && "${moment}" == w ]]; then
            # Koniec instalacji wyprzedził zegar: tej fazy w środku nie sprawdzono, i ma to być widać
            printf '  %-14s %-5s NIESPRAWDZONA: faza krótsza niż %s s, instalacja się skończyła\n' "${faza}" "${moment}" "${CZAS[${faza}]}"
            gotowa=1; break
        fi
        if [[ "${wynik}" != "prąd" ]]; then
            vm ssh 'tail -12 /root/wynik.log' | cut -c1-200
            die "${faza} (${moment}): zamiast odcięcia prądu: ${wynik}"
        fi
        gotowe_live
        teraz=$(uuid_roota)
        if [[ -n "${uuid}" && "${teraz}" != "${uuid}" ]]; then die "${faza} (${moment}): dysk sformatowany od nowa (${uuid} -> ${teraz:-nic})"; fi
        # Instalacją, której nie wolno już ruszyć, dysk jest od zapisania punktu disks:
        # przedtem konfiguracja mogła jeszcze nie dotrzeć na dysk i --resume zaczyna od nowa
        case "${faza}" in preflight|disks) ;; *) uuid="${teraz}" ;; esac
        pakietow=$(vm ssh 'bash /root/slackware/tests/e2e/w-gosciu.sh postep 2>/dev/null | tail -1' || true)
        printf '  %-14s %-5s %-9s dysk %s, w dzienniku %s pakietów\n' "${faza}" "${moment}" "${jak}" "${teraz:-pusty}" "${pakietow:-0}"
    done
    if [[ ${gotowa} -eq 0 ]]; then wynik=$(uruchom_do --resume); fi
    [[ "${wynik}" == "kod 0" ]] || { vm ssh 'tail -12 /root/wynik.log' | cut -c1-200; die "ostatnie --resume: ${wynik}"; }
    [[ "$(uuid_roota)" == "${uuid}" ]] || die "ostatnie --resume sformatowało dysk"
    inst zimny "${dysk}" | tail -1
    inst sprawdz > "${VM_DIR}/log/${dysk}-${moment}-start.txt" || { grep ŹLE "${VM_DIR}/log/${dysk}-${moment}-start.txt"; die "po zimnym starcie są błędy"; }
    tail -1 "${VM_DIR}/log/${dysk}-${moment}-start.txt"
    zgodnosc "${VM_DIR}/log/${dysk}-${moment}.txt"
    if [[ -n "${WZORZEC:-}" ]]; then
        diff "${VM_DIR}/log/${WZORZEC}-wzorzec.txt" "${VM_DIR}/log/${dysk}-${moment}.txt" || die "system po awariach różni się od instalacji bez nich (wyżej)"
        echo "ŁAŃCUCH OK: te same pliki co po instalacji bez awarii"
    fi
}

cmd="${1:-}"; [[ $# -eq 0 ]] || shift
case "${cmd}" in
    wzorzec|lancuch|zgodnosc) "${cmd}" "$@" ;;
    *) sed -n '2,18p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
