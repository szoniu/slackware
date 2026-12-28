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

_err_handler() {
    local rc=$1 line=$2 src=$3 func=$4
    # Restore stderr if redirected to log (fd 4 trick from screen_progress)
    if { true >&4; } 2>/dev/null; then exec 2>&4; fi
    echo "[ERR] ${src}:${line} (${func}) exit=${rc}" >&2
    echo "[ERR] ${src}:${line} (${func}) exit=${rc}" >> "${LOG_FILE:-/tmp/slackware-installer.log}"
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
source "${LIB_DIR}/disk.sh"
source "${LIB_DIR}/network.sh"
source "${LIB_DIR}/bootloader.sh"
source "${LIB_DIR}/system.sh"
source "${LIB_DIR}/swap.sh"
source "${LIB_DIR}/luks.sh"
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
source "${TUI_DIR}/desktop_select.sh"
source "${TUI_DIR}/user_config.sh"
source "${TUI_DIR}/preset_save.sh"
source "${TUI_DIR}/summary.sh"
source "${TUI_DIR}/progress.sh"

# --- Source data files ---
source "${DATA_DIR}/mirrors.sh"

# --- Cleanup trap ---
cleanup() {
    local rc=$?

    # Restore terminal echo (gum backend may disable it)
    stty echo </dev/tty 2>/dev/null || true

    remove_bundled_gum

    # Restore stderr if it was redirected to log file (fd 4 saved by screen_progress)
    if { true >&4; } 2>/dev/null; then
        exec 2>&4
        exec 4>&-
    fi

    if [[ "${_IN_CHROOT:-0}" != "1" ]]; then
        # Only do cleanup in outer process
        if mountpoint -q "${MOUNTPOINT}/proc" 2>/dev/null; then
            ewarn "Cleaning up mount points..."
            chroot_teardown || true
        fi
    fi
    if [[ ${rc} -ne 0 ]]; then
        eerror "Installer exited with code ${rc}"
        eerror "Log file: ${LOG_FILE}"
    fi
    return ${rc}
}
trap cleanup EXIT
trap 'trap - EXIT; cleanup; exit 130' INT
trap 'trap - EXIT; cleanup; exit 143' TERM

# --- Parse arguments ---
MODE="full"
DRY_RUN=0
FORCE=0
NON_INTERACTIVE=0
export DRY_RUN FORCE NON_INTERACTIVE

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

# --- Main functions ---

# run_configuration_wizard — Launch all TUI screens
run_configuration_wizard() {
    init_dialog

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
        screen_desktop_select \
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

# run_step — Call one function of a phase; in a dry run only name it
#
# The functions write to /etc of the system they run in. A dry run happens on
# the live medium (or on a developer's machine), where that is the wrong /etc.
run_step() {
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
#   desktop_build almost last — when a source build fails, the rest is a
#     working system with Plasma.
_do_chroot_phases() {
    export _IN_CHROOT=1
    einfo "=== Chroot installation phases ==="

    run_inner_phase "system_config" system_configure install_staged_wifi_profile
    run_inner_phase "users"         system_create_users
    run_inner_phase "fstab"         generate_fstab luks_configure_system setup_periodic_trim
    run_inner_phase "initrd"        initrd_build verify_luks_discards
    run_inner_phase "bootloader"    bootloader_install
    run_inner_phase "swap"          swap_setup
    run_inner_phase "services"      services_enable
    run_inner_phase "desktop"       desktop_install
    run_inner_phase "desktop_build" desktop_build
    run_inner_phase "snapshots"     snapshots_setup
    run_inner_phase "finalize"      system_finalize

    einfo "=== All chroot phases complete ==="
}

# missing_phase_functions — "function (stage N)" lines for what is not written yet
missing_phase_functions() {
    local entry
    for entry in "${PLANNED_FUNCTIONS[@]}"; do
        declare -F "${entry%%:*}" >/dev/null || echo "${entry%%:*} (stage ${entry##*:})"
    done
}

# assert_phases_implemented — Refuse a real installation while phases are missing
#
# Called before the wizard and before anything touches a disk. Without it this
# skeleton would happily partition the disk and then have nothing to put on it.
# --force does not get around it.
assert_phases_implemented() {
    local missing
    missing=$(missing_phase_functions)
    [[ -z "${missing}" ]] && return 0
    if [[ "${DRY_RUN:-0}" == "1" ]]; then
        ewarn "This installer is not finished — the dry run skips what is missing"
        return 0
    fi
    eerror "This installer is NOT finished yet and will not touch any disk."
    eerror "Missing (see docs/plan.md):"
    local line
    while IFS= read -r line; do eerror "  - ${line}"; done <<< "${missing}"
    eerror "What works: ./install.sh --configure and ./install.sh --dry-run"
    exit 1
}

# run_post_install — Final steps after chroot
run_post_install() {
    einfo "=== Post-installation ==="

    # Steps the user chose to skip after a failure — the install may be
    # incomplete and nothing else would say so.
    local skipped_report=""
    local target_skipped="${MOUNTPOINT}/var/log/slackware-installer-skipped.log"
    if [[ -s "${target_skipped}" ]]; then
        skipped_report=$(cut -f2 "${target_skipped}" 2>/dev/null | sort -u | sed 's/^/  - /') || true
    fi

    # The outer process (disks, packages) logs to tmpfs — keep a copy on the
    # installed system. Separate file so it cannot clobber the chroot log.
    if [[ "${DRY_RUN:-0}" != "1" ]] && mountpoint -q "${MOUNTPOINT}" 2>/dev/null; then
        mkdir -p "${MOUNTPOINT}/var/log" 2>/dev/null || true
        cp "${LOG_FILE}" "${MOUNTPOINT}/var/log/slackware-installer-outer.log" 2>/dev/null || true
    fi

    if [[ -n "${skipped_report}" ]]; then
        dialog_msgbox "Installation Incomplete" \
            "SOME STEPS WERE SKIPPED after a failure (you chose 'continue').\n\n\
The system may be INCOMPLETE — finish these manually\n\
(full list in /var/log/slackware-installer-skipped.log):\n\n\
${skipped_report}" || true
        ewarn "Skipped steps recorded in /var/log/slackware-installer-skipped.log"
    fi

    # Unmount everything
    unmount_filesystems

    if dialog_yesno "Reboot" "Would you like to reboot now?"; then
        einfo "Rebooting..."
        if [[ "${DRY_RUN}" != "1" ]]; then
            reboot
        else
            einfo "[DRY-RUN] Would reboot now"
        fi
    else
        einfo "You can reboot manually when ready."
        einfo "Log file: ${LOG_FILE}"
    fi
}

# preflight_checks — Verify system readiness
preflight_checks() {
    einfo "Running preflight checks..."

    if [[ "${DRY_RUN}" != "1" ]]; then
        is_root || die "Must run as root"
        is_supported_arch || die "Only x86_64 machines are supported"
        is_efi || die "UEFI boot mode required"
        ! is_efi_32bit || die "This machine has 32-bit UEFI firmware. The installed system would never boot — nothing was changed."
        ensure_dns
        has_network || die "Network connectivity required"
    fi

    # Sync clock (skip if NTP daemon already running). A wrong clock makes
    # every HTTPS download fail (TLS cert validity window) — so after the
    # best-effort sync we sanity-check the year and warn loudly if it is still
    # implausible instead of letting curl fail cryptically later.
    if [[ "${DRY_RUN}" != "1" ]]; then
        if pgrep -x chronyd &>/dev/null || pgrep -x ntpd &>/dev/null; then
            einfo "NTP daemon already running, clock should be synced"
        elif command -v chronyc &>/dev/null; then
            chronyc makestep &>/dev/null || chronyd -q &>/dev/null || true
            einfo "Clock synced via chrony"
        elif command -v ntpdate &>/dev/null; then
            try "Syncing system clock" ntpdate pool.ntp.org || true
        elif command -v ntpd &>/dev/null; then
            try "Syncing system clock" ntpd -q -g || true
        else
            ewarn "No NTP client found — cannot sync clock automatically"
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
    if [[ -n "${missing}" ]]; then
        eerror "This live medium lacks tools the installation needs:"
        eerror "  ${missing//$'\n'/ }"
        if [[ "${DRY_RUN}" != "1" ]]; then
            die "Install them with the live medium's package manager, then run ./install.sh --install"
        fi
    fi

    einfo "Preflight checks passed"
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

    init_logging

    einfo "========================================="
    einfo "${INSTALLER_NAME} v${INSTALLER_VERSION}"
    einfo "========================================="
    einfo "Mode: ${MODE}"
    [[ "${DRY_RUN}" == "1" ]] && ewarn "DRY-RUN mode enabled"

    if [[ "${MODE}" != "configure" ]]; then
        assert_phases_implemented
    fi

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
            deserialize_detected_oses
            init_dialog
            screen_progress
            run_post_install
            ;;
        resume)
            local resume_rc=0
            try_resume_from_disk || resume_rc=$?

            case ${resume_rc} in
                0)
                    # Config + checkpoints recovered
                    config_load "${CONFIG_FILE}"
                    rebase_on_found_partition || \
                        die "The recovered configuration does not match ${RESUME_FOUND_PARTITION}. Nothing was changed. To install from scratch, run without --resume."
                    deserialize_detected_oses
                    init_dialog

                    local completed_list
                    completed_list=$(completed_checkpoints)
                    dialog_msgbox "Resume: Data Recovered" \
                        "Found previous installation on ${RESUME_FOUND_PARTITION}.\n\nDisk: ${TARGET_DISK}\nHostname: ${HOSTNAME:-?}\nUser: ${USERNAME:-?}\n\nRecovered checkpoints:\n\n${completed_list}\nResuming installation..."

                    screen_progress
                    run_post_install
                    ;;
                1)
                    # Only checkpoints, no config — try inference from partition
                    init_dialog

                    local infer_rc=0
                    infer_config_from_partition "${RESUME_FOUND_PARTITION}" "${RESUME_FOUND_FSTYPE}" || infer_rc=$?

                    if [[ ${infer_rc} -eq 0 ]]; then
                        # Sufficient config inferred — save and proceed
                        config_save "${CONFIG_FILE}"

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
                        dialog_msgbox "Resume: Config Inferred" \
                            "Found checkpoints on ${RESUME_FOUND_PARTITION} (no config file).\n\nInferred configuration:\n${inferred_summary}\nCompleted phases:\n${completed_list}\nResuming installation..."

                        screen_progress
                        run_post_install
                    else
                        # Partial inference — pre-filled wizard
                        dialog_msgbox "Resume: Partial Recovery" \
                            "Found checkpoints on ${RESUME_FOUND_PARTITION} but could not work out the configuration, so this installation cannot be continued.\n\nThe wizard will start a NEW installation (some fields are pre-filled). Nothing is erased until you confirm it there."

                        run_configuration_wizard
                        screen_progress
                        run_post_install
                    fi
                    ;;
                2)
                    # Nothing found — fall back to full mode
                    init_dialog
                    dialog_msgbox "Resume: Nothing Found" \
                        "No previous installation data found on any partition.\n\nStarting full installation."

                    run_configuration_wizard
                    screen_progress
                    run_post_install
                    ;;
            esac
            ;;
        chroot)
            # The phases below rewrite /etc and the boot loader of whatever / is
            if [[ "${DRY_RUN}" != "1" ]] && ! in_chroot; then
                die "__chroot_phase is internal and must run inside the target's chroot — nothing was changed"
            fi
            export _IN_CHROOT=1
            config_load "${CONFIG_FILE}"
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
