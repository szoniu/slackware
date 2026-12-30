#!/usr/bin/env bash
# tests/test_resume.sh — szukanie przerwanej instalacji i odczyt jej ustawień
#
# Zaślepione są polecenia (mount, lsblk, findmnt, blkid), nie funkcje instalatora.
# void miał w kodzie osobną gałąź dla testów, która omijała montowanie, więc
# usterka w samym montowaniu była dla nich niewidoczna (void#36).
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs constants logging utils resume config disk
DRY_RUN=0

# Udawane dyski: ${T}/dev/<partycja>/ to najwyższy poziom systemu plików, więc
# subwolumin @ leży w ${T}/dev/<partycja>/@.
DEV="${T}/dev"
PARTS=""
lsblk() { printf '%s' "${PARTS}"; }
findmnt() { [[ -n "${MOUNTED:-}" && "${*: -1}" == "${MOUNTED%%=*}" ]] && echo "${MOUNTED#*=}"; }
mount() {
    local opts="$2" src="${DEV}/${3##*/}"
    [[ "${opts}" == *ro* ]] || { echo "MONTOWANIE DO ZAPISU: $*" >> "${T}/mount.log"; return 1; }
    echo "$2 $3" >> "${T}/opcje.log"
    [[ "${opts}" == *subvol=@* ]] && src+="/@"
    [[ -d "${src}" ]] || return 32
    cp -a "${src}/." "$4/"
}
blockdev() { if [[ "$1" == --getro ]]; then echo 0; fi; }
umount() { [[ "$1" == "${T}"* ]] && find "$1" -mindepth 1 -delete; }
export TMPDIR="${T}"

# _part <nazwa> <fs> <katalog roota: "" albo /@> <konfiguracja 0/1>
_part() {
    local root="${DEV}/$1$3"
    PARTS+="/dev/$1 $2"$'\n'
    mkdir -p "${root}/etc" "${root}${CHECKPOINT_DIR_SUFFIX}"
    touch "${root}${CHECKPOINT_DIR_SUFFIX}"/{disks,pkg_install}
    if [[ "$4" == "1" ]]; then
        printf "TARGET_DISK='/dev/sda'\nHOSTNAME='z-dysku'\n" > "${root}${CONFIG_ON_TARGET}"
        chmod 644 "${root}${CONFIG_ON_TARGET}"
    fi
}
_reset() { rm -rf "${DEV}" "${T}/checkpoints" "${CONFIG_FILE}"; PARTS=""; MOUNTED=""; }
_resume() { local rc=0; try_resume_from_disk >/dev/null 2>&1 || rc=$?; echo "${rc}"; }
_cp() { command ls "${CHECKPOINT_DIR}" 2>/dev/null | paste -sd, -; }

echo "=== ext4 i xfs ==="
_reset; _part sda2 ext4 "" 1
rc=0; try_resume_from_disk >/dev/null 2>&1 || rc=$?
assert_eq "konfiguracja i punkty: kod 0" "0" "${rc}"
assert_eq "partycja" "/dev/sda2" "${RESUME_FOUND_PARTITION}"
assert_eq "punkty skopiowane" "disks,pkg_install" "$(_cp)"
assert_eq "konfiguracja tylko dla właściciela" "rw-------" "$(file_mode "${CONFIG_FILE}")"
config_load "${CONFIG_FILE}" 2>/dev/null
assert_eq "…i daje się wczytać" "z-dysku" "${HOSTNAME}"

_reset; _part sdb1 xfs "" 0
assert_eq "same punkty: kod 1" "1" "$(_resume)"
_reset
assert_eq "puste dyski: kod 2" "2" "$(_resume)"
_reset; _part sda1 swap "" 1
assert_eq "nieobsługiwany system plików pominięty" "2" "$(_resume)"
_reset; PARTS="/dev/sda1 ext4"$'\n'; mkdir -p "${DEV}/sda1"; _part sda2 ext4 "" 1
try_resume_from_disk >/dev/null 2>&1 || true
assert_eq "szuka dalej, gdy pierwsza partycja nic nie ma" "/dev/sda2" "${RESUME_FOUND_PARTITION}"

echo "=== btrfs: instalacja leży w @ (void#36) ==="
_reset; _part nvme0n1p2 btrfs /@ 1
assert_eq "instalacja w @ znaleziona, choć góra też się montuje" "0" "$(_resume)"
_reset; _part nvme0n1p2 btrfs "" 1
assert_eq "btrfs bez subwolumenów też" "0" "$(_resume)"
# Live ISO z pulpitem samo montuje dyski, i to od najwyższego poziomu.
_reset; _part sda2 btrfs /@ 1; MOUNTED="/dev/sda2=${DEV}/sda2"
assert_eq "góra btrfs już zamontowana przez live ISO" "0" "$(_resume)"

echo "=== Cudze systemy plików bez odtwarzania dziennika ==="
# Sam "ro" po nagłym wyłączeniu zapisuje na dysku: dziennik jest odtwarzany mimo to
_reset; PARTS="/dev/sda1 ext4"$'\n'"/dev/sda2 xfs"$'\n'"/dev/sda3 btrfs"$'\n'"/dev/sda4 btrfs"$'\n'
mkdir -p "${DEV}"/sda1/etc "${DEV}"/sda2/etc "${DEV}"/sda3/@/etc "${DEV}"/sda4/etc; : > "${T}/opcje.log"
assert_eq "cudze dyski: nic do wznowienia" "2" "$(_resume)"
assert_eq "…i żaden dziennik nie jest odtwarzany" \
    "ro,noload /dev/sda1|ro,norecovery /dev/sda2|ro,rescue=nologreplay,subvol=@ /dev/sda3|ro,rescue=nologreplay,subvol=@ /dev/sda4|ro,rescue=nologreplay /dev/sda4" "$(paste -sd'|' "${T}/opcje.log")"
_reset; _part sda1 ext4 "" 1; : > "${T}/opcje.log"; _resume >/dev/null
assert_eq "nasza przerwana: drugi raz, z dziennikiem, bo po awarii część danych jest tylko w nim" "ro,noload /dev/sda1|ro /dev/sda1" "$(paste -sd'|' "${T}/opcje.log")"
_reset; PARTS="/dev/sda1 ext4"$'\n'; mkdir -p "${DEV}/sda1${TARGET_STATE_DIR}"; : > "${T}/opcje.log"; _resume >/dev/null
assert_eq "nasz katalog bez punktów: mogą być tylko w dzienniku, więc jest odtwarzany" "ro,noload /dev/sda1|ro /dev/sda1" "$(paste -sd'|' "${T}/opcje.log")"
_reset; PARTS="/dev/sda1 ext4"$'\n'; mkdir -p "${DEV}/sda1/cudzy" "${DEV}/sda1${TARGET_STATE_DIR%/*}"; ln -s ../../cudzy "${DEV}/sda1${TARGET_STATE_DIR}"; : > "${T}/opcje.log"; _resume >/dev/null
assert_eq "…a dowiązanie o tej nazwie nie jest nasze" "ro,noload /dev/sda1" "$(paste -sd'|' "${T}/opcje.log")"
_reset; _part sda2 btrfs /@ 1; : > "${T}/opcje.log"; _resume >/dev/null
assert_eq "…tak samo w @" "ro,rescue=nologreplay,subvol=@ /dev/sda2|ro,subvol=@ /dev/sda2" "$(paste -sd'|' "${T}/opcje.log")"

echo "=== Skan niczego nie zmienia ==="
assert_false "żadnego montowania do zapisu" test -e "${T}/mount.log"
assert_eq "żadnych katalogów po skanie" "" "$(find "${T}" -maxdepth 1 -name 'slackware-resume.*')"
_reset; _part sda2 ext4 "" 0
mkdir -p "${CHECKPOINT_DIR}"; touch "${CHECKPOINT_DIR}/finalize"
try_resume_from_disk >/dev/null 2>&1 || true
assert_eq "stare punkty z /tmp nie mieszają się z tymi z dysku" "disks,pkg_install" "$(_cp)"

echo "=== Dane wznowienia tylko z katalogu roota ==="
_reset; _part sda2 ext4 "" 1
mv "${DEV}/sda2${TARGET_STATE_DIR}" "${DEV}/sda2/podlozone"
ln -s "../../podlozone" "${DEV}/sda2${TARGET_STATE_DIR}"
assert_eq "dowiązanie zamiast katalogu nie jest brane" "2" "$(_resume)"
for x in checkpoints config; do
    _reset; _part sda2 ext4 "" 1
    mv "${DEV}/sda2${TARGET_STATE_DIR}/${x}" "${DEV}/sda2/podlozone"
    ln -s "../../../podlozone" "${DEV}/sda2${TARGET_STATE_DIR}/${x}"
    assert_eq "…ani dowiązanie w środku (${x})" "2" "$(_resume)"
done

_reset; _part sda2 ext4 "" 1
echo cudze > "${T}/cudze"; ln -s "${T}/cudze" "${CONFIG_FILE}"
_resume >/dev/null
assert_eq "dowiązanie czekające pod nazwą konfiguracji jest zastąpione, nie użyte" "cudze" "$(cat "${T}/cudze")"

echo "=== Partycja, której nie dało się obejrzeć, nie jest pusta ==="
_nieobejrzana() { ( export SYSFS_ROOT="${T}/sys"; rm -rf "${T:?}/sys"; eval "$1"; rc=0; try_resume_from_disk >/dev/null 2>&1 || rc=$?; echo "${rc} [${RESUME_UNREADABLE}]" ); }
_reset; _part sda2 ext4 "" 1
assert_eq "coś trzyma podgląd: nie 'nic nie ma'" "3 [/dev/sda2]" "$(_nieobejrzana 'umount() { [[ "$1" == -l ]]; }')"
_reset; PARTS="/dev/sdb1 xfs"$'\n'
assert_eq "nie daje się zamontować: tak samo" "3 [/dev/sdb1]" "$(_nieobejrzana '')"
assert_eq "…ale dysk pod LVM ogląda się pod inną nazwą" "2 []" "$(_nieobejrzana 'mkdir -p "${T}/sys/class/block/sdb1/holders/dm-3"')"
_reset; PARTS="/dev/sdb1 xfs"$'\n'; _part sda2 ext4 "" 1
assert_eq "…a znaleziona gdzie indziej jest ważniejsza" "0 [/dev/sdb1]" "$(_nieobejrzana '')"

_reset; _part sda2 ext4 "" 1
out=$( ( unset -f blockdev; command() { if [[ "$1 $2" == "-v blockdev" ]]; then [[ -e "${T}/jest-blockdev" ]]; else builtin command "$@"; fi; }
      install_live_tools() { echo "dogrywa $1"; }; try_resume_from_disk 2>&1; echo dalej ) || true)
assert_contains "bez blockdev: próbuje go dograć" "dogrywa blockdev" "${out}"
assert_contains "…a gdy się nie da, mówi, czego brakuje, zamiast 'nic nie ma'" "has no blockdev (package util-linux)" "${out}"
assert_not_contains "…i nie idzie dalej" "dalej" "${out}"

echo "=== Zamknięte kontenery LUKS (void#44) ==="
# _luks <partycja> <hasło> [instalacja 0/1] — kontener; w środku ext4, z instalacją albo bez
_luks() {
    local otwarte="${PARTS}"
    PARTS=""; _part "mapper-$1" ext4 "" 1; PARTS="${otwarte}/dev/$1 crypto_LUKS"$'\n'
    [[ "${3:-1}" == "1" ]] || rm -rf "${DEV:?}/mapper-$1${TARGET_STATE_DIR}"
    HASLA[$1]="$2"
}
declare -A HASLA=()
# _skan <odpowiedzi na pytanie o hasło...> — kod, znaleziona partycja, nieotwarte, co zostało otwarte
_skan() {
    (
        printf '%s\n' "$@" > "${T}/odpowiedzi"; : > "${T}/pytania"; : > "${T}/otwarte"
        NON_INTERACTIVE="${BEZ_OBSLUGI:-0}" _LUKS_PASSPHRASE="${Z_WEJSCIA:-}"
        LUKS_NAME=slackware-test-brak    # nie cryptroot: tak nazywa się też prawdziwy dysk
        _luks_name_taken() { [[ "${ZAJETA:-}" == od-razu || ( "${ZAJETA:-}" == po-otwarciu && -s "${T}/pytania" ) ]]; }
        dialog_passwordbox() {
            local wpis; echo "$2" >> "${T}/pytania"
            wpis=$(head -1 "${T}/odpowiedzi"); sed -i 1d "${T}/odpowiedzi"
            [[ -n "${wpis}" ]] && echo "${wpis}"
        }
        cryptsetup() {
            local podane cel; podane=$(cat)
            case "$*" in
                *--test-passphrase*) cel="${*: -1}"; [[ "${podane}" == "${HASLA[${cel##*/}]}" ]] ;;
            esac
        }
        # Otwieranie wymaga prawdziwego urządzenia, więc zaślepione jest tylko ono
        luks_open_for_resume() {
            luks_ask_passphrase "${LUKS_PARTITION}" "$1" || return 1
            echo "${LUKS_PARTITION##*/}" > "${T}/otwarte"
        }
        luks_close() { : > "${T}/otwarte"; }
        lsblk() {
            local ostatni="${*: -1}"
            if [[ "$*" == *TYPE\ /dev/* && "$*" != *FSTYPE* ]]; then
                echo part; if [[ "${ostatni##*/}" == "${JUZ_OTWARTY:-}" ]]; then echo crypt; fi
            elif [[ "${ostatni}" == /dev/* ]]; then
                echo "${ostatni} crypto_LUKS"; echo "/dev/mapper-${ostatni##*/} ext4"
            else printf '%s' "${PARTS}"; fi
        }
        rc=0; try_resume_from_disk >/dev/null 2>&1 || rc=$?
        echo "${rc} [${RESUME_FOUND_PARTITION}] [${RESUME_LOCKED}] [$(cat "${T}/otwarte")]"
        echo "${_LUKS_PASSPHRASE}" > "${T}/w-pamieci"
    )
}
_pytan() { wc -l < "${T}/pytania" | tr -d ' '; }
_reset; _luks sda2 "dobre haslo"
assert_eq "dobre hasło: instalacja znaleziona, kontener zostaje otwarty" "0 [/dev/mapper-sda2] [] [sda2]" "$(_skan "dobre haslo")"
assert_eq "dwie pomyłki, potem dobre" "0 [/dev/mapper-sda2] [] [sda2]" "$(_skan zle1 zle2 "dobre haslo")"
assert_eq "trzy pomyłki: kod 3, nie 'nic nie ma'" "3 [] [/dev/sda2] []" "$(_skan zle1 zle2 zle3 "dobre haslo")"
assert_eq "Cancel: kod 3" "3 [] [/dev/sda2] []" "$(_skan "")"
assert_eq "hasło ze standardowego wejścia: bez pytań" "0 [/dev/mapper-sda2] [] [sda2] 0" "$(Z_WEJSCIA="dobre haslo" BEZ_OBSLUGI=1 _skan "") $(_pytan)"
assert_eq "bez obsługi i bez hasła: kod 3, bez pytań" "3 [] [/dev/sda2] [] 0" "$(BEZ_OBSLUGI=1 _skan "dobre haslo") $(_pytan)"
_reset; _luks sda2 "cudze haslo" 0; _luks sdb2 "dobre haslo"
assert_eq "dwa kontenery: cudzy zamknięty z powrotem, szuka dalej" "0 [/dev/mapper-sdb2] [] [sdb2]" "$(_skan "cudze haslo" zle1 "dobre haslo")"
assert_eq "cudzy pominięty: szuka dalej" "0 [/dev/mapper-sdb2] [/dev/sda2] [sdb2]" "$(_skan "" "dobre haslo")"
_reset; _luks sda2 "cudze haslo" 0
assert_eq "otwarty, ale bez instalacji: kod 2 i zamknięty" "2 [] [] []" "$(_skan "cudze haslo")"
assert_eq "nazwa zajęta przez inny kontener: stop, a nie 'złe hasło'" " 0" "$(ZAJETA=od-razu _skan "cudze haslo" 2>&1 || true) $(_pytan)"
assert_eq "cudzy nie daje się zamknąć (LVM w środku): stop zamiast zajętej nazwy" " 1" "$(ZAJETA=po-otwarciu _skan "cudze haslo" 2>&1 || true) $(_pytan)"
_skan "cudze haslo" >/dev/null
assert_eq "…a jego hasło nie czeka w pamięci na nową instalację" "" "$(cat "${T}/w-pamieci")"
_skan "cudze haslo" >/dev/null; Z_WEJSCIA="cudze haslo" BEZ_OBSLUGI=1 _skan "" >/dev/null
assert_eq "…chyba że przyszło ze standardowego wejścia" "cudze haslo" "$(cat "${T}/w-pamieci")"
# _bez_cryptsetup <kod doinstalowania> <czy po nim jest: tak|nie> — każde hasło wyglądałoby na złe
_bez_cryptsetup() {
    rm -f "${T}/jest"
    ( command() { [[ "$*" != "-v cryptsetup" || -e "${T}/jest" ]] || return 1; builtin command "$@"; }
      install_live_tools() { echo "$1" > "${T}/doinstalowane"; if [[ "${PO}" == tak ]]; then touch "${T}/jest"; fi; return "${KOD}"; }
      KOD="$1" PO="$2" _skan "dobre haslo" ) | paste -sd' ' -
    _pytan
}
_reset; _luks sda2 "dobre haslo"
assert_eq "live ISO bez cryptsetup, doinstalowany: szuka dalej" "0 [/dev/mapper-sda2] [] [sda2] 1" "$(_bez_cryptsetup 0 tak | paste -sd' ' -)"
assert_eq "…instalacja odmówiona: kod 3 bez pytań o hasło" "3 [] [/dev/sda2] [] 0" "$(_bez_cryptsetup 1 nie | paste -sd' ' -)"
assert_eq "…pominięta (kod 0, a programu nie ma): tak samo" "3 [] [/dev/sda2] [] 0" "$(_bez_cryptsetup 0 nie | paste -sd' ' -)"
_reset; _luks sda2 "cudze haslo" 0
assert_eq "już otwarty przez kogoś innego: bez pytania" "2 [] [] [] 0" "$(JUZ_OTWARTY=sda2 _skan "cudze haslo") $(_pytan)"
_reset; _part sda2 ext4 "" 1; _luks sdb2 "cudze haslo" 0
assert_eq "instalacja na jawnej partycji: o hasło nie pyta" "0 [/dev/sda2] [] [] 0" "$(_skan "cudze haslo") $(_pytan)"

echo "=== Nazwy dysków po restarcie ==="
# _rebase <znaleziona partycja> — konfiguracja pisana, gdy dysk był /dev/sda
_rebase() {
    ( RESUME_FOUND_PARTITION="$1" TARGET_DISK=/dev/sda ESP_PARTITION=/dev/sda1 SWAP_PARTITION=/dev/sda2
      ROOT_PARTITION="${2:-/dev/sda3}" LUKS_PARTITION="${3:-}" LUKS_ENABLED="${4:-no}"
      cryptsetup() { printf '/dev/mapper/x is active.\n  type:    LUKS1\n  device:  /dev/sdc3\n'; }
      rebase_on_found_partition >/dev/null 2>&1 && printf 'ok ' || printf 'stop '
      echo "${TARGET_DISK} ${ESP_PARTITION} ${SWAP_PARTITION} ${ROOT_PARTITION} ${LUKS_PARTITION}" )
}
assert_eq "bez zmian" "ok /dev/sda /dev/sda1 /dev/sda2 /dev/sda3 " "$(_rebase /dev/sda3)"
assert_eq "dysk zmienił literę: wszystkie nazwy idą za znalezioną partycją" \
    "ok /dev/sdb /dev/sdb1 /dev/sdb2 /dev/sdb3 " "$(_rebase /dev/sdb3)"
assert_eq "NVMe" "ok /dev/nvme0n1 /dev/nvme0n1p1 /dev/nvme0n1p2 /dev/nvme0n1p3 " "$(_rebase /dev/nvme0n1p3)"
assert_eq "szyfrowany root: dysk spod mappera, root zostaje na mapperze" \
    "ok /dev/sdc /dev/sdc1 /dev/sdc2 /dev/mapper/cryptroot /dev/sdc3" \
    "$(_rebase /dev/mapper/cryptroot /dev/mapper/cryptroot /dev/sda3 yes)"
assert_contains "inny numer partycji: konfiguracja nie pasuje, stop" "stop /dev/sda " "$(_rebase /dev/sdb1)"
assert_contains "nazwy bez numeru partycji: stop" "stop " "$(_rebase /dev/sdb /dev/sda)"
# cryptsetup status zamkniętego mapowania kończy się kodem 4
out=$( RESUME_FOUND_PARTITION=/dev/mapper/cryptroot LUKS_PARTITION=/dev/sda3 LUKS_ENABLED=yes
       cryptsetup() { return 4; }; rebase_on_found_partition 2>&1; echo "nie powinno dojść" ) || true
assert_contains "zamknięte mapowanie: powód zamiast cichego przerwania" "Config says the root is" "${out}"
assert_contains "konfiguracja mówi o LUKS, partycja nie jest szyfrowana: stop" "stop " "$(_rebase /dev/sda3 /dev/mapper/cryptroot /dev/sda3 yes)"

echo "=== Ustawienia z zainstalowanego systemu ==="
R="${T}/root"
_uuid_blkid() { blkid() { case "$2" in AAAA) echo /dev/sda3 ;; BBBB) echo /dev/sda1 ;; CCCC) echo /dev/sda2 ;; esac; }; }
_uuid_blkid
_forget() { unset HOSTNAME TIMEZONE LOCALE KEYMAP MIRROR_URL SWAP_TYPE SWAP_PARTITION FILESYSTEM BTRFS_SUBVOLUMES \
    ROOT_PARTITION ESP_PARTITION LUKS_ENABLED LUKS_PARTITION LUKS_ALLOW_DISCARDS TARGET_DISK 2>/dev/null || true; LUKS_NAME=cryptroot; }
_etc() { rm -rf "${R}"; mkdir -p "${R}/etc/rc.d" "${R}/etc/profile.d" "${R}/etc/slackpkg" "${R}/etc/default"; }

_etc; _forget
echo "darkstar.example.net" > "${R}/etc/HOSTNAME"
ln -s /usr/share/zoneinfo/Europe/Warsaw "${R}/etc/localtime"
printf '#export LANG=C\nexport LANG=pl_PL.UTF-8\nexport LC_COLLATE=C\n' > "${R}/etc/profile.d/lang.sh"
printf '#!/bin/sh\n# loadkeys us\nif [ -x /usr/bin/loadkeys ]; then\n  /usr/bin/loadkeys pl.map\nfi\n' > "${R}/etc/rc.d/rc.keymap"
printf '# https://a.example/slackware/slackware64-current/\nhttps://b.example/pub/slackware/slackware64-current/\n' > "${R}/etc/slackpkg/mirrors"
printf 'ZRAM_ENABLE=1\n' > "${R}/etc/default/zram"
_infer_all "${R}" 2>/dev/null
# bash sam ustawia HOSTNAME na nazwę live ISO; dopóki constants.sh jej nie
# kasował, nazwa z dysku nigdy nie była czytana (void#29).
assert_eq "nazwa hosta z /etc/HOSTNAME, bez domeny" "darkstar" "${HOSTNAME:-}"
assert_eq "strefa z dowiązania localtime" "Europe/Warsaw" "${TIMEZONE:-}"
assert_eq "język z lang.sh, nie z komentarza" "pl_PL.UTF-8" "${LOCALE:-}"
assert_eq "klawiatura z rc.keymap, nie z komentarza" "pl" "${KEYMAP:-}"
assert_eq "serwer: jedyna odkomentowana linia" "https://b.example/pub/slackware" "${MIRROR_URL:-}"
assert_eq "zram z /etc/default/zram" "zram" "${SWAP_TYPE:-}"
assert_eq "bez crypttab nie ma LUKS" "" "${LUKS_ENABLED:-}"
HOSTNAME=wybrana _infer_from_hostname "${R}"
assert_eq "w świeżym procesie HOSTNAME jest nieustawione" "brak" \
    "$(HOSTNAME=zlive bash -c 'source "${LIB_DIR}/constants.sh"; echo "${HOSTNAME-brak}"')"

_etc; _forget
_infer_all "${R}" 2>/dev/null
assert_eq "pusty system: nic nie zmyślone" "||||none" \
    "${HOSTNAME:-}|${TIMEZONE:-}|${LOCALE:-}|${KEYMAP:-}|${SWAP_TYPE:-}"

_etc; _forget
cat > "${R}/etc/fstab" <<'FSTAB'
# <fs> <mountpoint> <type> <opts> <dump/pass>
UUID=AAAA   /            btrfs  subvol=@,compress=zstd,noatime  0 1
UUID=AAAA   /home        btrfs  subvol=/@home,compress=zstd     0 2
UUID=AAAA   /.snapshots  btrfs  compress=zstd,subvol=@snapshots 0 2
UUID=BBBB   /boot/efi    vfat   noatime 0 2
UUID=CCCC   none         swap   sw      0 0
FSTAB
_infer_all "${R}" 2>/dev/null
assert_eq "root z UUID" "/dev/sda3" "${ROOT_PARTITION}"
assert_eq "ESP" "/dev/sda1" "${ESP_PARTITION}"
assert_eq "układ btrfs w kolejności z fstab" "@:/:@home:/home:@snapshots:/.snapshots" "${BTRFS_SUBVOLUMES}"
assert_eq "partycja wymiany" "partition /dev/sda2" "${SWAP_TYPE} ${SWAP_PARTITION}"
_etc; _forget
printf 'UUID=AAAA / btrfs subvol=@ 0 1\nUUID=AAAA /swap btrfs subvol=@swap 0 2\n/swap/swapfile    none    swap    sw    0 0\n' > "${R}/etc/fstab"
_infer_all "${R}" 2>/dev/null
assert_eq "plik wymiany z fstab, bo jego subwolumen nie jest zamontowany" "file @:/:@swap:/swap" "${SWAP_TYPE} ${BTRFS_SUBVOLUMES}"
_etc; _forget
printf 'UUID=AAAA / btrfs compress=zstd 0 1' > "${R}/etc/fstab"
_infer_all "${R}" 2>/dev/null
assert_eq "btrfs bez subwolumenów: układ jawnie pusty" "[]" "[${BTRFS_SUBVOLUMES-brak}]"

echo "=== crypttab ==="
_crypttab() { _etc; _forget; printf '%b' "$1" > "${R}/etc/crypttab"; _infer_luks_from_installed "${R}" 2>/dev/null
              echo "${LUKS_ENABLED:-nie} ${LUKS_NAME} ${LUKS_PARTITION:-} ${LUKS_ALLOW_DISCARDS:-}"; }
assert_eq "allow-discards (dracut)" "yes cryptroot /dev/sda3 yes" "$(_crypttab 'cryptroot UUID=AAAA /k luks,allow-discards\n')"
assert_eq "discard (rc.luks, systemd)" "yes cryptroot /dev/sda2 yes" "$(_crypttab 'cryptroot /dev/sda2 none luks,discard\n')"
assert_eq "tabulatory, bez końca linii" "yes cryptroot /dev/sda2 yes" "$(_crypttab '# opis\ncryptroot\t/dev/sda2\tnone\tluks,allow-discards')"
assert_eq "nodiscard to nie discard" "yes cryptroot /dev/sda2 no" "$(_crypttab 'cryptroot /dev/sda2 none luks,nodiscard\n')"
assert_eq "nazwa ze znakami powłoki odrzucona" "nie cryptroot  " "$(_crypttab "x';id;' /dev/sda2 none luks\n")"

echo "=== infer_config_from_partition w całości ==="
_reset; _forget
R="${DEV}/dm-root/@"; mkdir -p "${R}/etc"
printf 'UUID=ZZZZ / btrfs subvol=@ 0 1\nUUID=BBBB /boot/efi vfat x 0 2\n' > "${R}/etc/fstab"
printf 'cryptroot UUID=AAAA /k luks\n' > "${R}/etc/crypttab"
assert_true "dane wystarczają" infer_config_from_partition /dev/mapper/dm-root btrfs
assert_eq "root zostaje na mapperze" "/dev/mapper/dm-root" "${ROOT_PARTITION}"
assert_eq "dysk liczony od partycji pod LUKS, nie od mappera" "/dev/sda" "${TARGET_DISK}"
_reset; _forget; mkdir -p "${DEV}/sda3/etc"
assert_false "bez fstab nie wystarczają (brak ESP)" infer_config_from_partition /dev/sda3 ext4

echo "=== partition_to_disk ==="
for p in "/dev/sda2 /dev/sda" "/dev/nvme0n1p3 /dev/nvme0n1" "/dev/mmcblk0p1 /dev/mmcblk0" \
         "/dev/vda1 /dev/vda" "/dev/nvme0n1 /dev/nvme0n1" "/dev/loop0p2 /dev/loop0"; do
    assert_eq "${p% *}" "${p#* }" "$(partition_to_disk "${p% *}")"
done

finish
