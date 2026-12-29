#!/usr/bin/env bash
# tests/test_pkg.sh — pakiety: podpisana lista, pobieranie, weryfikacja, wznowienie
#
# Prawdziwy gpg, md5sum, tar i xz na małym drzewie podpisanym kluczem z testu.
# Zaślepione są curl (kopiuje z katalogu zamiast z sieci) i sam installpkg,
# który robi to, co prawdziwy: wpis w bazie przed plikami, lista plików po nich.
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"

# Klucz w lib/constants.sh jest stały, więc test podmienia go w kopii modułów.
export GNUPGHOME="${T}/gpg"; mkdir -m 700 "${GNUPGHOME}"
trap 'gpgconf --kill all 2>/dev/null || true; rm -rf "${T}"' EXIT
# Klucz sprzed roku: podpis starszy niż klucz jest dla gpg nieważny
_klucz() { gpg --batch --quiet --faked-system-time "$(( $(date +%s) - 365 * 86400 ))" --pinentry-mode loopback --passphrase '' --quick-gen-key "$1" ed25519 sign never 2>/dev/null
           gpg --with-colons --list-keys "$1" 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }'; }
DOBRY=$(_klucz dobry@example.org); OBCY=$(_klucz obcy@example.org)
cp -a "${LIB_DIR}" "${T}/lib"; cp -a "${DATA_DIR}" "${T}/data"
sed -i "s/^readonly SLACKWARE_KEY_FPR=.*/readonly SLACKWARE_KEY_FPR=\"${DOBRY}\"/" "${T}/lib/constants.sh"
gpg --armor --export "${DOBRY}" > "${T}/data/slackware-key.asc"
ORYG_DATA="${DATA_DIR}"
export LIB_DIR="${T}/lib" DATA_DIR="${T}/data" TMPDIR="${T}/tmp"; mkdir -p "${TMPDIR}"
export PKG_RETRY_DELAY=0 PKG_MARKERS="${T}/live/usr/lib/setup/setup ${T}/live/etc/slack-installer"
load_libs constants logging utils config chroot pkg
DRY_RUN=0

SRV="${T}/serwer"; TREE="${SRV}/pierwszy/slackware64-current"
BIN="${T}/bin"; mkdir -p "${BIN}"; export PATH="${BIN}:${PATH}" SRV T
# curl: https://<host>/reszta → $SRV/<host>/reszta; host "przekierowuje" odsyła do "pierwszy"
cat > "${BIN}/curl" <<'E'
#!/usr/bin/env bash
urls=() outs=() w=""
while [[ $# -gt 0 ]]; do case "$1" in
    -K) while IFS= read -r l; do case "${l}" in url*) l="${l#*\"}"; urls+=("${l%\"}") ;; output*) l="${l#*\"}"; outs+=("${l%\"}") ;; esac; done < "$2"; shift ;;
    -o) outs+=("$2"); shift ;; -w) w=1; shift ;;
    -r|--proto|--proto-redir|--connect-timeout|--retry|--speed-limit|--speed-time|--parallel-max) shift ;;
    https://*) urls+=("$1") ;; esac; shift; done
rc=0
for i in "${!urls[@]}"; do
    u="${urls[i]}"; echo "${u}" >> "${T}/zadania"
    u="${u/\/\/przekierowuje\//\/\/pierwszy\/}"
    f="${SRV}/${u#https://}"
    if [[ -f "${f}" ]]; then cp "${f}" "${outs[i]}" 2>/dev/null || cat "${f}" > "${outs[i]}"; else rc=22; fi
    [[ -z "${w}" ]] || printf '%s' "${u}"
    [[ ! -x "${T}/po-pobraniu" ]] || "${T}/po-pobraniu" "${u}"
done
exit "${rc}"
E
printf '#!/bin/sh\necho "chroot $*" >> "%s/chroot.log"\n' "${T}" > "${BIN}/chroot"
# Własna przestrzeń montowań wymaga roota; tu zostaje ślad, co miało trafić na /etc/passwd i /etc/group
printf '#!/bin/bash\n[[ "$1" == -m ]] && shift && exec "$@"\n' > "${BIN}/unshare"
printf '#!/bin/bash\necho "$2 -> $3: $(head -1 "$2")" >> "%s/podmiana"\n' "${T}" > "${BIN}/mount"
for k in killall pkill; do printf '#!/bin/sh\necho "%s $*" >> "%s/zabite"\n' "${k}" "${T}" > "${BIN}/${k}"; done
chmod +x "${BIN}"/*

# _pakiet <seria> <nazwa-wersja-arch-build> [treść] — buduje i podpisuje
_pakiet() {
    local d="${T}/buduj"; rm -rf "${d}"; mkdir -p "${d}/usr/share/$2" "${TREE}/slackware64/$1"
    echo "${3:-$2}" > "${d}/usr/share/$2/plik"
    if [[ "$2" == etc-* ]]; then
        mkdir -p "${d}/etc"; echo "root:x:0:0" > "${d}/etc/passwd.new"; echo "utmp:x:22:" > "${d}/etc/group.new"
    fi
    if [[ "$2" == pkgtools-* ]]; then
        mkdir -p "${d}/sbin"
        cat > "${d}/sbin/installpkg" <<'E'
#!/usr/bin/env bash
# --root DIR --terse --terselength N PLIK
root="$2"; f="${!#}"; n="${f##*/}"; n="${n%.t?z}"
db="${root}/var/lib/pkgtools/packages"; mkdir -p "${db}"
echo "PACKAGE NAME: ${n}" > "${db}/${n}"
echo "${n} INSIDE=${INSIDE_INSTALLER:-} OBCE=${OBCE_ZMIENNE:-}" >> "@T@/kolejnosc"
ls @T@/live/usr/lib/setup/setup @T@/live/etc/slack-installer >/dev/null 2>&1 || echo "${n} bez znacznikow" >> "@T@/kolejnosc"
[[ ! -e "@T@/zabij-przy-${n}" ]] || { mkdir -p "${root}/installpkg-abc"; kill -9 $PPID $(cat @T@/pid); }
echo "${TAR_OPTIONS:-po-nazwach}" >> "@T@/wlasciciele"
killall --ns $$ /usr/bin/pulseaudio; pkill -x kscreenlocker_greet    # tak robią skrypty pakietów
[[ ! -e "@T@/cichy-blad-${n}" ]] || exit 0
echo "FILE LIST:" >> "${db}/${n}"
xz -dc "${f}" | tar -xvf - -C "${root}" | sed 's|^\./\(.\)|\1|' >> "${db}/${n}"    # nazwy jak w pakietach dystrybucji
[[ ! -e "@T@/zgub-${n}" ]] || printf 'usr/bin/zgubiony\netc/x.new\ndev/tty\nlib64/incoming/y\nvar/log/skrot/jest\n' >> "${db}/${n}"
E
        sed -i "s|@T@|${T}|g" "${d}/sbin/installpkg"; chmod +x "${d}/sbin/installpkg"
    fi
    rm -f "${TREE}/slackware64/$1/${2%-*-*-*}"-[0-9]*
    tar -C "${d}" -cJf "${TREE}/slackware64/$1/$2.txz" .
    _podpisz "${DOBRY}" "${TREE}/slackware64/$1/$2.txz"
}
_podpisz() { rm -f "$2.asc"; gpg --batch --quiet --pinentry-mode loopback --passphrase '' -u "$1" --armor --detach-sign "$2"; }
_lista() {  # [klucz] — CHECKSUMS.md5 z tym, co leży w drzewie
    ( cd "${TREE}" && { echo "MD5 message digest                Filename"; find . -type f ! -name 'CHECKSUMS.md5*' -exec md5sum {} +; } > CHECKSUMS.md5 )
    _podpisz "${1:-${DOBRY}}" "${TREE}/CHECKSUMS.md5"
}
_drzewo() {
    rm -rf "${SRV}"; mkdir -p "${TREE}"; echo x > "${TREE}/PACKAGES.TXT"
    local p
    for p in aaa_base-1-x86_64-1 etc-1-x86_64-1 pkgtools-1-noarch-1 kernel-generic-7.3-x86_64-1 grub-2-x86_64-1 dracut-1-x86_64-1 mkinitrd-1-x86_64-1; do _pakiet a "${p}"; done
    _pakiet n zlib-ng++-2.0_rc1-x86_64-1; _pakiet ap nano-9-x86_64-1
    _lista
    rm -rf "${T}/wzor"; cp -a "${SRV}" "${T}/wzor"
}
_drzewo
# _od_nowa — czysty cel i serwer z nienaruszonym drzewem
_od_nowa() { rm -rf "${SRV}" "${MOUNTPOINT}" "${T}/live" "${T}"/zabij-* "${T}"/cichy-*; cp -a "${T}/wzor" "${SRV}"
             mkdir -p "${MOUNTPOINT}"; rm -f "${T}/zadania" "${T}/kolejnosc" "${T}/po-pobraniu" "${T}/chroot.log"; }
# _fazy [faza...] — w osobnym procesie, z ekranem na fd 4 i stderr w logu, jak w
# screen_progress. Wynik: kod; to, co widać na ekranie, w ${T}/wy, reszta w logu.
_fazy() {
    local rc=0
    : > "${LOG_FILE}"; hash -r
    ( exec 4>&2 2>>"${LOG_FILE}"
      MIRROR_URL="${MIRROR_URL:-https://pierwszy}"; export OBCE_ZMIENNE=tak
      echo "${BASHPID}" > "${T}/pid"; trap pkg_cleanup EXIT
      for f in "${@:-pkg_index pkg_download pkg_verify pkg_install}"; do for g in ${f}; do "${g}"; done; done
    ) > "${T}/wy" 2>&1 < /dev/null || rc=$?
    echo "${rc}"
}
P="${MOUNTPOINT}${TARGET_STATE_DIR}/packages"
_zainstalowane() { command ls "${MOUNTPOINT}/usr/share" 2>/dev/null | paste -sd' ' -; }
WSZYSTKIE="aaa_base-1-x86_64-1 dracut-1-x86_64-1 etc-1-x86_64-1 grub-2-x86_64-1 kernel-generic-7.3-x86_64-1 mkinitrd-1-x86_64-1 nano-9-x86_64-1 pkgtools-1-noarch-1 zlib-ng++-2.0_rc1-x86_64-1"

echo "=== Cała droga ==="
_od_nowa
assert_eq "cztery fazy przechodzą" "0" "$(_fazy)"
[[ -s "${T}/kolejnosc" ]] || tail -20 "${T}/wy"
assert_eq "wszystkie pakiety rozpakowane" "${WSZYSTKIE}" "$(_zainstalowane)"
assert_eq "kolejność jak w oficjalnym instalatorze: seria a pierwsza" \
    "aaa_base-1-x86_64-1 dracut-1-x86_64-1" "$(awk '{print $1}' "${T}/kolejnosc" | head -2 | paste -sd' ' -)"
assert_eq "…a po niej ap i n" "nano-9-x86_64-1 zlib-ng++-2.0_rc1-x86_64-1" "$(awk '{print $1}' "${T}/kolejnosc" | tail -2 | paste -sd' ' -)"
assert_eq "skrypty pakietów wiedzą, że to instalator, i nie widzą zmiennych live ISO" "9" "$(grep -c 'INSIDE=true OBCE=$' "${T}/kolejnosc")"
assert_not_contains "znaczniki instalatora są na live ISO w trakcie" "bez znacznikow" "$(cat "${T}/kolejnosc")"
assert_eq "…i znikają po instalacji" "" "$(find "${T}/live" -type f)"
assert_eq "dziennik ma komplet" "9" "$(wc -l < "${P}/installed")"
assert_false "pobrane pakiety usunięte" test -e "${P}/files"
assert_contains "ldconfig w systemie docelowym" "chroot ${MOUNTPOINT} /sbin/ldconfig" "$(cat "${T}/chroot.log")"
assert_eq "katalogi tymczasowe posprzątane" "" "$(command ls "${TMPDIR}")"

echo "=== Jeden serwer na całą instalację ==="
_od_nowa; MIRROR_URL=https://przekierowuje
assert_eq "przechodzi" "0" "$(_fazy)"
assert_eq "do serwera z ustawień idzie tylko pierwsze pytanie" "1" "$(grep -c przekierowuje "${T}/zadania")"
_od_nowa
( _pkg_curl() { printf 'https://pierwszy/x"y/slackware64-current/PACKAGES.TXT'; }; MIRROR_URL=https://pierwszy; _pkg_resolve_mirror; echo "${PKG_MIRROR}" ) > "${T}/wy" 2>/dev/null
assert_eq "adres z cudzysłowem nie trafia do pliku konfiguracji curla" "https://pierwszy" "$(tail -1 "${T}/wy")"
assert_eq "próba i faza pytają o serwer raz" "1" "$(MIRROR_URL=https://przekierowuje _fazy "pkg_probe pkg_index" >/dev/null; grep -c przekierowuje "${T}/zadania")"
unset MIRROR_URL
printf '#!/bin/sh\nexit 127\n' > "${BIN}/cmp"; chmod +x "${BIN}/cmp"
_od_nowa; assert_eq "bez programu cmp pobieranie się kończy" "0" "$(_fazy "pkg_index pkg_download")"
rm "${BIN}/cmp"

echo "=== Zepsuty most: lista sum ==="
_stop() { assert_eq "$1: kod 1" "1" "$2"; assert_eq "…nic nie zainstalowane" "" "$(_zainstalowane)"; }
_od_nowa; sed -i 's/^[0-9a-f]\{4\}/0000/' "${TREE}/CHECKSUMS.md5"
_stop "zmieniona lista" "$(_fazy)"
assert_contains "…z powodem" "NOT signed by the Slackware key" "$(cat "${T}/wy")"
_od_nowa; _lista "${OBCY}"
_stop "lista podpisana innym kluczem" "$(_fazy)"
_od_nowa; rm "${TREE}/CHECKSUMS.md5.asc"
_stop "lista bez podpisu" "$(_fazy)"
_od_nowa; sed -i 's/^[0-9a-f]\{4\}/0000/' "${TREE}/CHECKSUMS.md5"
NON_INTERACTIVE=0; out=$(_fazy); NON_INTERACTIVE=1
_stop "także z obsługą" "${out}"
assert_not_contains "…bez menu, w którym dałoby się iść dalej" "(r)etry" "$(cat "${T}/wy")"
_od_nowa; cp "${T}/data/slackware-key.asc" "${T}/klucz"; gpg --armor --export "${OBCY}" >> "${T}/data/slackware-key.asc"
_stop "dodatkowy klucz w pliku z kluczem" "$(_fazy)"
mv "${T}/klucz" "${T}/data/slackware-key.asc"
_od_nowa; rm "${TREE}"/slackware64/ap/nano-*.asc; _lista
_stop "pakiet bez podpisu na liście nie znika po cichu" "$(_fazy)"
assert_contains "…z nazwą w logu" "Listed without a signature: ap/nano-9-x86_64-1.txz" "$(cat "${LOG_FILE}")"
_od_nowa; rm "${TREE}"/slackware64/a/grub-*; _lista
_stop "drzewo bez pakietu potrzebnego do startu" "$(_fazy)"
assert_contains "…z nazwą w logu" "Not in the package tree: grub" "$(cat "${LOG_FILE}")"

( _PKG_GPGHOME="${GNUPGHOME}"; _pkg_signed "${TREE}/CHECKSUMS.md5" >/dev/null ) && rc=0 || rc=$?
assert_eq "kontrola: dobry podpis przechodzi, gdy gpg zna oba klucze" "0" "${rc}"
_lista "${OBCY}"
( _PKG_GPGHOME="${GNUPGHOME}"; _pkg_signed "${TREE}/CHECKSUMS.md5" >/dev/null ) && rc=0 || rc=$?
assert_eq "gpg zna obcy klucz i mówi dobry podpis, a liczy się odcisk" "1" "${rc}"

echo "=== Stara, ale poprawnie podpisana lista ==="
# _podpisana <dni temu> — lista z podpisem sprzed tylu dni
_podpisana() { rm -f "${TREE}/CHECKSUMS.md5.asc"
    gpg --batch --quiet --pinentry-mode loopback --passphrase '' -u "${DOBRY}" --faked-system-time "$(( $(date +%s) - $1 * 86400 ))" \
        --armor --detach-sign "${TREE}/CHECKSUMS.md5" 2>/dev/null; }
_od_nowa; _podpisana 20
assert_eq "20 dni: w porządku" "0" "$(_fazy pkg_probe)"
_od_nowa; _podpisana 90
assert_eq "90 dni, bez obsługi: stop" "1" "$(_fazy pkg_probe)"
assert_contains "…z wiekiem" "is 90 days old" "$(cat "${T}/wy")"
assert_eq "…chyba że podano większy próg" "0" "$(PKG_MAX_AGE_DAYS=100 _fazy pkg_probe)"
dialog_yesno() { echo "PYTANIE $2 (${3:-domyślnie tak})" >&2; return "${ODP}"; }
assert_eq "z obsługą, odpowiedź nie: stop" "1" "$(ODP=1 NON_INTERACTIVE=0 _fazy pkg_probe)"
assert_contains "…po pytaniu" "signed 90 days ago" "$(cat "${T}/wy")"
assert_contains "…w którym sam Enter znaczy nie" "(defaultno)" "$(cat "${T}/wy")"
assert_eq "z obsługą, odpowiedź tak: dalej" "0" "$(ODP=0 NON_INTERACTIVE=0 _fazy pkg_probe)"
assert_eq "…z jednym pytaniem na cały przebieg" "0 1" "$(ODP=0 NON_INTERACTIVE=0 _fazy "pkg_probe pkg_index") $(grep -c PYTANIE "${T}/wy")"
unset -f dialog_yesno
assert_eq "faza pyta o wiek także bez wcześniejszej próby" "1" "$(_fazy pkg_index)"
mkdir -p "${P}"; : > "${P}/started"
assert_eq "zacznij od nowa przy zamontowanym starym celu: próba nie jest pomijana" "1" "$(_KEEP_DISK=0 _fazy pkg_probe)"
_cofnij() { _podpisana 5; }    # serwer po sprawdzeniu podaje listę starszą niż przed chwilą
_od_nowa; assert_eq "lista starsza niż widziana przed chwilą: stop" "1" "$(_fazy "pkg_probe _cofnij pkg_index")"
assert_contains "…z powodem" "older package list" "$(cat "${T}/wy")"

echo "=== Zepsuty most: pakiet ==="
NANO=slackware64/ap/nano-9-x86_64-1.txz
_od_nowa; echo zlosliwe >> "${TREE}/${NANO}"
_stop "pakiet zmieniony na serwerze" "$(_fazy)"
assert_contains "…z nazwą w logu" "Wrong checksum, not used: ap/nano-9-x86_64-1.txz" "$(cat "${LOG_FILE}")"
_od_nowa; echo '<html>302 Found</html>' > "${TREE}/${NANO}"
_stop "strona HTML zamiast pakietu" "$(_fazy)"
_od_nowa; echo zlosliwe >> "${TREE}/${NANO}"
out=$(NON_INTERACTIVE=0 _fazy)
assert_contains "z obsługą: ponów albo przerwij" "This step cannot be skipped" "$(cat "${T}/wy")"
assert_not_contains "…a pominąć się nie da" "(c)ontinue" "$(cat "${T}/wy")"
_od_nowa; _fazy "pkg_index pkg_download" >/dev/null; echo zlosliwe >> "${P}/files/ap/nano-9-x86_64-1.txz"
_stop "pakiet zmieniony na dysku po pobraniu" "$(_fazy "pkg_verify pkg_install")"
assert_contains "…zatrzymuje go weryfikacja" "1 package(s) failed verification, among them ap/nano-9-x86_64-1.txz" "$(cat "${T}/wy")"
assert_false "…i usuwa plik" test -e "${P}/files/ap/nano-9-x86_64-1.txz"
assert_eq "…a wznowienie pobiera go jeszcze raz" "0" "$(_fazy)"
_od_nowa; _podpisz "${OBCY}" "${TREE}/${NANO}"; _lista
_stop "suma się zgadza, ale pakiet podpisał inny klucz" "$(_fazy)"
_od_nowa; _fazy "pkg_index pkg_download" >/dev/null; echo zlosliwe >> "${P}/files/ap/nano-9-x86_64-1.txz"
_stop "pkg_install bez wcześniejszej weryfikacji robi ją sam" "$(_fazy pkg_install)"
_od_nowa; _fazy "pkg_index pkg_download" >/dev/null
printf '#!/bin/sh\nexit 1\n' > "${BIN}/xargs"; chmod +x "${BIN}/xargs"
_stop "weryfikacja, która się nie uruchomiła, nie jest zgodą" "$(_fazy "pkg_verify pkg_install")"
rm "${BIN}/xargs"

echo "=== Serwer zmienia się w trakcie ==="
_od_nowa
cat > "${T}/po-pobraniu" <<E
#!/usr/bin/env bash
# po pobraniu pierwszego pakietu z serii n wchodzi nowa wersja nano
[[ "\$1" == */n/*.txz ]] || exit 0
rm "${T}/po-pobraniu"; rm -rf "${SRV}"; cp -a "${T}/nowe" "${SRV}"
E
chmod +x "${T}/po-pobraniu"
_pakiet ap nano-10-x86_64-1; _lista; cp -a "${SRV}" "${T}/nowe"; rm -rf "${SRV}"; cp -a "${T}/wzor" "${SRV}"
assert_eq "instalacja przechodzi" "0" "$(_fazy)"
assert_contains "…z nową wersją" "nano-10-x86_64-1" "$(_zainstalowane)"
assert_not_contains "…bez starej" "nano-9-" "$(_zainstalowane)"
assert_eq "…pobrane drugi raz tylko różnice" "1" "$(grep -c 'grub-2-x86_64-1.txz$' "${T}/zadania")"

echo "=== Przerwanie w połowie instalacji ==="
_od_nowa; touch "${T}/zabij-przy-mkinitrd-1-x86_64-1"
sed -i 's/^readonly PKG_SYNC_EVERY=.*/readonly PKG_SYNC_EVERY=2/' "${T}/lib/pkg.sh"
_osobno() {  # stałe są readonly, więc nowa wartość potrzebuje nowego procesu
    local rc=0
    env MOUNTPOINT="${MOUNTPOINT}" bash -c 'set -Eeuo pipefail; shopt -s inherit_errexit
        for m in constants logging utils config chroot pkg; do source "${LIB_DIR}/${m}.sh"; done
        export DRY_RUN=0 MIRROR_URL=https://pierwszy; echo $$ > "${T}/pid"; trap pkg_cleanup EXIT
        pkg_index; pkg_download; pkg_verify; pkg_install' > "${T}/wy" 2>&1 < /dev/null || rc=$?
    echo "${rc}"
}
assert_eq "proces zabity (SIGKILL)" "137" "$(_osobno 2>/dev/null)"
assert_eq "dziennik ma tylko to, co na pewno jest na dysku" "4" "$(wc -l < "${P}/installed")"
assert_true "baza pakietów ma już wpis przerwanego: sama nie wystarcza" test -f "${MOUNTPOINT}/var/lib/pkgtools/packages/mkinitrd-1-x86_64-1"
rm "${T}/zabij-przy-mkinitrd-1-x86_64-1"; rm -f "${T}/kolejnosc" "${T}/zadania"
# W międzyczasie serwer poszedł dalej
rm -rf "${SRV}"; cp -a "${T}/nowe" "${SRV}"
assert_eq "wznowienie kończy instalację" "0" "$(_osobno)"
assert_eq "…zaczyna od pierwszego, którego dziennik nie potwierdza" "kernel-generic-7.3-x86_64-1" "$(head -1 "${T}/kolejnosc" | cut -d' ' -f1)"
assert_not_contains "…bez powtarzania gotowych" "aaa_base" "$(cat "${T}/kolejnosc")"
assert_eq "…z listy zamrożonej na początku" "${WSZYSTKIE}" "$(_zainstalowane)"
assert_false "…bez pobierania czegokolwiek" test -e "${T}/zadania"
assert_eq "śmieci po zabitym installpkg usunięte" "" "$(find "${MOUNTPOINT}" -maxdepth 1 -name 'installpkg-*')"
sed -i 's/^#//' "${P}/index/CHECKSUMS.md5"; echo "x" >> "${P}/index/CHECKSUMS.md5"
assert_eq "zmieniona lista na dysku: stop" "1" "$(_osobno)"

_od_nowa; touch "${T}/zabij-przy-dracut-1-x86_64-1"
assert_eq "zabity przed pierwszym zapisem dziennika" "137" "$(_osobno 2>/dev/null)"
assert_false "…dziennika nie ma, choć pakiet już jest na dysku" test -s "${P}/installed"
rm "${T}/zabij-przy-dracut-1-x86_64-1" "${T}/zadania"; rm -rf "${SRV}"; cp -a "${T}/nowe" "${SRV}"
assert_eq "wznowienie przechodzi" "0" "$(_osobno)"
assert_eq "…z tej samej wersji drzewa, choć serwer ma nowszą" "${WSZYSTKIE}" "$(_zainstalowane)"
_od_nowa; _fazy "pkg_index pkg_download pkg_verify" >/dev/null; : > "${P}/started"; rm -rf "${SRV}" "${T}/zadania"
assert_eq "wznowienie z kompletem na dysku nie potrzebuje serwera" "0" "$(_KEEP_DISK=1 _fazy "pkg_probe pkg_index pkg_download pkg_verify pkg_install")"
assert_false "…ani jednego żądania" test -e "${T}/zadania"

assert_false "skrypty pakietów nie kończą programów live ISO" test -e "${T}/zabite"
# polkitd ma na Fedorze i Debianie inny numer niż w Slackware (przegląd etapu 7)
assert_eq "właściciele plików według numerów z pakietu, nie nazw z live ISO; zapis także przez dowiązanie z .." "--numeric-owner --absolute-names" "$(sort -u "${T}/wlasciciele")"

echo "=== Skrypty pakietów widzą konta Slackware, nie live ISO ==="
# "chown root:utmp" na Voidzie dawało grupę 14, czyli uucp w Slackware
_od_nowa; rm -f "${T}/podmiana"; _fazy >/dev/null
assert_eq "pierwszy pakiet, gdy etc jeszcze nie ma: pliki z pakietu etc" "/etc/passwd: root:x:0:0|/etc/group: utmp:x:22:" "$(head -2 "${T}/podmiana" | sed 's/^.* -> //' | paste -sd'|' -)"
assert_contains "…rozpakowane na boku" "slackware-pkgtools" "$(head -1 "${T}/podmiana")"
assert_eq "każdy pakiet dostaje oba pliki" "18" "$(wc -l < "${T}/podmiana")"
_od_nowa; mkdir -p "${MOUNTPOINT}/etc"; echo "nowe:x:99:" > "${MOUNTPOINT}/etc/group"; rm -f "${T}/podmiana"; _fazy >/dev/null
assert_contains "gdy są już w systemie: te, bo pakiety dopisują do nich swoje konta" "${MOUNTPOINT}/etc/group -> /etc/group: nowe:x:99:" "$(cat "${T}/podmiana")"

echo "=== Plik, którego tar nie zapisał, a installpkg o tym milczy ==="
_od_nowa; touch "${T}/zgub-grub-2-x86_64-1"; : > "${SKIPPED_LOG}"
mkdir -p "${MOUNTPOINT}/var/log" "${MOUNTPOINT}/var/lib/skrot"; ln -s ../lib/skrot "${MOUNTPOINT}/var/log/skrot"; touch "${MOUNTPOINT}/var/lib/skrot/jest"
assert_eq "instalacja idzie dalej" "0" "$(_fazy)"
assert_eq "…ale podsumowanie wymienia dokładnie ten plik" "1 files of the packages did not get onto the disk, among them usr/bin/zgubiony (all of them: /var/log/slackware-installer-lost-files.txt)" "$(cut -f2 "${SKIPPED_LOG}")"
assert_eq "…a pełna lista jest na dysku" "usr/bin/zgubiony" "$(cat "${MOUNTPOINT}/var/log/slackware-installer-lost-files.txt")"
_od_nowa; rm -f "${T}/zgub-grub-2-x86_64-1"; : > "${SKIPPED_LOG}"; _fazy >/dev/null
assert_eq "komplet: bez uwag" "" "$(cut -f2 "${SKIPPED_LOG}")"
# Pusta albo urwana lista nie znaczy „nic nie zginęło”
_zgubione() { ( mkdir -p "$(_pkg_dir)"; eval "$1"; _pkg_lost_files >/dev/null 2>&1 && echo komplet || echo "nie wiadomo" ); }
assert_eq "listy sprawdzone do końca" "komplet" "$(_zgubione '')"
assert_eq "brak miejsca na sortowanie: nie wiadomo" "nie wiadomo" "$(_zgubione 'sort() { return 2; }')"
assert_eq "baza pakietów bez plików: nie wiadomo" "nie wiadomo" "$(_zgubione 'awk() { :; }; MOUNTPOINT="${T}/bez-bazy"; mkdir -p "${MOUNTPOINT}/var/lib/pkgtools/packages" "$(_pkg_dir)"')"
_od_nowa; : > "${SKIPPED_LOG}"; ( sort() { if [[ -d "${MOUNTPOINT}/usr" && "$*" == -u ]]; then return 2; fi; command sort "$@"; }; _fazy >/dev/null )
assert_eq "…i podsumowanie to mówi" "It could not be checked whether all files of the packages got onto the disk" "$(cut -f2 "${SKIPPED_LOG}")"

echo "=== installpkg kończy się zerem, choć nic nie rozpakował ==="
_od_nowa; touch "${T}/cichy-blad-grub-2-x86_64-1"
assert_eq "wykryte" "1" "$(_fazy)"
assert_contains "…z nazwą" "no file list for grub-2-x86_64-1" "$(cat "${LOG_FILE}")"
_od_nowa
cat > "${BIN}/df" <<'E'
#!/bin/sh
echo naglowek; echo "/dev/x 100 100 1000 99% /"
E
chmod +x "${BIN}/df"
assert_eq "pełny dysk wykryty" "1" "$(_fazy)"
assert_contains "…z powodem" "disk is full" "$(cat "${LOG_FILE}")"
rm "${BIN}/df"

echo "=== Próba przed ruszeniem dysku ==="
_od_nowa
assert_eq "pkg_probe przechodzi" "0" "$(_fazy pkg_probe)"
assert_false "…i niczego nie zapisuje na dysku docelowym" test -e "${MOUNTPOINT}${TARGET_STATE_DIR}"
sed -i 's/^[0-9a-f]\{4\}/0000/' "${TREE}/CHECKSUMS.md5"
assert_eq "zła lista zatrzymuje już tutaj" "1" "$(_fazy pkg_probe)"
_od_nowa; printf '#!/bin/sh\nexit 2\n' > "${BIN}/gpg"; chmod +x "${BIN}/gpg"
assert_eq "gpg, który odrzuca klucz, też" "1" "$(_fazy pkg_probe)"
rm "${BIN}/gpg"

echo "=== Krótka lista ==="
_od_nowa; echo "aaa_base etc pkgtools # komentarz" > "${T}/data/packages-minimal.txt"
out=$(PACKAGE_SET=minimal _fazy)
assert_eq "instaluje tylko wymienione" "0 aaa_base-1-x86_64-1 etc-1-x86_64-1 pkgtools-1-noarch-1" "${out} $(_zainstalowane)"
_od_nowa; echo "aaa_base nie-ma-takiego" > "${T}/data/packages-minimal.txt"
out=$(PACKAGE_SET=minimal _fazy pkg_probe)
assert_contains "nazwa spoza drzewa: odmowa przed dyskiem" "1 [ERROR] Not in the package tree: nie-ma-takiego" "${out} $(grep -o '\[ERROR\] Not in.*' "${LOG_FILE}" | head -1)"
names=$(sed 's/#.*//' "${ORYG_DATA}/packages-minimal.txt" | tr -s ' ' '\n' | sed '/^$/d')
_od_nowa; echo "nie-ma-takiego" > "${T}/data/packages-minimal.txt"
assert_eq "żadna nazwa nie pasuje: to też brak, a nie pusta zgoda" "1" "$(PACKAGE_SET=minimal _fazy pkg_probe)"
assert_eq "lista w repo bez powtórzeń" "" "$(sort <<< "${names}" | uniq -d)"
for n in "${PKG_ESSENTIAL[@]}"; do assert_true "…i z pakietem ${n}" grep -qx "${n}" <<< "${names}"; done
fpr=$(env GNUPGHOME="${T}/pusty" sh -c 'mkdir -m 700 "$GNUPGHOME"; gpg --with-colons --show-keys "$1"' _ "${ORYG_DATA}/slackware-key.asc" 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')
assert_eq "klucz w repo ma odcisk z lib/constants.sh" "$(sed -n 's/^readonly SLACKWARE_KEY_FPR="\(.*\)"/\1/p' "${SCRIPT_DIR}/lib/constants.sh")" "${fpr}"

finish
