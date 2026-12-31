#!/usr/bin/env bash
# tests/test_menu.sh — menu GRUB-a po każdym nowym initrd: obok i jednym krokiem (#14)
#
# Prawdziwe skrypty z data/system na katalogu udającym system (${S}). Atrapa geninitrd robi to, co
# geninitrd i setup.01.mkinitrd z pakietu mkinitrd 1.4.11: haki pre-install, dopiero potem ustawienia,
# initrd, update-grub (cat nowe > grub.cfg), haki post-install. W maszynie: aktualizacja.sh menu.
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs
DRY_RUN=0
ATRAPY="${T:?}/atrapy"; mkdir -p "${ATRAPY}"; PATH="${ATRAPY}:${PATH}"
_atrapa() { { printf '#!/usr/bin/env bash\n: "${S:?}"\n'; cat; } > "${ATRAPY}/$1"; chmod +x "${ATRAPY}/$1"; }

_atrapa grub-mkconfig <<'ATRAPA'
echo "menu ${2##*/}" >> "${S}.log"
umask 077
case "${MENU:-dobre}" in
    pada)   echo "urwane w poło" > "$2.new"; echo "Syntax errors are detected" >&2; exit 1 ;;
    puste)  : > "$2" ;;
    dobre)  echo "menu z $(readlink "${S}/boot/vmlinuz-generic")" > "$2.new"; cat "$2.new" > "$2"; rm "$2.new" ;;
esac
ATRAPA
_atrapa geninitrd <<'ATRAPA'
_haki() { for h in "${S}/etc/geninitrd.d/$1"/*.sh; do if [[ -x "${h}" ]]; then SLACKPKG_SNAPSHOT_ROOT="${S}" "${h}"; fi; done; }
_haki pre-install
AUTO_UPDATE_GRUB=true; . "${S}/etc/default/geninitrd"
echo "initrd" >> "${S}.log"
if [[ "${AUTO_UPDATE_GRUB}" == true ]]; then grub-mkconfig -o "${S}/boot/grub/grub.cfg"; fi
_haki post-install
ATRAPA
_atrapa sync <<< 'echo "sync ${*##*/}" >> "${S}.log"'

USTAWIENIA='# Run update-grub after generating the initrd?\nAUTO_UPDATE_GRUB=true\nGENERATOR=mkinitrd\n'
_system() {
    S=$(mktemp -d "${T}/sys.XXXXXX"); export S SYS_ROOT="${S}"
    mkdir -p "${S}"/{boot/grub,etc/default,lib/modules/7.3.11}; ln -s vmlinuz-7.3.11 "${S}/boot/vmlinuz-generic"; echo k > "${S}/boot/vmlinuz-7.3.11"
    echo lista > "${S}/lib/modules/7.3.11/modules.dep"
    printf "${USTAWIENIA}" > "${S}/etc/default/geninitrd"; echo "stare menu" > "${S}/boot/grub/grub.cfg"
    # Drugie dowiązanie do starego pliku: kto pisze w miejscu, zmienia także je
    ln "${S}/boot/grub/grub.cfg" "${S}.stare"
    _atrapa lsinitrd <<< 'printf -- "-rwxr-xr-x 1 root root 1 Jan 1 init\nusr/lib/dracut/hooks/mount/99-mount-root.sh\n"'
    : > "${S}.log"
    ( _initrd_hooks ) >/dev/null 2>&1 || true
}
G() { WY=$(geninitrd 2>&1) && KOD=0 || KOD=$?; }
_menu()  { cat "${S}/boot/grub/grub.cfg"; }
_reszta() { ( cd "${S}/boot/grub" && ls ); }
_auto()  { sed -n 's/^AUTO_UPDATE_GRUB=//p' "${S}/etc/default/geninitrd" | paste -sd' ' -; }

echo "=== Usterka: update-grub pisze w miejscu ==="
_system; rm -rf "${S}/etc/geninitrd.d"; G
assert_eq "próba kontrolna: bez naszych skryptów stary plik jest nadpisywany" "menu z vmlinuz-7.3.11" "$(cat "${S}.stare")"

echo "=== Obok i jednym krokiem ==="
_system; G
assert_eq "nowe menu jest na miejscu" "0 menu z vmlinuz-7.3.11" "${KOD} $(_menu)"
assert_eq "…a stary plik nietknięty: podmieniony, nie przepisany" "stare menu" "$(cat "${S}.stare")"
assert_eq "najpierw initrd, menu raz i obok, na dysku przed podmianą i po niej" \
    "initrd|menu grub.cfg.next|sync -f grub.cfg.next|sync -f grub.cfg" "$(paste -sd'|' "${S}.log")"
assert_eq "nic po sobie nie zostawia" "grub.cfg" "$(_reszta)"
assert_eq "menu czyta tylko root, jak po grub-mkconfig" "rw-------" "$(file_mode "${S}/boot/grub/grub.cfg")"
G; assert_eq "drugi raz tak samo" "0 menu z vmlinuz-7.3.11 grub.cfg" "${KOD} $(_menu) $(_reszta)"

echo "=== Nieudany zapis zostawia stare menu ==="
for jak in pada puste; do
    _system; MENU="${jak}" G
    assert_eq "grub-mkconfig ${jak}: stare menu, bez resztek; initrd i jądro idą dalej" "0 stare menu grub.cfg" "${KOD} $(_menu) $(_reszta)"
    assert_contains "…i mówi o tym, z radą" "the old one stays" "${WY}"
done
MENU=pada G; assert_contains "powód od grub-mkconfig widać" "Syntax errors are detected" "${WY}"
_system; _atrapa mv <<< 'exit 1'; G; rm "${ATRAPY}/mv"
assert_eq "podmiana się nie udała: stare menu, bez resztek" "0 stare menu grub.cfg" "${KOD} $(_menu) $(_reszta)"
_system; rm -r "${S}/boot/grub"; G
assert_eq "bez GRUB-a nic nie robi" "0 initrd" "${KOD} $(paste -sd'|' "${S}.log")"

echo "=== Ustawienie, które robi miejsce hakowi ==="
_system; G; assert_eq "wyłączone, zanim geninitrd je przeczyta" "false" "$(_auto)"
printf "${USTAWIENIA}" > "${S}/etc/default/geninitrd"; : > "${S}.log"; G
assert_eq "przyjęty plik .new z pakietu: od razu znów wyłączone, menu tylko obok" "false 1" "$(_auto) $(grep -c '^menu' "${S}.log")"
rm "${S}/etc/geninitrd.d/post-install/15-grub-menu.sh"; printf "${USTAWIENIA}" > "${S}/etc/default/geninitrd"; G
assert_eq "właściciel usunął hak: ustawienie zostaje jego, menu pisze update-grub" "true menu z vmlinuz-7.3.11" "$(_auto) $(_menu)"

echo "=== Instalator ==="
_system; rm -r "${S}/etc/geninitrd.d"; ( GENINITRD="${ATRAPY}/geninitrd"; echo stary > "${S}/boot/initrd-7.3.11.img"
    _atrapa dracut <<< ''; sed -i 's#^echo "initrd" .*#&; echo i > "${S}/boot/initrd-7.3.11.img"#' "${ATRAPY}/geninitrd"; initrd_build ) > "${T}/wy" 2>&1 || cat "${T}/wy"
assert_eq "faza initrd wgrywa oba skrypty" "post-install/15-grub-menu.sh pre-install/10-slackware-installer.sh" "$( cd "${S}/etc/geninitrd.d" && find . -type f -perm -u+x | sed 's#^\./##' | sort | paste -sd' ' - )"
assert_eq "…i ustawienie, także generator" "false dracut" "$(_auto) $(sed -n 's/^GENERATOR=//p' "${S}/etc/default/geninitrd")"
hak=$(sed -n 's#^HOOK=.*/post-install/\([0-9]*-[a-z-]*\.sh\)"#\1#p' "${DATA_DIR}/system/hibernation-setup")
assert_eq "kontrola hibernacji czyta menu dopiero po nas" "15-grub-menu.sh ${hak:?}" "$(printf '%s\n' "${hak}" 15-grub-menu.sh | LC_ALL=C sort | paste -sd' ' -)"

finish
