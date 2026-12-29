#!/usr/bin/env bash
# luks.sh — Chroot-side LUKS wiring: crypttab, dracut, keyfile, GRUB.
#
# The container itself is created in lib/disk.sh (outer process, where the
# passphrase lives). This module makes the installed system able to open it at
# boot, which means three separate things:
#
#   1. /etc/crypttab — what dracut reads to know a container exists
#   2. /etc/dracut.conf.d — the `crypt` module plus the keyfile, both of which
#      have to be inside the initrd
#   3. GRUB_ENABLE_CRYPTODISK (lib/bootloader.sh), because /boot lives on the
#      encrypted root: GRUB must open the container to read the kernel at all
#
# The two-passphrase problem: GRUB asks once to read /boot, then the initrd asks
# again to mount root. A keyfile embedded in the initrd removes the second
# prompt. That is only safe because the initrd itself sits on the encrypted root
# and only root can read it; both are checked, not assumed.
#
# Only writes configuration. The initrd is built once, in its own phase, after
# all of this is in place. What was measured on real starts: docs/luks.md.
source "${LIB_DIR}/protection.sh"

# Overridable so the writers can be exercised outside a real chroot.
: "${LUKS_CRYPTTAB:=/etc/crypttab}"
# Read last, hence the name: a file after it that says install_items="..." instead
# of += takes the key out of the initrd. elogind.conf of dracut 112 does (found
# 29.12.2026 while installing an older -current).
: "${LUKS_DRACUT_CONF:=/etc/dracut.conf.d/zz-luks.conf}"

# luks_configure_system — Entry point for the chroot phase.
luks_configure_system() {
    [[ "${LUKS_ENABLED:-no}" == "yes" ]] || return 0

    einfo "Configuring LUKS support in the installed system..."

    # The key first: crypttab names it only if it is there and fits
    _luks_check_keyfile
    _luks_write_crypttab
    _luks_write_dracut_conf

    einfo "LUKS configuration complete"
}

# verify_luks_discards — Check that the TRIM opt-in actually landed.
#
# Called after the initrd has been built. An installer that prints "TRIM is on" and ships a system where it is off has told the user a
# lie, and this one is worse than most — nothing about a silently discard-less
# disk is visible until the SSD is already slow. Every piece of this wiring is
# a token or a file whose absence is silent, so check the result, not the
# intent. Never fatal: a failed check costs a warning and a note, not an
# aborted install.
verify_luks_discards() {
    [[ "${LUKS_ALLOW_DISCARDS:-no}" == "yes" ]] || return 0

    local name="${LUKS_NAME:-cryptroot}"
    local -a problems=()

    # No `grep -q` on a pipe: it stops reading at the first match, the writer dies
    # of that and pipefail turns "found" into "not found".

    # 1. crypttab carries the token dracut actually parses
    if ! grep -q 'allow-discards' "${LUKS_CRYPTTAB}" 2>/dev/null; then
        problems+=("${LUKS_CRYPTTAB} has no allow-discards option")
    fi

    # 2. that file is inside the initrd — it is there only because of our
    #    install_items line
    local img
    img=$(compgen -G '/boot/initrd-*.img' | sort -V | tail -1) || true
    if [[ -n "${img}" ]] && command -v lsinitrd >/dev/null 2>&1; then
        if ! lsinitrd "${img}" 2>/dev/null | grep 'etc/crypttab' >/dev/null; then
            problems+=("/etc/crypttab is missing from ${img}")
        fi
    fi

    # 3. the live mapping — tells us whether discard works for the rest of THIS
    #    run (a resumed install can be running on a mapping opened without it)
    if command -v dmsetup >/dev/null 2>&1 && [[ -b "/dev/mapper/${name}" ]]; then
        if ! dmsetup table "${name}" 2>/dev/null | grep 'allow_discards' >/dev/null; then
            problems+=("the running mapping ${name} was opened without allow-discards (a reboot fixes this)")
        fi
    fi

    if [[ ${#problems[@]} -eq 0 ]]; then
        einfo "  TRIM verified: crypttab, initramfs and the live mapping all allow discards"
        return 0
    fi

    ewarn "TRIM was requested but could not be fully verified:"
    local p
    for p in "${problems[@]}"; do
        ewarn "  - ${p}"
    done

    {
        echo "TRIM on the encrypted root - needs attention"
        echo
        echo "You asked for TRIM (discard) on the encrypted disk, but the installer"
        echo "could not confirm every part of it:"
        echo
        for p in "${problems[@]}"; do
            echo "  - ${p}"
        done
        echo
        echo "To fix it by hand on the installed system:"
        echo "  1. /etc/crypttab options field must read: luks,allow-discards"
        echo "     (dracut ignores systemd's 'discard' spelling)"
        echo "  2. ${LUKS_DRACUT_CONF} must contain:"
        echo "     install_items+=\" /etc/crypttab \""
        echo "  3. GRUB_CMDLINE_LINUX in ${GRUB_DROPIN:-/etc/default/grub.d} must contain:"
        echo "     rd.luks.allow-discards"
        echo "  4. geninitrd && grub-mkconfig -o /boot/grub/grub.cfg, then reboot"
        echo
        echo "Check afterwards with: dmsetup table cryptroot | grep allow_discards"
    } > /root/POST-INSTALL-LUKS-TRIM.txt 2>/dev/null || true

    return 0
}

# _luks_write_crypttab — Name the container by UUID, never by device path
# (/dev/sda2 moves the moment a USB disk is plugged in at boot).
_luks_write_crypttab() {
    local name="${LUKS_NAME:-cryptroot}"
    local luks_uuid
    luks_uuid=$(get_uuid "${LUKS_PARTITION}")

    if [[ -z "${luks_uuid}" ]]; then
        eerror "Cannot read UUID of LUKS partition ${LUKS_PARTITION}"
        return 1
    fi

    local keyfile_field="none"
    if [[ -f "${LUKS_KEYFILE_TARGET}" ]]; then
        keyfile_field="${LUKS_KEYFILE_TARGET}"
    fi

    # The token is `allow-discards`, NOT the `discard` that systemd's crypttab(5)
    # documents — the initrd is dracut's, and its own parser is the one that
    # opens the root container. Verified in dracut-ng 112,
    # modules.d/70crypt/cryptroot-ask.sh: the options loop matches exactly
    # `noauto`, `swap`, `tmp`, `allow-discards` and `header=*`; anything else —
    # `discard` included — falls through the case with no branch and is silently
    # ignored. A wrong token here fails the worst way possible: no error, no
    # discard, and a crypttab that looks correct to anyone who knows systemd.
    local options="luks"
    if [[ "${LUKS_ALLOW_DISCARDS:-no}" == "yes" ]]; then
        options="luks,allow-discards"
    fi

    printf '%s UUID=%s %s %s\n' "${name}" "${luks_uuid}" "${keyfile_field}" \
        "${options}" > "${LUKS_CRYPTTAB}"
    chmod 600 "${LUKS_CRYPTTAB}"

    einfo "  /etc/crypttab: ${name} -> UUID=${luks_uuid} (key: ${keyfile_field}, opts: ${options})"
}

# _luks_check_keyfile — May the key go into the initrd?
#
# luks_ensure_keyfile (lib/disk.sh) has put it here. In the initrd it lies in
# /boot, so /boot outside the container would hand it to anyone with the disk.
_luks_check_keyfile() {
    if [[ ! -e "${LUKS_KEYFILE_TARGET}" ]]; then
        record_problem "There is no key for the initrd - the passphrase will be asked twice at every start"
        return 0
    fi
    on_luks_container "${LUKS_KEYFILE_TARGET%/*}" || \
        die "${LUKS_KEYFILE_TARGET%/*} is not on the encrypted partition - refusing to put its key into the initrd"
    chown 0:0 "${LUKS_KEYFILE_TARGET}" && chmod 000 "${LUKS_KEYFILE_TARGET}" || \
        die "Cannot restrict ${LUKS_KEYFILE_TARGET} to root"
    if ! cryptsetup open --test-passphrase --key-file "${LUKS_KEYFILE_TARGET}" "${LUKS_PARTITION}" 2>/dev/null; then
        rm -f "${LUKS_KEYFILE_TARGET}"
        record_problem "The key for the initrd does not open ${LUKS_PARTITION} - the passphrase will be asked twice at every start"
    fi
    return 0
}

# luks_check_initrd <image> <output of lsinitrd> — can it open the root, and is
# the key inside it safe? Runs for every initrd the installer builds.
luks_check_initrd() {
    local image="$1" list="$2" item
    [[ "${LUKS_ENABLED:-no}" == "yes" ]] || return 0

    # The key is in it, so only root may read it. dracut writes it that way; this
    # is about the day it does not.
    chown 0:0 "${image}" && chmod 600 "${image}" || return 1
    if [[ "$(command ls -ld "${image}" | cut -c5-10)" != "------" ]]; then
        eerror "${image} can be read by other users, and it holds the key to the disk"
        return 1
    fi

    for item in 'sbin/cryptroot-ask' 'sbin/cryptsetup' 'etc/crypttab'; do
        if ! grep -qE " (usr/)?${item}( |\$)" <<< "${list}"; then
            eerror "${image} has no ${item} - it could not open the encrypted root"
            return 1
        fi
    done
    if [[ -f "${LUKS_KEYFILE_TARGET}" ]] && ! grep -qF " ${LUKS_KEYFILE_TARGET#/}" <<< "${list}"; then
        eerror "${image} does not contain ${LUKS_KEYFILE_TARGET} - the passphrase would be asked twice"
        return 1
    fi
}

# _luks_write_dracut_conf — Pull the crypt module and the keyfile into every
# initrd dracut builds from now on, including the ones generated by future
# kernel updates.
_luks_write_dracut_conf() {
    mkdir -p "$(dirname "${LUKS_DRACUT_CONF}")"

    {
        echo "# LUKS support - written by the Slackware installer"
        echo 'add_dracutmodules+=" crypt "'
        # dracut's crypt module copies /etc/crypttab into the image only
        # `if [[ $hostonly ]]`. Without this line the file could be simply absent
        # at boot, and with it `allow-discards` and the mapping name.
        echo 'install_items+=" /etc/crypttab "'
        if [[ -f "${LUKS_KEYFILE_TARGET}" ]]; then
            # install_items puts the file inside the image; without it
            # rd.luks.key points at a path that does not exist in early boot.
            echo "install_items+=\" ${LUKS_KEYFILE_TARGET} \""
        fi
    } > "${LUKS_DRACUT_CONF}"

    einfo "  dracut configured for LUKS"
}

# luks_grub_cmdline — Kernel cmdline fragment for the encrypted root.
# Echoed into GRUB_CMDLINE_LINUX by lib/bootloader.sh.
luks_grub_cmdline() {
    [[ "${LUKS_ENABLED:-no}" == "yes" ]] || return 0

    local luks_uuid
    luks_uuid=$(get_uuid "${LUKS_PARTITION}")
    [[ -n "${luks_uuid}" ]] || return 0

    local params="rd.luks.uuid=${luks_uuid}"
    if [[ -f "${LUKS_KEYFILE_TARGET}" ]]; then
        # `:/` says the key is inside the initrd. Without it dracut mounts every
        # block device in turn to look for the file, other systems' disks included.
        params+=" rd.luks.key=${LUKS_KEYFILE_TARGET}:/"
    fi
    # Deliberately the valueless form, not `rd.luks.allow-discards=${luks_uuid}`.
    # dracut's per-UUID filter is broken on the non-systemd path:
    # cryptroot-ask.sh compares the requested UUIDs against `$luksdev`
    # (dracut-ng 112, line 123), a variable that script never assigns — so the
    # match can never succeed, and because `getargs` did return a value the
    # valueless `elif` branch is skipped too. The UUID form is a silent no-op.
    # Blanket is not a wider blast radius here: the same cmdline always carries
    # rd.luks.uuid=<uuid>, which limits early boot to unlocking THIS container.
    if [[ "${LUKS_ALLOW_DISCARDS:-no}" == "yes" ]]; then
        params+=" rd.luks.allow-discards"
    fi

    printf '%s' "${params}"
}
