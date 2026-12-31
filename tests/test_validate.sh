#!/usr/bin/env bash
# tests/test_validate.sh — validate_config i bramka przed zapisem na dysk
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs

set_valid_config() {
    export TARGET_DISK="/dev/sda" PARTITION_SCHEME="auto" FILESYSTEM="ext4" SWAP_TYPE="zram"
    export HOSTNAME="slackbox" TIMEZONE="Europe/Warsaw" LOCALE="pl_PL.UTF-8" KEYMAP="pl"
    export USERNAME="user" ROOT_PASSWORD_HASH='$6$salt$hash' USER_PASSWORD_HASH='$6$salt$hash'
}
clear_config() {
    local v
    for v in "${CONFIG_VARS[@]}"; do unset "${v}"; done
    LUKS_NAME="cryptroot"
}

# _errors [ZMIENNA=wartość...] — błędy dla poprawnej konfiguracji z podmianami.
# "ZMIENNA-" kasuje zmienną. Pusty wynik = konfiguracja przyjęta.
_errors() {
    ( clear_config; set_valid_config
      local a
      for a in "$@"; do
          if [[ "${a}" == *- && "${a}" != *=* ]]; then unset "${a%-}"; else export "${a?}"; fi
      done
      local rc=0 out
      out=$(validate_config "${VMODE:-full}") || rc=$?
      # kod wyjścia i treść muszą mówić to samo
      if [[ ${rc} -eq 0 && -n "${out}" ]] || [[ ${rc} -ne 0 && -z "${out}" ]]; then echo "NIESPÓJNE"; fi
      printf '%s' "${out}" )
}
_ok()  { local d="$1"; shift; assert_eq "przyjęte: ${d}" "" "$(_errors "$@")"; }
_bad() { local d="$1" n="$2"; shift 2; assert_contains "odrzucone: ${d}" "${n}" "$(_errors "$@")"; }

echo "=== Konfiguracja poprawna ==="
_ok "ext4"
_ok "btrfs bez podanego układu (domyślny)" FILESYSTEM=btrfs
_ok "btrfs z migawkami i LUKS przed partycjonowaniem" FILESYSTEM=btrfs ENABLE_SNAPSHOTS=yes LUKS_ENABLED=yes

echo "=== Pola wymagane ==="
for f in TARGET_DISK FILESYSTEM HOSTNAME TIMEZONE LOCALE USERNAME ROOT_PASSWORD_HASH USER_PASSWORD_HASH; do
    _bad "brak ${f}" "${f} is required" "${f}-"
done

echo "=== Tylko cały dysk (dual-boot i tryb ręczny poza zakresem) ==="
# Preset z void z dual-bootem nie może skończyć się skasowaniem całego dysku.
_bad "dual-boot" "PARTITION_SCHEME='dual-boot'" PARTITION_SCHEME=dual-boot
_bad "manual" "PARTITION_SCHEME='manual'" PARTITION_SCHEME=manual
_ok "schemat nieustawiony znaczy cały dysk" PARTITION_SCHEME-
printf "PARTITION_SCHEME='dual-boot'\nESP_REUSE='yes'\n" > "${T}/void.conf"
assert_contains "preset z void z dual-bootem: schemat dociera do walidacji i jest odrzucony" "only auto" \
    "$(clear_config; set_valid_config; preset_import "${T}/void.conf" 2>/dev/null; validate_config || true)"

echo "=== Wartości i formaty ==="
_bad "system plików" "FILESYSTEM='zfs'" FILESYSTEM=zfs
_bad "wymiana" "SWAP_TYPE='x'" SWAP_TYPE=x
_bad "zestaw pakietów" "PACKAGE_SET" PACKAGE_SET=duzy
_bad "tak/nie" "ENABLE_SNAPSHOTS" ENABLE_SNAPSHOTS=1
_bad "nazwa hosta z myślnikiem na początku" "HOSTNAME" HOSTNAME=-zle
_ok  "nazwa hosta z myślnikiem w środku" HOSTNAME=moj-host
_bad "język bez podkreślenia" "LOCALE" LOCALE=plPL.UTF-8
_bad "język bez UTF-8" "LOCALE" LOCALE=pl_PL
_bad "strefa z wyjściem w górę" "TIMEZONE" TIMEZONE=../../etc/shadow
_ok  "strefa trzyczłonowa" TIMEZONE=America/Argentina/Buenos_Aires
_bad "klawiatura ze spacją" "KEYMAP" "KEYMAP=pl; id"
_bad "użytkownik root" "system account" USERNAME=root
_bad "nazwa konta systemowego" "system account" USERNAME=games
_bad "użytkownik wielką literą" "USERNAME" USERNAME=Jan
_bad "użytkownik ze ścieżką" "USERNAME" USERNAME=../x
# Przy angielskim języku live ISO bash zalicza "ł" do [a-z], a useradd nie
if locale -a 2>/dev/null | grep -ix 'en_US.utf-\?8' >/dev/null; then
    _bad "polska litera w nazwie, język angielski" "USERNAME" USERNAME=łukasz LC_ALL=en_US.UTF-8
    _bad "…i w nazwie komputera" "HOSTNAME" HOSTNAME=łódź LC_ALL=en_US.UTF-8
fi
# chpasswd czyta linie "konto:hash": znak końca linii ustawiłby hasło innego konta
_bad "hash z drugą linią" "USER_PASSWORD_HASH" $'USER_PASSWORD_HASH=$6$a$b\nroot:$6$c$d'
_bad "hash z dwukropkiem" "ROOT_PASSWORD_HASH" 'ROOT_PASSWORD_HASH=$6$a:b'
_bad "dwukropek w pełnym imieniu" "USER_FULLNAME" USER_FULLNAME=a:b
_ok  "polskie znaki w pełnym imieniu" "USER_FULLNAME=Żaneta Łoś"
_bad "serwer ftp" "MIRROR_URL" MIRROR_URL=ftp://example.org/slackware
_bad "adres serwera z cudzysłowem" "MIRROR_URL" 'MIRROR_URL=https://example.org/x"y'
_bad "adres serwera z ukośnikiem wstecznym" "MIRROR_URL" 'MIRROR_URL=https://example.org/x\y'
_ok  "serwer http (podniesiony do https)" MIRROR_URL=http://example.org/slackware
assert_eq "slackware_mirror podnosi do https i zdejmuje ukośnik" "https://example.org/s" \
    "$(MIRROR_URL=http://example.org/s/ slackware_mirror 2>/dev/null)"
_bad "plik wymiany bez rozmiaru" "SWAP_SIZE_MIB" SWAP_TYPE=file
_bad "partycja wymiany z rozmiarem 0" "SWAP_SIZE_MIB" SWAP_TYPE=partition SWAP_SIZE_MIB=0
_ok  "partycja wymiany z rozmiarem" SWAP_TYPE=partition SWAP_SIZE_MIB=4096
export PROC_MEMINFO="${T}/meminfo"; echo "MemTotal: 16079872 kB" > "${PROC_MEMINFO}"    # 15703 MiB
_bad "hibernacja: coś innego niż tak i nie" "HIBERNATION='1'" HIBERNATION=1
_bad "hibernacja z zram" "requires a swap file or a swap partition, SWAP_TYPE is 'zram'" HIBERNATION=yes
_bad "hibernacja bez wymiany" "SWAP_TYPE is 'none'" HIBERNATION=yes SWAP_TYPE=none
_bad "hibernacja z wymianą mniejszą od pamięci" "SWAP_SIZE_MIB is 8192, the memory 15703 MiB" HIBERNATION=yes SWAP_TYPE=file SWAP_SIZE_MIB=8192
_ok  "hibernacja z wymianą jak pamięć" HIBERNATION=yes SWAP_TYPE=partition SWAP_SIZE_MIB=16384
_ok  "mała wymiana bez hibernacji" HIBERNATION=no SWAP_TYPE=file SWAP_SIZE_MIB=2048
for t in partition file; do
    _bad "wymiana (${t}) z rozmiarem w bajtach zamiast w MiB" "a number of MiB" SWAP_TYPE=${t} SWAP_SIZE_MIB=4294967296
done

echo "=== Układ btrfs i migawki ==="
_bad "nieparzysta liczba pól" "pairs" FILESYSTEM=btrfs BTRFS_SUBVOLUMES=@:/:@home
_bad "root nie na @" "has to be @:/" FILESYSTEM=btrfs BTRFS_SUBVOLUMES=@root:/:@home:/home
_bad "/var osobno: baza pakietów nie cofnie się z systemem" "package database" FILESYSTEM=btrfs BTRFS_SUBVOLUMES=@:/:@var:/var
_bad "/var/lib tak samo" "package database" FILESYSTEM=btrfs BTRFS_SUBVOLUMES=@:/:@vl:/var/lib
for m in /../../etc /home/../var /./var /var/ //var /home/..; do
    _bad "punkt montowania ${m}" "bad name or mount point" FILESYSTEM=btrfs "BTRFS_SUBVOLUMES=@:/:@x:${m}"
done
_bad "subwolumin o nazwie .." "bad name or mount point" FILESYSTEM=btrfs BTRFS_SUBVOLUMES=@:/:..:/home
_ok  "/.snapshots z kropką na początku" FILESYSTEM=btrfs BTRFS_SUBVOLUMES=@:/:@snapshots:/.snapshots
_bad "dwukropek na końcu układu" "name:mountpoint pairs" FILESYSTEM=btrfs BTRFS_SUBVOLUMES=@:/:@home:/home:
_ok  "/var/log osobno" FILESYSTEM=btrfs BTRFS_SUBVOLUMES=@:/:@log:/var/log
_ok  "jawnie bez subwolumenów" FILESYSTEM=btrfs BTRFS_SUBVOLUMES=
_bad "migawki bez btrfs" "FILESYSTEM=btrfs" ENABLE_SNAPSHOTS=yes
_bad "migawki bez @snapshots" "@snapshots" FILESYSTEM=btrfs ENABLE_SNAPSHOTS=yes BTRFS_SUBVOLUMES=@:/
_bad "@snapshots zamontowane gdzie indziej" "@snapshots:/.snapshots" FILESYSTEM=btrfs ENABLE_SNAPSHOTS=yes BTRFS_SUBVOLUMES=@:/:@snapshots:/srv
for m in /boot /usr /usr/lib64 /etc /lib; do
    _bad "migawki, a ${m} osobno: nie byłoby go w migawce" "${m} has a subvolume of its own" FILESYSTEM=btrfs ENABLE_SNAPSHOTS=yes "BTRFS_SUBVOLUMES=@:/:@snapshots:/.snapshots:@x:${m}"
done
_ok  "/usr/local i /srv osobno, z migawkami" FILESYSTEM=btrfs ENABLE_SNAPSHOTS=yes BTRFS_SUBVOLUMES=@:/:@snapshots:/.snapshots:@l:/usr/local:@s:/srv
_ok  "/boot osobno bez migawek" FILESYSTEM=btrfs ENABLE_SNAPSHOTS=no BTRFS_SUBVOLUMES=@:/:@b:/boot
_ok  "migawki z plikiem wymiany (ma własny subwolumen)" FILESYSTEM=btrfs ENABLE_SNAPSHOTS=yes SWAP_TYPE=file SWAP_SIZE_MIB=4096

echo "=== Dysk ==="
_bad "nieistniejące urządzenie" "does not exist" DRY_RUN=0 TARGET_DISK=/dev/nie-ma
_ok  "próba na sucho nie sprawdza urządzeń" DRY_RUN=1 TARGET_DISK=/dev/nie-ma
REAL_DEV=$(lsblk -dnpo NAME 2>/dev/null | head -1 || true)
if [[ -b "${REAL_DEV}" ]]; then
    disk_size_bytes() { echo "${FAKE_BYTES}"; }
    disk_problem() { echo "${FAKE_PROBLEM:-}"; }
    export FAKE_BYTES=39999999999
    _bad "dysk poniżej 40 GB" "too small" DRY_RUN=0 "TARGET_DISK=${REAL_DEV}"
    _ok  "mały dysk przy krótkiej liście pakietów (testy)" DRY_RUN=0 "TARGET_DISK=${REAL_DEV}" PACKAGE_SET=minimal
    FAKE_BYTES=40018599936
    _ok  "dysk sprzedawany jako 40 GB" DRY_RUN=0 "TARGET_DISK=${REAL_DEV}"
    # Te same 40 GB: miejsce zjada wymiana, a ext4 nie kompresuje
    M=(DRY_RUN=0 "TARGET_DISK=${REAL_DEV}")
    _ok  "40 GB: ext4 bez wymiany" "${M[@]}" FILESYSTEM=ext4 SWAP_TYPE=zram
    _bad "40 GB: ext4 z partycją wymiany 4 GiB" "GiB are left for the system on ext4" "${M[@]}" FILESYSTEM=ext4 SWAP_TYPE=partition SWAP_SIZE_MIB=4096
    _bad "…z plikiem wymiany tak samo" "GiB are left for the system on xfs" "${M[@]}" FILESYSTEM=xfs SWAP_TYPE=file SWAP_SIZE_MIB=4096
    _ok  "40 GB: btrfs z wymianą 4 GiB" "${M[@]}" FILESYSTEM=btrfs SWAP_TYPE=file SWAP_SIZE_MIB=4096
    _bad "40 GB: btrfs z wymianą 16 GiB" "GiB are left for the system on btrfs" "${M[@]}" FILESYSTEM=btrfs SWAP_TYPE=file SWAP_SIZE_MIB=16384
    _ok  "krótka lista mieści się zawsze" "${M[@]}" FILESYSTEM=ext4 SWAP_TYPE=partition SWAP_SIZE_MIB=16384 PACKAGE_SET=minimal
    _bad "dysk, na którym nie wolno instalować" "is not a whole disk" DRY_RUN=0 "TARGET_DISK=${REAL_DEV}" "FAKE_PROBLEM=is not a whole disk"
else
    echo "  POMINIĘTE: brak urządzenia blokowego"
fi

out=$(_errors TARGET_DISK- FILESYSTEM=zfs HOSTNAME=-x)
assert_eq "wszystkie błędy naraz" "3" "$(grep -c '^- ' <<< "${out}")"

echo "=== Wznowienie: rozmiar wymiany potrzebny tylko do jej utworzenia ==="
checkpoint_reached() { [[ "$1" == "disks" ]]; }
assert_eq "partycja już istnieje" "" "$(VMODE=resume _errors SWAP_TYPE=partition)"
assert_contains "pliku jeszcze nie ma" "SWAP_SIZE_MIB" "$(VMODE=resume _errors SWAP_TYPE=file)"
source "${LIB_DIR}/utils.sh"

echo ""
echo "=== void#27: the gate on entry points that skip the summary ==="

# validate_config gained a mode argument. "resume" drops ONLY the account
# fields, which an inferred config cannot recover; everything else still bites.
clear_config
set_valid_config
export USERNAME="" ROOT_PASSWORD_HASH="" USER_PASSWORD_HASH=""

rc=0
output=$(validate_config) || rc=$?
assert_eq "full mode still demands the account fields" "1" "${rc}"
assert_contains "…and names USERNAME" "USERNAME is required" "${output}"

# The relaxation is keyed on the checkpoint, not on the mode: an inferred
# resume whose users phase already ran has accounts on disk that nothing can
# read back, so demanding them would break the recovery path.
checkpoint_reached() { [[ "$1" == "users" ]]; }
rc=0
output=$(validate_config resume) || rc=$?
assert_eq "resume mode accepts an inferred config once the users phase is done" "0" "${rc}"
source "${LIB_DIR}/utils.sh"

# The dangerous half must survive the relaxation, or the mode would be a hole
# rather than a concession: these are the values that steer a destructive phase.
export FILESYSTEM="reiserfs"
rc=0
output=$(validate_config resume) || rc=$?
assert_eq "resume mode still rejects a bad filesystem" "1" "${rc}"
assert_contains "…naming the enum" "FILESYSTEM='reiserfs'" "${output}"

clear_config
set_valid_config
export USERNAME="" ROOT_PASSWORD_HASH="" USER_PASSWORD_HASH=""
export LUKS_ENABLED="no" LUKS_ALLOW_DISCARDS="yes"
rc=0
output=$(validate_config resume) || rc=$?
assert_eq "resume mode still rejects a stale TRIM opt-in" "1" "${rc}"

clear_config
set_valid_config
export ENABLE_SNAPSHOTS="yes" FILESYSTEM="ext4"
export USERNAME="" ROOT_PASSWORD_HASH="" USER_PASSWORD_HASH=""
rc=0
output=$(validate_config resume) || rc=$?
assert_eq "resume mode still rejects snapshots without btrfs" "1" "${rc}"

echo ""
echo "=== …and the gate runs BEFORE anything touches the disk ==="

# Assert on the EFFECT, not on the presence of a call in the source: stub the
# first two disk-touching steps of screen_progress so they leave a trace, then
# check the trace. A mutation that drops validate_config_gate from progress.sh
# turns the first assertion red.
TRACE="${T}/trace"

_run_progress_with_stubs() {
    # Subshell: validate_config_gate dies via exit, and the positive case bails
    # out with a distinctive code once it is past the gate.
    (
        source "${SCRIPT_DIR}/tui/progress.sh"

        mount_filesystems()        { echo "mount" >> "${TRACE}"; return 0; }
        luks_open_for_resume()     { echo "luks" >> "${TRACE}"; return 0; }
        mountpoint()               { return 1; }
        checkpoint_reached()       {
            [[ "${_TEST_USERS_DONE:-0}" == "1" && "$1" == "users" ]]
        }
        _detect_and_handle_resume(){ echo "phases" >> "${TRACE}"; exit 99; }

        screen_progress
    ) >/dev/null 2>&1
}

clear_config
set_valid_config
export NON_INTERACTIVE=1 MODE="install" FILESYSTEM="reiserfs"
: > "${TRACE}"
rc=0
_run_progress_with_stubs || rc=$?
assert_eq "an invalid --install config aborts screen_progress" "1" "${rc}"
assert_eq "…having touched nothing on the disk" "" "$(cat "${TRACE}")"

# Control: the same harness must reach the disk steps when the config is sane,
# otherwise the assertion above would pass for the wrong reason.
clear_config
set_valid_config
export NON_INTERACTIVE=1 MODE="install"
: > "${TRACE}"
rc=0
_run_progress_with_stubs || rc=$?
assert_eq "a valid config gets past the gate" "99" "${rc}"
assert_contains "…and reaches the phase runner" "phases" "$(cat "${TRACE}")"

# The inferred --resume path is the one that would break if the gate demanded
# account fields: same empty accounts, and it must still get through.
clear_config
set_valid_config
export NON_INTERACTIVE=1 MODE="resume"
export USERNAME="" ROOT_PASSWORD_HASH="" USER_PASSWORD_HASH=""
export _TEST_USERS_DONE=1
: > "${TRACE}"
rc=0
_run_progress_with_stubs || rc=$?
assert_eq "an inferred --resume config past the users phase is not blocked" "99" "${rc}"
unset _TEST_USERS_DONE

rm -f "${TRACE}"
unset NON_INTERACTIVE MODE

echo ""
echo "=== Blockers found by review of this PR ==="

# (1) LUKS_PARTITION is assigned by disk_plan_auto, which runs
# from disk_execute_plan — AFTER every caller of validate_config, the summary
# screen included. Demanding it unconditionally rejected every fresh encrypted
# install at the summary screen, with no way forward but hand-editing a file.
clear_config
set_valid_config
export LUKS_ENABLED="yes" LUKS_PARTITION="" ROOT_PARTITION=""
rc=0
output=$(validate_config) || rc=$?
assert_eq "a fresh LUKS install passes before the disks phase assigns LUKS_PARTITION" "0" "${rc}"

# …and the check still bites once the plan HAS run: a mapper root with no raw
# partition recorded leaves crypttab and the GRUB cmdline with no UUID.
export ROOT_PARTITION="/dev/mapper/cryptroot"
rc=0
output=$(validate_config) || rc=$?
assert_eq "…but an empty LUKS_PARTITION under a mapper root is still rejected" "1" "${rc}"
assert_contains "…naming the field" "LUKS_PARTITION is empty" "${output}"

echo ""
echo "=== Relaxation keys on the phase, not on MODE ==="

# A resume that crashed BEFORE the users phase must still carry account
# fields: without them the install finishes with no root password and no user,
# i.e. a system nobody can log into. Keying on MODE alone let that through.
clear_config
set_valid_config
export USERNAME="" ROOT_PASSWORD_HASH="" USER_PASSWORD_HASH=""

checkpoint_reached() { return 1; }   # nothing completed yet
rc=0
output=$(validate_config resume) || rc=$?
assert_eq "resume before the users phase still demands the accounts" "1" "${rc}"
assert_contains "…naming USERNAME" "USERNAME is required" "${output}"

checkpoint_reached() { [[ "$1" == "users" ]]; }   # users already done
rc=0
output=$(validate_config resume) || rc=$?
assert_eq "resume after the users phase does not" "0" "${rc}"

# The same mechanism must not leak into a fresh install: full mode ignores
# checkpoints entirely, or a stale checkpoint would waive a real requirement.
rc=0
output=$(validate_config) || rc=$?
assert_eq "full mode ignores checkpoints and demands the accounts" "1" "${rc}"
source "${LIB_DIR}/utils.sh"

echo ""
echo "=== Both directions of the mode switch in the gate ==="

# Neither direction was covered: a gate that ignored MODE and one that forced
# resume everywhere both passed the original tests.
clear_config
set_valid_config
export NON_INTERACTIVE=1 MODE="resume" FILESYSTEM="reiserfs"
: > "${TRACE}"
rc=0
_run_progress_with_stubs || rc=$?
assert_eq "a bad enum is stopped on the --resume path too" "1" "${rc}"
assert_eq "…before the disk is touched" "" "$(cat "${TRACE}")"

clear_config
set_valid_config
export NON_INTERACTIVE=1 MODE="install"
export USERNAME="" ROOT_PASSWORD_HASH="" USER_PASSWORD_HASH=""
: > "${TRACE}"
rc=0
_run_progress_with_stubs || rc=$?
assert_eq "--install is NOT relaxed: missing accounts abort it" "1" "${rc}"
assert_eq "…before the disk is touched" "" "$(cat "${TRACE}")"

rm -f "${TRACE}"
unset NON_INTERACTIVE MODE

echo ""
echo "=== The interactive half of the gate ==="

# Everything above runs with NON_INTERACTIVE=1, so the msgbox -> wizard ->
# re-validate branch was never executed once. It is the branch a person meets
# mid-recovery, which makes it the worst one to leave unexercised.
GATE_TRACE="${T}/gate"

_run_gate_interactive() {
    # $1 — answer to "open the wizard?" (0 = yes), $2 — does the wizard fix it?
    local answer="$1" wizard_fixes="$2"
    : > "${GATE_TRACE}"
    (
        dialog_msgbox() { printf 'msgbox:%s\n' "$2" >> "${GATE_TRACE}"; return 0; }
        dialog_yesno()  { echo "yesno" >> "${GATE_TRACE}"; return "${answer}"; }
        run_configuration_wizard() {
            echo "wizard" >> "${GATE_TRACE}"
            if [[ "${wizard_fixes}" == "1" ]]; then
                FILESYSTEM="ext4"; SWAP_TYPE="zram"
                export FILESYSTEM SWAP_TYPE
            fi
            return 0
        }
        validate_config_gate
    ) >/dev/null 2>&1
}

clear_config
set_valid_config
unset NON_INTERACTIVE
# TWO errors on purpose: with a single-line list there is no difference
# between real and literal newlines, so the rendering assertion below would
# pass either way.
export MODE="install" FILESYSTEM="reiserfs" SWAP_TYPE="zen"

rc=0
_run_gate_interactive 0 1 || rc=$?
assert_eq "the wizard fixes the config and the gate lets the install continue" "0" "${rc}"
assert_contains "…after showing the errors" "msgbox:" "$(cat "${GATE_TRACE}")"
assert_contains "…and running the wizard" "wizard" "$(cat "${GATE_TRACE}")"

# The error list must arrive as separate lines, not one run-on paragraph:
# dialog collapses embedded newlines, so the gate has to hand it literal \n.
# The stub writes the msgbox text with a single printf, so a REAL newline
# inside it shows up as an orphan line starting with "- ". Zero of those means
# the gate handed dialog literal \n sequences, which is what dialog expands;
# asserting on the presence of "\n- " would not work — the surrounding
# template already contains one.
assert_eq "the error list is passed as literal newlines dialog will expand" "0" \
    "$(grep -c '^- ' "${GATE_TRACE}" || true)"
assert_contains "…with the failing field named" "FILESYSTEM='reiserfs'" "$(cat "${GATE_TRACE}")"

clear_config
set_valid_config
export MODE="install" FILESYSTEM="reiserfs"
rc=0
_run_gate_interactive 1 1 || rc=$?
assert_eq "declining the wizard aborts instead of installing anyway" "1" "${rc}"

clear_config
set_valid_config
export MODE="install" FILESYSTEM="reiserfs"
rc=0
_run_gate_interactive 0 0 || rc=$?
assert_eq "a wizard that did not fix the config still aborts" "1" "${rc}"

rm -f "${GATE_TRACE}"
unset MODE
export NON_INTERACTIVE=1

finish
