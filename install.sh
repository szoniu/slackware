#!/usr/bin/env bash
# install.sh — Main entry point for the Slackware TUI Installer
#
# Usage:
#   ./install.sh              — Run full installation (TUI wizard + install)
#   ./install.sh --configure  — Run only the TUI wizard (generate config)
#   ./install.sh --install    — Run only the installation (using existing config)
#   ./install.sh --dry-run    — Run wizard + simulate installation
#   ./install.sh __chroot_phase — (Internal) Run chroot phase
#
set -Eeuo pipefail
shopt -s inherit_errexit

# The files written to the target have to be readable there, whatever the shell on
# the live medium is set to. Everything with a secret in it sets 077 for itself.
umask 022

_err_handler() {
    local rc=$1 line=$2 src=$3 func=$4
    # Restore stderr if redirected to log (fd 4 trick from screen_progress)
    if { true >&4; } 2>/dev/null; then exec 2>&4; fi
    echo "[ERR] ${src}:${line} (${func}) exit=${rc}" >&2
    echo "[ERR] ${src}:${line} (${func}) exit=${rc}" >> "${LOG_FILE:-/tmp/slackware-installer.log}" || true
}
trap '_err_handler $? ${LINENO} "${BASH_SOURCE[0]:-?}" "${FUNCNAME[0]:-main}"' ERR

# Mark as the Slackware installer (used by protection.sh)
export _SLACKWARE_INSTALLER=1

# Determine script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export SCRIPT_DIR
export LIB_DIR="${SCRIPT_DIR}/lib"
export TUI_DIR="${SCRIPT_DIR}/tui"
export DATA_DIR="${SCRIPT_DIR}/data"

# --- Source library modules ---
source "${LIB_DIR}/constants.sh"
source "${LIB_DIR}/logging.sh"
source "${LIB_DIR}/utils.sh"
source "${LIB_DIR}/resume.sh"
source "${LIB_DIR}/dialog.sh"
source "${LIB_DIR}/config.sh"
source "${LIB_DIR}/hardware.sh"
source "${LIB_DIR}/livetools.sh"
source "${LIB_DIR}/disk.sh"
source "${LIB_DIR}/pkg.sh"
source "${LIB_DIR}/network.sh"
source "${LIB_DIR}/initrd.sh"
source "${LIB_DIR}/bootloader.sh"
source "${LIB_DIR}/system.sh"
source "${LIB_DIR}/services.sh"
source "${LIB_DIR}/clock.sh"
source "${LIB_DIR}/swap.sh"
source "${LIB_DIR}/hibernation.sh"
source "${LIB_DIR}/luks.sh"
source "${LIB_DIR}/desktop.sh"
source "${LIB_DIR}/snapshots.sh"
source "${LIB_DIR}/chroot.sh"
source "${LIB_DIR}/hooks.sh"
source "${LIB_DIR}/preset.sh"

# --- Source TUI screens ---
source "${TUI_DIR}/welcome.sh"
source "${TUI_DIR}/preset_load.sh"
source "${TUI_DIR}/hw_detect.sh"
source "${TUI_DIR}/wifi_config.sh"
source "${TUI_DIR}/disk_select.sh"
source "${TUI_DIR}/filesystem_select.sh"
source "${TUI_DIR}/swap_config.sh"
source "${TUI_DIR}/network_config.sh"
source "${TUI_DIR}/locale_config.sh"
source "${TUI_DIR}/user_config.sh"
source "${TUI_DIR}/preset_save.sh"
source "${TUI_DIR}/summary.sh"
source "${TUI_DIR}/progress.sh"

# --- Source data files ---
source "${DATA_DIR}/mirrors.sh"

# --- One instance at a time ---
# Two installers share the log, the config and the mount point.
_LOCK_HELD=0
if [[ ${EUID} -eq 0 ]]; then
    : "${LOCK_FILE:=/run/slackware-installer.pid}"
else
    : "${LOCK_FILE:=${TMPDIR:-/tmp}/slackware-installer-${UID}.pid}"
fi

take_lock() {
    local other=""
    if ( set -o noclobber; echo "$$" > "${LOCK_FILE}" ) 2>/dev/null; then
        _LOCK_HELD=1
        return 0
    fi
    read -r other 2>/dev/null < "${LOCK_FILE}" || true
    local cmdline=""
    if [[ "${other}" =~ ^[0-9]+$ ]]; then
        cmdline=$(tr '\0' ' ' 2>/dev/null < "/proc/${other}/cmdline") || cmdline=""
    fi
    if [[ "${cmdline}" == *install.sh* ]]; then
        echo "The installer is already running (process ${other})." >&2
        exit 1
    fi
    # Left by one that was killed
    rm -f "${LOCK_FILE}"
    echo "$$" > "${LOCK_FILE}"
    _LOCK_HELD=1
}

release_lock() {
    if [[ ${_LOCK_HELD} -eq 1 ]]; then rm -f "${LOCK_FILE}"; _LOCK_HELD=0; fi
}

# A dry run keeps everything it would write here
_DRY_DIR=""

# --- Cleanup trap ---
cleanup() {
    local rc=$?

    restore_terminal
    remove_bundled_gum
    pkg_cleanup

    # Restore stderr if it was redirected to log file (fd 4 saved by screen_progress)
    if { true >&4; } 2>/dev/null; then
        exec 2>&4
        exec 4>&-
    fi

    # Only mounts this process made. Looking at the mount point alone, a second
    # `./install.sh --help` took /proc and /dev away from a running installation.
    if [[ "${_CHROOT_MOUNTED:-0}" == "1" ]]; then
        ewarn "Cleaning up mount points..."
        chroot_teardown || true
    fi
    release_all_untouched || true
    if [[ -n "${_DRY_DIR}" ]]; then rm -rf "${_DRY_DIR}"; fi
    if [[ -n "${_DRY_LUKS_OPENED:-}" ]]; then cryptsetup luksClose "${_DRY_LUKS_OPENED}" 2>/dev/null || true; fi
    release_lock

    if [[ ${rc} -ne 0 ]]; then
        eerror "Installer exited with code ${rc}"
        eerror "Log file: ${LOG_FILE}"
    fi
    return ${rc}
}
trap cleanup EXIT
trap 'trap - EXIT; cleanup; exit 130' INT
trap 'trap - EXIT; cleanup; exit 143' TERM

# Partitions that are read-only while they are looked at: cleanup gives them back
UNTOUCHED_LIST=$(mktemp "${TMPDIR:-/tmp}/slackware-untouched.XXXXXX")

# --- Parse arguments ---
MODE="full"
DRY_RUN=0
FORCE=0
NON_INTERACTIVE=0
CONFIG_GIVEN=0
PASSPHRASE_STDIN=0
export DRY_RUN FORCE NON_INTERACTIVE
# Only from the keyboard or --passphrase-stdin. One inherited from the environment
# would be passed on to every program the installer starts.
unset _LUKS_PASSPHRASE
_LUKS_PASSPHRASE=""

usage() {
    cat <<'EOF'
Slackware TUI Installer

Usage:
  install.sh [OPTIONS] [COMMAND]

Commands:
  (default)       Run full installation (wizard + install)
  --configure     Run only the TUI configuration wizard
  --install       Run only the installation phase (requires config)
  --resume        Resume an interrupted installation (looks for it on the disks)
  __chroot_phase  Internal: execute chroot phase

Options:
  --config FILE   Use specified config file
  --dry-run       Simulate installation without destructive operations
  --force         Continue past failed prerequisite checks
  --non-interactive  Abort on any error (no recovery menu)
  --passphrase-stdin  With --non-interactive: read the LUKS passphrase from the
                  first line of standard input
  --help          Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --configure)
            MODE="configure"
            shift
            ;;
        --install)
            MODE="install"
            shift
            ;;
        --resume)
            MODE="resume"
            shift
            ;;
        __chroot_phase)
            MODE="chroot"
            shift
            ;;
        --config)
            if [[ $# -lt 2 ]]; then
                die "--config requires a file argument"
            fi
            CONFIG_FILE="$2"
            CONFIG_GIVEN=1
            shift 2
            ;;
        --dry-run)
            DRY_RUN=1
            shift
            ;;
        --force)
            FORCE=1
            shift
            ;;
        --non-interactive)
            NON_INTERACTIVE=1
            shift
            ;;
        --passphrase-stdin)
            PASSPHRASE_STDIN=1
            shift
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        *)
            eerror "Unknown argument: $1"
            usage
            exit 1
            ;;
    esac
done

if [[ "${MODE}" == "resume" && ${CONFIG_GIVEN} -eq 1 ]]; then
    # --resume writes the config it finds on the disk to CONFIG_FILE
    die "--resume reads the configuration from the disk; it cannot be combined with --config"
fi

if [[ ${PASSPHRASE_STDIN} -eq 1 ]]; then
    [[ "${NON_INTERACTIVE}" == "1" ]] || die "--passphrase-stdin only works together with --non-interactive"
    IFS= read -r _LUKS_PASSPHRASE || true
    # Nothing started later may read what is left of it
    exec < /dev/null
fi

# --- Main functions ---

# run_configuration_wizard — Launch all TUI screens
run_configuration_wizard() {
    if [[ "${MODE}" != "configure" ]]; then assert_phases_implemented; fi
    # Every window fails without one, which reads as "back", and the first screen
    # came up again and again while the log filled the memory of the live medium
    { : > /dev/tty; } 2>/dev/null || \
        die "The wizard needs a terminal (with ssh: ssh -t). Without one: ./install.sh --install --config FILE --non-interactive"
    init_dialog
    luks_forget_passphrase

    register_wizard_screens \
        screen_welcome \
        screen_preset_load \
        screen_hw_detect \
        screen_wifi_config \
        screen_disk_select \
        screen_filesystem_select \
        screen_swap_config \
        screen_network_config \
        screen_locale_config \
        screen_user_config \
        screen_preset_save \
        screen_summary

    run_wizard

    config_save "${CONFIG_FILE}"
    einfo "Configuration complete. Saved to ${CONFIG_FILE}"

    # The wizard always ends with a disk chosen and its erasure confirmed twice,
    # also when it was opened to repair a --resume. From here on this is a new
    # installation; mixing it with checkpoints of the old one would skip phases.
    if [[ "${MODE}" != "configure" ]]; then
        MODE="full"
        RESUME_FOUND_PARTITION=""
        # Once more: the answers may include a feature without code
        assert_phases_implemented
        release_other_target
        checkpoint_clear
    fi
}

# run_chroot_phase — Execute inside chroot (re-invoked by install.sh __chroot_phase)
run_chroot_phase() {
    if [[ "${_IN_CHROOT:-0}" == "1" ]]; then
        _do_chroot_phases
    else
        # Re-invoke ourselves inside chroot. Options go along as arguments: the
        # new process resets their variables before it parses its command line.
        local -a args=(__chroot_phase --config "${CHROOT_INSTALLER_DIR}/$(basename "${CONFIG_FILE}")")
        if [[ "${NON_INTERACTIVE}" == "1" ]]; then args+=(--non-interactive); fi
        chroot_exec "${CHROOT_INSTALLER_DIR}/install.sh" "${args[@]}"
    fi
}

# run_inner_phase — One checkpointed phase inside the chroot, with its hooks
# Usage: run_inner_phase <checkpoint> <function>...
run_inner_phase() {
    local name="$1" step
    shift
    if checkpoint_reached "${name}"; then
        einfo "Skipping ${name} (checkpoint reached)"
        return 0
    fi
    einfo "--- Phase: ${name} ---"
    maybe_exec "before_${name}"
    for step in "$@"; do
        run_step "${step}"
    done
    maybe_exec "after_${name}"
    checkpoint_set "${name}"
}

# step_wanted — does this step belong to what was selected?
# Steps that are not listed in PLANNED_FUNCTIONS belong to every installation.
step_wanted() {
    local entry
    for entry in "${PLANNED_FUNCTIONS[@]}"; do
        if [[ "${entry%%:*}" == "$1" ]]; then
            feature_wanted "${entry##*:}"
            return
        fi
    done
    return 0
}

# run_step — Call one function of a phase; in a dry run only name it
#
# The functions write to /etc of the system they run in. A dry run happens on
# the live medium (or on a developer's machine), where that is the wrong /etc.
run_step() {
    if ! step_wanted "$1"; then
        einfo "Leaving out $1 (not selected)"
        return 0
    fi
    if [[ "${DRY_RUN:-0}" == "1" ]]; then
        if declare -F "$1" >/dev/null; then
            einfo "[DRY-RUN] Would run $1"
        else
            ewarn "[DRY-RUN] $1 is not implemented yet"
        fi
        return 0
    fi
    # assert_phases_implemented has already refused a run with gaps
    declare -F "$1" >/dev/null || die "Internal error: $1 is not implemented"
    "$1"
}

# in_chroot — is / different from the root of PID 1?
# PROC1_ROOT is overridable for tests. Unreadable (not root) counts as "no".
in_chroot() {
    local here outside
    here=$(stat -Lc '%d:%i' / 2>/dev/null) || return 1
    outside=$(stat -Lc '%d:%i' "${PROC1_ROOT:-/proc/1/root}" 2>/dev/null) || return 1
    [[ "${here}" != "${outside}" ]]
}

# _do_chroot_phases — Actual chroot work, in this order on purpose:
#   users first — a failure further on must not leave a system nobody can log
#     into, and desktop files copied later need an existing home directory;
#   initrd after fstab and crypttab, which end up inside it;
#   swap before initrd and GRUB: after hibernation both have to know its place.
_do_chroot_phases() {
    export _IN_CHROOT=1
    einfo "=== Chroot installation phases ==="

    # Not in a phase: --resume may bring a network long after that phase is done, and
    # the file with its key must not stay in /tmp of the installed system
    run_step install_staged_wifi_profile
    run_inner_phase "system_config" system_configure
    run_inner_phase "users"         system_create_users
    run_inner_phase "fstab"         generate_fstab luks_configure_system setup_periodic_trim
    run_inner_phase "swap"          swap_setup hibernation_configure
    run_inner_phase "initrd"        initrd_build verify_luks_discards
    run_inner_phase "bootloader"    bootloader_install
    run_inner_phase "services"      services_enable
    run_inner_phase "desktop"       desktop_install
    run_inner_phase "snapshots"     snapshots_setup
    run_inner_phase "finalize"      hibernation_finish system_finalize

    einfo "=== All chroot phases complete ==="
}

# missing_phase_functions — "function (feature, stage N)" for selected features
# that have no code yet
missing_phase_functions() {
    local entry name stage feature
    for entry in "${PLANNED_FUNCTIONS[@]}"; do
        IFS=: read -r name stage feature <<< "${entry}"
        if feature_wanted "${feature}" && ! declare -F "${name}" >/dev/null; then
            echo "${name} (${feature}, stage ${stage})"
        fi
    done
}

# assert_phases_implemented — Refuse a real installation while phases are missing
#
# Called before the wizard, after it, and wherever a configuration was read: what
# is missing depends on what was selected. Always before anything touches a disk.
# --force does not get around it.
assert_phases_implemented() {
    local missing
    missing=$(missing_phase_functions)
    [[ -z "${missing}" ]] && return 0
    if [[ "${DRY_RUN:-0}" == "1" ]]; then
        ewarn "This installer is not finished - the dry run skips what is missing"
        return 0
    fi
    eerror "This installer is NOT finished yet and will not touch any disk."
    eerror "Missing for this configuration (see docs/plan.md):"
    local line
    while IFS= read -r line; do eerror "  - ${line}"; done <<< "${missing}"
    exit 1
}

# run_post_install — Final steps after chroot
run_post_install() {
    # Nothing to copy, unmount or reboot into
    [[ "${DRY_RUN:-0}" == "1" ]] && return 0

    einfo "=== Post-installation ==="

    # Steps the user chose to skip after a failure. Two records: the outer process
    # (disks, packages) and the chroot each keep their own. Both end up in one
    # file on the installed system.
    local skipped_report="" target_log="${MOUNTPOINT}/var/log"
    local target_skipped="${target_log}/slackware-installer-skipped.log"
    if mountpoint -q "${MOUNTPOINT}" 2>/dev/null; then
        mkdir -p "${target_log}" 2>/dev/null || true
        if [[ -s "${SKIPPED_LOG}" ]]; then cat "${SKIPPED_LOG}" >> "${target_skipped}" || true; fi
        # The outer log lives on tmpfs. A separate file, so it cannot clobber the
        # one written in the chroot.
        cp "${LOG_FILE}" "${target_log}/slackware-installer-outer.log" 2>/dev/null || true
    fi
    skipped_report=$(cat "${SKIPPED_LOG}" "${target_skipped}" 2>/dev/null | cut -f2 | sort -u | sed 's/^/  - /') || true

    # The installer's directory on the target: password hashes, a copy of itself,
    # checkpoints that would make --resume pick up a finished system
    if mountpoint -q "${MOUNTPOINT}" 2>/dev/null; then
        rm -rf "${MOUNTPOINT:?}${TARGET_STATE_DIR:?}"
    fi

    unmount_filesystems

    # It is on the installed system now; the live copy has no more use
    rm -f "${WIFI_PROFILE_STAGE}"

    if [[ -n "${skipped_report}" ]]; then
        ewarn "Some steps were skipped or did not work - see /var/log/slackware-installer-skipped.log on the installed system"
        notify "Installation Incomplete" \
            "SOME STEPS WERE SKIPPED OR DID NOT WORK.\n\n\
The system may be INCOMPLETE - finish these manually\n\
(also in /var/log/slackware-installer-skipped.log there):\n\n\
${skipped_report//$'\n'/\\n}"
    else
        notify "Installation Complete" \
            "Slackware has been successfully installed!\n\n\
You can now reboot into your new system.\n\
Remember to remove the installation media.\n\n\
Log file: ${LOG_FILE}"
    fi

    if [[ "${NON_INTERACTIVE}" != "1" ]] && dialog_yesno "Reboot" "Would you like to reboot now?"; then
        einfo "Rebooting..."
        reboot
    else
        einfo "You can reboot manually when ready."
        einfo "Log file: ${LOG_FILE}"
    fi
}

# preflight_checks — Verify system readiness
preflight_checks() {
    local offline=0
    einfo "Running preflight checks..."

    if [[ "${DRY_RUN}" != "1" ]]; then
        is_root || die "Must run as root"
        is_supported_arch || die "Only x86_64 machines are supported"
        is_efi || die "UEFI boot mode required"
        ! is_efi_32bit || die "This machine has 32-bit UEFI firmware. The installed system would never boot - nothing was changed."
        if is_secure_boot && [[ "${FORCE}" != "1" ]]; then
            die "Secure Boot is on, and Slackware does not start with it. Turn it off in the firmware settings - nothing was changed."
        fi
        ensure_dns
        if ! has_network; then
            pkg_all_on_disk || die "Network connectivity required"
            offline=1
            ewarn "No network - going on with the packages that are already on the disk"
        fi
    fi

    # Sync clock (skip if NTP daemon already running). A wrong clock makes
    # every HTTPS download fail (TLS cert validity window) — so after the
    # best-effort sync we sanity-check the year and warn loudly if it is still
    # implausible instead of letting curl fail cryptically later.
    if [[ "${DRY_RUN}" != "1" ]]; then
        if pgrep -x chronyd &>/dev/null || pgrep -x ntpd &>/dev/null; then
            einfo "NTP daemon already running, clock should be synced"
        elif [[ ${offline} -eq 1 ]]; then
            ewarn "Without a network the clock stays as it is"
        elif command -v chronyc &>/dev/null; then
            # These clients wait for a server for as long as it takes
            timeout 30 chronyc makestep &>/dev/null || timeout 60 chronyd -q &>/dev/null || true
            einfo "Clock synced via chrony"
        elif command -v ntpdate &>/dev/null; then
            timeout 60 ntpdate pool.ntp.org >> "${LOG_FILE}" 2>&1 || ewarn "Could not sync the clock"
        elif command -v ntpd &>/dev/null; then
            timeout 60 ntpd -q -g >> "${LOG_FILE}" 2>&1 || ewarn "Could not sync the clock"
        else
            ewarn "No NTP client found - cannot sync clock automatically"
        fi

        local _year
        _year=$(date -u +%Y 2>/dev/null || echo 0)
        if [[ "${_year}" -lt 2026 ]]; then
            ewarn "System clock looks wrong (year=${_year}). HTTPS downloads"
            ewarn "may fail TLS validation. Set the clock manually:"
            ewarn "date -u MMDDhhmmYYYY"
        fi
    fi

    local missing
    missing=$(missing_live_tools)
    if [[ -n "${missing}" && "${DRY_RUN}" != "1" ]]; then
        install_live_tools "${missing}" || true
        missing=$(missing_live_tools)
    fi
    if [[ -n "${missing}" ]]; then
        eerror "This live medium lacks tools the installation needs:"
        eerror "  ${missing//$'\n'/ }"
        if [[ "${DRY_RUN}" != "1" ]]; then
            die "Install them with the live medium's package manager, then run ./install.sh --install. No disk was changed."
        fi
    fi

    # Last question before the disk: can packages be downloaded and verified here?
    if [[ "${DRY_RUN}" != "1" ]]; then pkg_probe; fi

    einfo "Preflight checks passed"
}

# offer_network — Wi-Fi for --install and --resume, which skip the wizard
#
# After a power cut the live medium has forgotten the network, and a laptop may have
# no other. Going back from the screen means another try, three at the most.
offer_network() {
    local _
    if [[ "${NON_INTERACTIVE}" == "1" || "${DRY_RUN}" == "1" ]]; then return 0; fi
    { true >/dev/tty; } 2>/dev/null || return 0    # nobody to ask
    # A cable with no working name server is a network, too
    ensure_dns || true
    for _ in 1 2 3; do
        if screen_wifi_config; then return 0; fi
        # Without a card there is nothing to try again
        [[ -n "$(_wifi_list_interfaces)" ]] || return 0
    done
}

# _adopt_found_installation — Tie the recovered settings to this boot, or stop
#
# The copies --resume brings to the live medium name devices as they were when the
# installation started. Left there after a refusal, the next --install would take
# them for its own progress and go on with whatever has those names now.
_adopt_found_installation() {
    if ! rebase_on_found_partition; then
        rm -rf "${CONFIG_FILE}" "${CHECKPOINT_DIR}"
        die "The recovered settings do not match ${RESUME_FOUND_PARTITION}. Nothing was changed. To install from scratch, run without --resume."
    fi
    config_save "${CONFIG_FILE}"
}

# --- Entry point ---
main() {
    # The chroot phase must log somewhere that survives a reboot: /tmp is
    # tmpfs, so after a crash + reboot + --resume there was NO log left —
    # precisely when it is needed most. /var/log is on the target filesystem.
    if [[ "${MODE}" == "chroot" && "${DRY_RUN:-0}" != "1" ]]; then
        LOG_FILE="/var/log/slackware-installer.log"
        LOG_APPEND=1
        SKIPPED_LOG="/var/log/slackware-installer-skipped.log"
    elif [[ "${MODE}" == "resume" ]]; then
        LOG_APPEND=1
    fi

    # The outer process exports CHECKPOINT_DIR as seen from the live medium
    # (/mnt/slackware/tmp/...). Inherited in here, it put the inner checkpoints
    # into a nested /mnt/slackware/mnt/slackware/... on the target, where
    # neither the outer process nor --resume ever looked (void#36, gentoo#12).
    if [[ "${MODE}" == "chroot" ]]; then
        CHECKPOINT_DIR="${CHECKPOINT_DIR_SUFFIX}"
        export CHECKPOINT_DIR
    fi

    if [[ "${MODE}" != "chroot" ]]; then take_lock; fi

    # A dry run must not touch the checkpoints, the config or the mount point of a
    # real installation, not even one that was interrupted.
    if [[ "${DRY_RUN}" == "1" ]]; then
        _DRY_DIR=$(mktemp -d "${TMPDIR:-/tmp}/slackware-dry-run.XXXXXX")
        MOUNTPOINT="${_DRY_DIR}/target"
        CHECKPOINT_DIR="${_DRY_DIR}/checkpoints"
        SKIPPED_LOG="${_DRY_DIR}/skipped.log"
        if [[ "${MODE}" == "full" || "${MODE}" == "resume" ]]; then CONFIG_FILE="${_DRY_DIR}/config"; fi
    fi

    init_logging

    einfo "========================================="
    einfo "${INSTALLER_NAME} v${INSTALLER_VERSION}"
    einfo "========================================="
    einfo "Mode: ${MODE}"
    [[ "${DRY_RUN}" == "1" ]] && ewarn "DRY-RUN mode enabled"

    case "${MODE}" in
        full)
            run_configuration_wizard
            screen_progress
            run_post_install
            ;;
        configure)
            run_configuration_wizard
            ;;
        install)
            config_load "${CONFIG_FILE}"
            assert_phases_implemented
            deserialize_detected_oses
            init_dialog
            offer_network
            screen_progress
            run_post_install
            ;;
        resume)
            local resume_rc=0
            # First, because an encrypted disk needs its passphrase
            init_dialog
            offer_network
            try_resume_from_disk || resume_rc=$?

            case ${resume_rc} in
                0)
                    # Config + checkpoints recovered
                    config_load "${CONFIG_FILE}"
                    assert_phases_implemented
                    _adopt_found_installation
                    deserialize_detected_oses

                    local completed_list
                    completed_list=$(completed_checkpoints)
                    notify "Resume: Data Recovered" \
                        "Found previous installation on ${RESUME_FOUND_PARTITION}.\n\nDisk: ${TARGET_DISK}\nHostname: ${HOSTNAME:-?}\nUser: ${USERNAME:-?}\n\nRecovered checkpoints:\n\n${completed_list}\nResuming installation..."

                    screen_progress
                    run_post_install
                    ;;
                1)
                    # Only checkpoints, no config — try inference from partition
                    local infer_rc=0
                    infer_config_from_partition "${RESUME_FOUND_PARTITION}" "${RESUME_FOUND_FSTYPE}" || infer_rc=$?

                    if [[ ${infer_rc} -eq 0 ]]; then
                        assert_phases_implemented
                        # fstab may name devices as they were on another boot
                        _adopt_found_installation

                        local inferred_summary=""
                        inferred_summary+="Partition: ${ROOT_PARTITION:-?}\n"
                        inferred_summary+="Disk: ${TARGET_DISK:-?}\n"
                        inferred_summary+="Filesystem: ${FILESYSTEM:-?}\n"
                        inferred_summary+="ESP: ${ESP_PARTITION:-?}\n"
                        [[ -n "${HOSTNAME:-}" ]] && inferred_summary+="Hostname: ${HOSTNAME}\n"
                        [[ -n "${TIMEZONE:-}" ]] && inferred_summary+="Timezone: ${TIMEZONE}\n"
                        [[ -n "${LOCALE:-}" ]] && inferred_summary+="Locale: ${LOCALE}\n"

                        local completed_list
                        completed_list=$(completed_checkpoints)
                        notify "Resume: Config Inferred" \
                            "Found checkpoints on ${RESUME_FOUND_PARTITION} (no config file).\n\nInferred configuration:\n${inferred_summary}\nCompleted phases:\n${completed_list}\nResuming installation..."

                        screen_progress
                        run_post_install
                    else
                        # Partial inference — pre-filled wizard
                        notify "Resume: Partial Recovery" \
                            "Found checkpoints on ${RESUME_FOUND_PARTITION} but could not work out the configuration, so this installation cannot be continued.\n\nThe wizard will start a NEW installation (some fields are pre-filled). Nothing is erased until you confirm it there."

                        run_configuration_wizard
                        screen_progress
                        run_post_install
                    fi
                    ;;
                2)
                    # Nothing found — fall back to full mode
                    assert_phases_implemented
                    notify "Resume: Nothing Found" \
                        "No previous installation data found on any partition.\n\nStarting full installation."

                    run_configuration_wizard
                    screen_progress
                    run_post_install
                    ;;
                3)
                    # A new installation offered here would be a guess: the
                    # interrupted one may well be behind the passphrase, or on what
                    # could not be mounted
                    [[ -z "${RESUME_UNREADABLE:-}" ]] || \
                        die "These partitions could not be examined, the interrupted installation may be on one of them: ${RESUME_UNREADABLE}.${RESUME_LOCKED:+ Not unlocked: ${RESUME_LOCKED}.} Nothing was changed. Close whatever uses them and run --resume again, or ./install.sh to install from scratch."
                    command -v cryptsetup >/dev/null 2>&1 || \
                        die "Encrypted partitions were found (${RESUME_LOCKED}), but this live medium has no cryptsetup to open them. Nothing was changed. Install cryptsetup and run --resume again."
                    die "No interrupted installation on the unencrypted partitions, and these encrypted ones were not unlocked: ${RESUME_LOCKED}. Nothing was changed. Run --resume again with the passphrase, or ./install.sh to install from scratch."
                    ;;
            esac
            ;;
        chroot)
            # The phases below rewrite /etc and the boot loader of whatever / is
            if [[ "${DRY_RUN}" != "1" ]] && ! in_chroot; then
                die "__chroot_phase is internal and must run inside the target's chroot - nothing was changed"
            fi
            export _IN_CHROOT=1
            config_load "${CONFIG_FILE}"
            assert_phases_implemented
            deserialize_detected_oses
            _do_chroot_phases
            ;;
        *)
            die "Unknown mode: ${MODE}"
            ;;
    esac

    einfo "Done."
}

main "$@"
