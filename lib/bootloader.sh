#!/usr/bin/env bash
# bootloader.sh — GRUB on a 64-bit UEFI machine
#
# Settings go into a drop-in of our own. Slackware's grub-mkconfig sources
# /etc/default/grub.d/*.cfg after /etc/default/grub (patch 0003 in its grub
# package), so the distribution's file stays untouched and upgrades cleanly.
source "${LIB_DIR}/protection.sh"

: "${GRUB_DROPIN:=/etc/default/grub.d/slackware-installer.cfg}"
: "${GRUB_CFG:=/boot/grub/grub.cfg}"
readonly EFI_BOOTLOADER_ID="Slackware"

# bootloader_install — Install and configure GRUB
bootloader_install() {
    einfo "Installing bootloader (GRUB)..."

    # Configure GRUB BEFORE grub-install: with LUKS, /boot is on the encrypted
    # root and grub-install refuses to run ("attempt to install to encrypted
    # disk without cryptodisk enabled") unless GRUB_ENABLE_CRYPTODISK=y is
    # already there. The reverse order aborted a real install of void.
    _configure_grub

    try "Installing GRUB to ESP" \
        grub-install --target=x86_64-efi --efi-directory=/boot/efi \
        --bootloader-id="${EFI_BOOTLOADER_ID}" --recheck

    try "Generating GRUB configuration" grub-mkconfig -o "${GRUB_CFG}"

    # btrfs safety net: if 10_linux somehow did not add rootflags=subvol=, the
    # kernel would mount the btrfs top level and never find the system. Add it
    # explicitly and regenerate — but only in that case, to avoid a duplicate.
    if [[ "${DRY_RUN:-0}" != "1" ]] && btrfs_root_on_subvolume && \
       ! grep -q 'rootflags=subvol=' "${GRUB_CFG}" 2>/dev/null; then
        ewarn "grub-mkconfig did not add rootflags=subvol= - adding it"
        _grub_add_btrfs_rootflags "${GRUB_DROPIN}"
        try "Re-generating GRUB configuration (btrfs rootflags)" \
            grub-mkconfig -o "${GRUB_CFG}"
    fi

    _verify_efi_entries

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

    einfo "GRUB configured (${GRUB_DROPIN})"
}

# _verify_efi_entries — Is there a firmware boot entry for the new system?
_verify_efi_entries() {
    if [[ "${DRY_RUN:-0}" == "1" ]]; then
        einfo "[DRY-RUN] Would verify EFI boot entries"
        return 0
    fi

    local entries
    entries=$(efibootmgr 2>/dev/null) || true
    if [[ -z "${entries}" ]]; then
        ewarn "Could not read EFI boot entries - check them with efibootmgr before rebooting"
        return 0
    fi
    elog "EFI boot entries:"$'\n'"${entries}"

    if grep -qF "${EFI_BOOTLOADER_ID}" <<< "${entries}"; then
        einfo "EFI boot entry present: ${EFI_BOOTLOADER_ID}"
    else
        ewarn "No ${EFI_BOOTLOADER_ID} EFI boot entry found - the machine may not boot from this disk"
    fi
}
