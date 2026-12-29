#!/usr/bin/env bash
# bootloader.sh — GRUB on a 64-bit UEFI machine
#
# Settings go into a drop-in of our own. Slackware's grub-mkconfig sources
# /etc/default/grub.d/*.cfg after /etc/default/grub (patch 0003 in its grub
# package), so the distribution's file stays untouched and upgrades cleanly.
# One line has to go into that file as well: see _enable_cryptodisk.
source "${LIB_DIR}/protection.sh"

: "${GRUB_DROPIN:=/etc/default/grub.d/slackware-installer.cfg}"
: "${GRUB_DEFAULTS:=/etc/default/grub}"
: "${GRUB_CFG:=/boot/grub/grub.cfg}"
# Where the grub package looks for a script to run when it is upgraded
: "${GRUB_HOOK:=/boot/grub/grub-install-slackware.sh}"
readonly EFI_BOOTLOADER_ID="Slackware"

# bootloader_install — Install and configure GRUB
bootloader_install() {
    einfo "Installing bootloader (GRUB)..."

    # Configure GRUB BEFORE grub-install: with LUKS, /boot is on the encrypted
    # root and grub-install refuses to run ("attempt to install to encrypted
    # disk without cryptodisk enabled") unless GRUB_ENABLE_CRYPTODISK=y is
    # already there. The reverse order aborted a real install of void.
    _configure_grub

    # No way to skip these: without them there is nothing to start. The script stays
    # on the system: a GRUB upgrade has to do exactly the same (UPGRADE.TXT).
    if [[ "${DRY_RUN:-0}" != "1" ]]; then install_system_file grub-install-slackware.sh "${GRUB_HOOK}"; fi
    try_must "Installing GRUB to ESP" "${GRUB_HOOK}"

    try_must "Generating GRUB configuration" grub-mkconfig -o "${GRUB_CFG}"

    # btrfs safety net: if 10_linux somehow did not add rootflags=subvol=, the
    # kernel would mount the btrfs top level and never find the system. Add it
    # explicitly and regenerate — but only in that case, to avoid a duplicate.
    if [[ "${DRY_RUN:-0}" != "1" ]] && btrfs_root_on_subvolume && \
       ! grep -q 'rootflags=subvol=' "${GRUB_CFG}" 2>/dev/null; then
        ewarn "grub-mkconfig did not add rootflags=subvol= - adding it"
        _grub_add_btrfs_rootflags "${GRUB_DROPIN}"
        try_must "Re-generating GRUB configuration (btrfs rootflags)" \
            grub-mkconfig -o "${GRUB_CFG}"
    fi

    _ensure_efi_entry

    einfo "Bootloader installation complete"
}

# _grub_add_btrfs_rootflags — Append rootflags=subvol=@ to GRUB_CMDLINE_LINUX
#
# Appends a line instead of rewriting the existing one: that line carries the
# LUKS parameters (rd.luks.uuid, rd.luks.key), and replacing it left an
# initrd that never opened the container (void#35). grub-mkconfig sources
# this file as shell, so the variable can simply extend itself.
_grub_add_btrfs_rootflags() {
    local file="$1"
    grep -q 'rootflags=subvol=' "${file}" 2>/dev/null && return 0
    # shellcheck disable=SC2016  # expanded by grub-mkconfig, not here
    echo 'GRUB_CMDLINE_LINUX="${GRUB_CMDLINE_LINUX:+${GRUB_CMDLINE_LINUX} }rootflags=subvol=@"' \
        >> "${file}"
}

# _configure_grub — Write the drop-in
#
# rootflags=subvol= is deliberately NOT set here: GRUB's 10_linux detects the
# mounted subvolume and adds it itself, so hardcoding it would put the option on
# the cmdline twice. The safety net above covers the case where it did not.
_configure_grub() {
    if [[ "${DRY_RUN:-0}" == "1" ]]; then
        einfo "[DRY-RUN] Would write ${GRUB_DROPIN}"
        return 0
    fi

    local luks_params=""
    if [[ "${LUKS_ENABLED:-no}" == "yes" ]]; then
        luks_params=$(luks_grub_cmdline)
        [[ -n "${luks_params}" ]] || \
            die "Encrypted root, but the UUID of ${LUKS_PARTITION:-its partition} cannot be read - the system would not boot"
    fi

    mkdir -p "$(dirname "${GRUB_DROPIN}")"
    {
        echo "# Written by ${INSTALLER_NAME} v${INSTALLER_VERSION}"
        echo "GRUB_TIMEOUT=5"
        echo "GRUB_CMDLINE_LINUX=\"${luks_params}\""
        echo "# The installer uses the whole disk - there is no other system to look for"
        echo "GRUB_DISABLE_OS_PROBER=true"
        if [[ "${LUKS_ENABLED:-no}" == "yes" ]]; then
            echo "# Encrypted root: GRUB has to unlock the container to read /boot"
            echo "GRUB_ENABLE_CRYPTODISK=y"
        fi
    } > "${GRUB_DROPIN}"
    if [[ "${LUKS_ENABLED:-no}" == "yes" ]]; then _enable_cryptodisk; fi

    einfo "GRUB configured (${GRUB_DROPIN})"
}

# _enable_cryptodisk — Tell grub-install, too, that /boot is encrypted
#
# The drop-ins belong to grub-mkconfig. grub-install reads /etc/default/grub and
# nothing else, so with the line only in the drop-in it refused to install
# (28.12.2026, in the test machine). In the file and not in the environment,
# because UPGRADE.TXT has the owner run grub-install again after a GRUB update.
_enable_cryptodisk() {
    touch "${GRUB_DEFAULTS}"
    sed -i '/^[[:space:]]*GRUB_ENABLE_CRYPTODISK=/d' "${GRUB_DEFAULTS}"
    printf '\n%s\n' "GRUB_ENABLE_CRYPTODISK=y" >> "${GRUB_DEFAULTS}"
}

# _efi_entry_exists <partition GUID> — does the firmware start OUR loader from
# THIS partition? The name of an entry says nothing about where it points.
_efi_entry_exists() {
    [[ -n "$1" ]] || return 1
    # The star marks an active entry; the firmware skips the others
    efibootmgr -v 2>/dev/null | grep -E '^Boot[0-9A-Fa-f]{4}\* ' | grep -iF "GPT,$1," | grep -iF "\\EFI\\${EFI_BOOTLOADER_ID}\\grubx64.efi" >/dev/null
}

# _ensure_efi_entry — Make sure the firmware knows the new system
#
# grub-install 2.16 only compares the path of the loader. When an earlier
# installation left an entry with the same path, it reports "already registered"
# and exits with 0, while the entry points at a partition that has been erased:
# the machine then finds nothing to start (28.12.2026, second installation on
# one disk). Entries of others are left alone, even with our name: it may be
# Slackware on another disk.
_ensure_efi_entry() {
    if [[ "${DRY_RUN:-0}" == "1" ]]; then
        einfo "[DRY-RUN] Would verify EFI boot entries"
        return 0
    fi

    local guid
    guid=$(blkid -s PARTUUID -o value "${ESP_PARTITION:-}" 2>/dev/null) || guid=""
    if [[ -n "${guid}" ]] && ! _efi_entry_exists "${guid}"; then
        ewarn "No EFI boot entry for ${ESP_PARTITION} yet - adding one"
        # Not try: a firmware that takes no entries is no reason to stop, the loader
        # is in EFI/BOOT as well. The check below reports it.
        efibootmgr --create --disk "$(partition_to_disk "${ESP_PARTITION}")" --part "${ESP_PARTITION##*[!0-9]}" \
            --label "${EFI_BOOTLOADER_ID}" --loader "\\EFI\\${EFI_BOOTLOADER_ID}\\grubx64.efi" >> "${LOG_FILE}" 2>&1 || ewarn "efibootmgr could not add the entry"
    fi
    elog "EFI boot entries:"$'\n'"$(efibootmgr -v 2>&1 || true)"

    if _efi_entry_exists "${guid}"; then
        einfo "EFI boot entry present: ${EFI_BOOTLOADER_ID} on ${ESP_PARTITION}"
    elif [[ ! -s "${SYS_ROOT:-}/boot/efi/EFI/BOOT/BOOTX64.EFI" ]]; then
        die "The firmware has no boot entry for ${ESP_PARTITION:-the EFI partition} and there is no loader in EFI/BOOT either - the machine would not start from this disk"
    else
        record_problem "The firmware has no boot entry for ${ESP_PARTITION:-the EFI partition} - the machine may not start from this disk (see efibootmgr)"
    fi
}
