#!/usr/bin/env bash
# tui/progress.sh — Installation progress screen (all within dialog UI)
source "${LIB_DIR}/protection.sh"

# Phase definitions: "phase_name|description"
readonly -a INSTALL_PHASES=(
    "preflight|Preflight checks"
    "disks|Disk operations"
    "pkg_index|Reading the package list"
    "pkg_download|Downloading packages"
    "pkg_verify|Verifying signatures"
    "pkg_install|Installing packages"
    "chroot|Configuring the system"
)

# 1 = the disk holds an installation being resumed: never partition it
_KEEP_DISK=0

# _save_config_to_target — Persist config file to target disk for --resume recovery
#
# The local copy too: the wizard wrote it before partitioning, so without this a
# second `--install` in the same session would not know the partitions, fail to
# validate the disks phase and wipe the disk it was asked to go on with.
_save_config_to_target() {
    [[ "${DRY_RUN:-0}" == "1" ]] || config_save "${CONFIG_FILE}"
    if [[ -n "${MOUNTPOINT:-}" ]] && mountpoint -q "${MOUNTPOINT}" 2>/dev/null; then
        config_save "${MOUNTPOINT}${CONFIG_ON_TARGET}"
        # A laptop with nothing but Wi-Fi: after a power cut /tmp is empty, and the
        # installed system would come up without the network it was installed over
        local wifi="${WIFI_PROFILE_STAGE:-/tmp/slackware-installer-wifi.nmconnection}"
        if [[ -f "${wifi}" && "${DRY_RUN:-0}" != "1" ]]; then
            install -m 600 "${wifi}" "${MOUNTPOINT}${WIFI_ON_TARGET}" || ewarn "The Wi-Fi network was not saved for --resume"
        fi
    fi
}

# _detect_and_handle_resume — Check for previous progress and ask user
# Returns 0 if resuming, 1 if starting fresh
_detect_and_handle_resume() {
    local has_checkpoints=0

    # The working set first; the one on the target disk only when there is none
    if compgen -G "${CHECKPOINT_DIR}/*" >/dev/null; then
        has_checkpoints=1
    elif compgen -G "$(_target_checkpoint_dir)/*" >/dev/null; then
        has_checkpoints=1
        CHECKPOINT_DIR="$(_target_checkpoint_dir)"
        export CHECKPOINT_DIR
    fi

    if [[ "${has_checkpoints}" -eq 0 ]]; then
        return 1  # no previous progress
    fi

    local completed_list
    completed_list=$(completed_checkpoints)

    # Non-interactive: default to resume
    if [[ "${NON_INTERACTIVE:-0}" == "1" ]] || dialog_yesno "Resume Installation" \
        "Previous installation progress detected:\n\n${completed_list}\nResume from where it left off?\n\nChoose 'No' to start fresh (the disk will be ERASED)."; then
        # Before validation, which may drop the disks checkpoint: from here on a
        # disk that cannot be mounted is a reason to stop, not to format it.
        if checkpoint_reached "disks" || [[ -n "${RESUME_FOUND_PARTITION:-}" ]]; then _KEEP_DISK=1; fi

        # Checkpoints are validated against files on the target. Validating an
        # empty mount point would throw away the state of a finished system and
        # run every phase over it again.
        if [[ "${_KEEP_DISK}" == "1" && "${DRY_RUN:-0}" != "1" ]] && ! mountpoint -q "${MOUNTPOINT}" 2>/dev/null; then
            die "'${ROOT_PARTITION:-unset}' with the interrupted installation cannot be mounted. Nothing was changed. To install from scratch, run ./install.sh"
        fi
        _assert_config_matches_target
        # Here and not in the disks phase: it may have to ask for the passphrase
        if [[ "${_KEEP_DISK}" == "1" ]]; then luks_ensure_keyfile; fi
        _validate_and_clean_checkpoints
        return 0
    fi

    # A new installation goes through the wizard, where the disk is confirmed.
    # Only --install, whose config is meant to be used as it is, may start over.
    if [[ "${MODE:-}" == "resume" ]]; then
        die "Nothing was changed. To install from scratch, run ./install.sh"
    fi
    _confirm_disk_erase "${TARGET_DISK}" || die "Nothing was changed"
    luks_forget_passphrase
    release_other_target
    checkpoint_clear
    return 1
}

# _assert_config_matches_target — Is what is mounted the root the config names?
#
# A second --install with a fresh copy of the config file finds the target of the
# first one still mounted and goes on with it. That config knows no partitions:
# fstab would come out without a root (28.12.2026, in the test machine).
_assert_config_matches_target() {
    if [[ "${_KEEP_DISK}" != "1" ]]; then return 0; fi
    _assert_root_is_mounted "Nothing was changed. Continue with ./install.sh --resume, or unmount it (umount -R ${MOUNTPOINT}) to start over."
}

# _assert_root_is_mounted <what to do> — The mount point has our root, nobody else's
_assert_root_is_mounted() {
    if [[ "${DRY_RUN:-0}" == "1" ]]; then return 0; fi
    local mounted
    mounted=$(findmnt -nro SOURCE "${MOUNTPOINT}" 2>/dev/null | head -1) || mounted=""
    mounted="${mounted%%\[*}"
    same_device "${mounted}" "${ROOT_PARTITION:-}" || \
        die "${MOUNTPOINT} holds ${mounted:-an unknown device}, but the configuration says the root is '${ROOT_PARTITION:-unset}'. $1"
}

# _validate_and_clean_checkpoints — Validate each checkpoint, remove invalid ones
_validate_and_clean_checkpoints() {
    local cp_name
    for cp_name in "${CHECKPOINTS[@]}"; do
        if checkpoint_reached "${cp_name}" && ! checkpoint_validate "${cp_name}"; then
            ewarn "Checkpoint '${cp_name}' failed validation - will re-run"
            checkpoint_forget "${cp_name}"
        fi
    done
}

# screen_progress — Run installation with dialog_infobox status display
screen_progress() {
    local total=${#INSTALL_PHASES[@]}
    local i=0

    # Pre-flight gate. FIRST statement on purpose: everything below this line
    # can touch the disk (LUKS unlock, early mount, then the phases), and the
    # entry points that reach screen_progress directly — `--install` and the
    # inferred `--resume` — never pass the summary screen, so this is their
    # only validation (void#27).
    validate_config_gate

    # Only an installation that already got past the disks phase has anything to
    # look at on the disk.
    if checkpoint_reached "disks" || [[ "${MODE:-}" == "resume" ]]; then
        # An encrypted root has to be unlocked first. Failing here (a mistyped
        # passphrase) must STOP: going on, the disks checkpoint would fail
        # validation and the disks phase would format the installation that was
        # supposed to be resumed.
        if [[ "${LUKS_ENABLED:-no}" == "yes" ]] && ! luks_open_for_resume; then
            die "Could not unlock ${LUKS_PARTITION:-the encrypted partition}. Nothing was changed - run --resume again."
        fi

        # Mount early so checkpoint validation can inspect the target.
        # Best-effort but not silent: checkpoint_validate "disks" catches a
        # mount that did not succeed.
        if ! mountpoint -q "${MOUNTPOINT}" 2>/dev/null && \
           [[ -n "${ROOT_PARTITION:-}" ]]; then
            if [[ -b "${ROOT_PARTITION:-}" ]]; then
                mount_filesystems || \
                    ewarn "Early mount of ${ROOT_PARTITION} failed - disks checkpoint will be re-validated"
            else
                ewarn "ROOT_PARTITION '${ROOT_PARTITION:-unset}' is not a block device - skipping early mount"
            fi
        fi
    fi

    # Check for previous progress and handle resume
    if ! _detect_and_handle_resume; then
        einfo "Starting fresh installation"
    else
        einfo "Resuming installation from previous progress"
    fi

    # Ask now, while the terminal is still ours: below, stderr goes to the log,
    # and whiptail draws on stderr. The config never carries the passphrase.
    if [[ "${LUKS_ENABLED:-no}" == "yes" && "${_KEEP_DISK}" == "0" && "${DRY_RUN:-0}" != "1" ]] && \
       [[ -z "${_LUKS_PASSPHRASE:-}" || "${NON_INTERACTIVE:-0}" == "1" ]]; then
        luks_prompt_passphrase || die "Encryption is on, but no passphrase was given. Nothing was changed."
    fi

    stay_awake

    # Redirect stderr to log file so log messages don't bleed through dialog
    exec 4>&2
    exec 2>>"${LOG_FILE}"

    for entry in "${INSTALL_PHASES[@]}"; do
        local phase_name phase_desc
        IFS='|' read -r phase_name phase_desc <<< "${entry}"
        (( i++ )) || true

        if checkpoint_reached "${phase_name}"; then
            einfo "Phase ${phase_name} already completed (checkpoint)"

            # Re-mount filesystems if disks phase is skipped (needed after reboot)
            if [[ "${phase_name}" == "disks" ]]; then
                # Restore stderr temporarily for mount operations
                exec 2>&4
                mount_filesystems
                checkpoint_migrate_to_target
                _save_config_to_target
                exec 2>>"${LOG_FILE}"
            fi

            continue
        fi

        if [[ "${phase_name}" == "chroot" ]]; then
            # Chroot phase — show live log output instead of static infobox
            _run_chroot_with_live_output
        else
            # Short phases — show status in dialog infobox
            _show_phase_status "${i}" "${total}" "${phase_desc}"
            _execute_phase "${phase_name}" "${phase_desc}"
        fi
    done

    # Restore stderr
    exec 2>&4
    exec 4>&-

    if [[ "${DRY_RUN:-0}" == "1" ]]; then
        notify "Dry Run Finished" \
            "Nothing was installed and no disk was changed.\n\nWhat would have been done: ${LOG_FILE}"
    fi
    return "${TUI_NEXT}"
}

# _run_chroot_with_live_output — Run chroot phase with visible log output
_run_chroot_with_live_output() {
    # Restore stderr so user sees live output
    exec 2>&4

    clear 2>/dev/null || true
    echo -e "\033[1;36m══════════════════════════════════════════════════════════════════\033[0m"
    echo -e "\033[1;37m  Slackware TUI Installer - Installing system                    \033[0m"
    echo -e "\033[1;36m══════════════════════════════════════════════════════════════════\033[0m"
    echo -e "\033[0;33m  Live output below. This may take a while.                       \033[0m"
    echo -e "\033[0;33m  Full log: ${LOG_FILE}                    \033[0m"
    echo -e "\033[1;36m══════════════════════════════════════════════════════════════════\033[0m"
    echo ""

    einfo "=== Phase: Chroot installation ==="

    # Always enter with a fresh copy of the installer and a mounted ESP: on
    # --resume the copy on the disk may be older than the one running now.
    if [[ -n "${ESP_PARTITION:-}" && "${DRY_RUN:-0}" != "1" ]]; then
        local esp_mount="${MOUNTPOINT}/boot/efi"
        mkdir -p "${esp_mount}"
        if ! mountpoint -q "${esp_mount}" 2>/dev/null; then
            ewarn "ESP not mounted - re-mounting ${ESP_PARTITION} at ${esp_mount}"
            try "Re-mounting ESP" mount "${ESP_PARTITION}" "${esp_mount}"
        fi
    fi
    copy_installer_to_chroot
    copy_dns_info

    export LIVE_OUTPUT=1

    chroot_setup
    run_chroot_phase
    # Symmetrical to copy_dns_info above, and outside the `finalize` checkpoint on
    # purpose — a resumed install re-copies resolv.conf, so removing it from a
    # checkpointed phase left it behind. Also runs after the after_finalize hook.
    drop_dns_info
    save_hardware_clock
    chroot_teardown

    unset LIVE_OUTPUT

    checkpoint_set "chroot"

    echo ""
    echo -e "\033[1;32m══════════════════════════════════════════════════════════════════\033[0m"
    echo -e "\033[1;32m  Chroot installation complete!                                   \033[0m"
    echo -e "\033[1;32m══════════════════════════════════════════════════════════════════\033[0m"
    sleep 2

    # Re-redirect stderr for any remaining phases
    exec 2>>"${LOG_FILE}"
}

# _show_phase_status — Display current phase in dialog_infobox
_show_phase_status() {
    local current="$1" total="$2" desc="$3"

    # Build a simple text progress indicator
    local bar=""
    local j
    for (( j = 1; j <= total; j++ )); do
        if (( j < current )); then
            bar+="[done] "
        elif (( j == current )); then
            bar+="[>>>>] "
        else
            bar+="[    ] "
        fi
    done

    dialog_infobox "Installing Slackware  [${current}/${total}]" \
        "${bar}\n\n${desc}...\n\nPlease wait. See ${LOG_FILE} for details."
}

# _execute_phase — Execute a single installation phase
_execute_phase() {
    local phase_name="$1"
    local phase_desc="$2"

    einfo "=== Phase: ${phase_desc} ==="

    maybe_exec "before_${phase_name}"

    case "${phase_name}" in
        preflight)
            preflight_checks
            ;;
        disks)
            if [[ "${_KEEP_DISK}" == "1" ]]; then
                ewarn "Resuming: keeping the partitions of ${TARGET_DISK}, only mounting them"
            else
                # --install comes here without the wizard, which does this, too: with
                # something else still mounted there, TARGET_DISK would be formatted
                # and the packages would go to that other disk
                release_other_target
                disk_execute_plan
            fi
            mount_filesystems
            _assert_root_is_mounted "Something else is still mounted there. Unmount it (umount -R ${MOUNTPOINT}) and start again."
            if [[ "${_KEEP_DISK}" != "1" ]]; then luks_ensure_keyfile; fi
            checkpoint_migrate_to_target
            _save_config_to_target
            ;;
        pkg_index|pkg_download|pkg_verify|pkg_install)
            run_step "${phase_name}"
            ;;
    esac

    maybe_exec "after_${phase_name}"

    checkpoint_set "${phase_name}"
}
