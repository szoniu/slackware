#!/usr/bin/env bash
# system.sh — Name, language, accounts, fstab and jobs of the installed system
#
# SYS_ROOT is empty in production; tests point the writers at a directory.
source "${LIB_DIR}/protection.sh"

# system_configure — Phase: what the setup program of Slackware asks about
# The formats are those of /usr/lib/setup in the official installer. Each has a
# reader in lib/resume.sh, which has to understand what is written here.
system_configure() {
    _set_hostname
    _set_timezone
    _set_locale
    _set_keymap
    _configure_slackpkg
    _run_setup_scripts
}

# _set_shell_line <file> <prefix> <value> — "<prefix><value>", exactly once
# Replaces the active line or adds one; comments stay.
_set_shell_line() {
    local file="$1" prefix="$2" value="$3" text
    text=$(awk -v prefix="${prefix}" -v line="${prefix}${value}" '
        index($0, prefix) == 1 { if (!done) print line; done = 1; next }
        { print }
        END { if (!done) print line }' "${file}") || return 1
    # Not mv: the file keeps its owner and mode
    printf '%s\n' "${text}" > "${file}"
}

# _set_hostname — /etc/HOSTNAME holds a full name, rc.M hands it to hostname
_set_hostname() {
    local etc="${SYS_ROOT:-}/etc" full="${HOSTNAME}.localdomain"
    echo "${full}" > "${etc}/HOSTNAME"
    touch "${etc}/hosts"
    sed -i "/darkstar/d; /[[:space:]]${full//./\\.}[[:space:]]/d" "${etc}/hosts"
    printf '127.0.0.1\t\t%s %s\n' "${full}" "${HOSTNAME}" >> "${etc}/hosts"
    einfo "Host name: ${full}"
}

# _set_timezone — a link, as timeconfig makes it, and a clock kept in UTC
_set_timezone() {
    local root="${SYS_ROOT:-}" zone="${TIMEZONE}"
    if [[ ! -f "${root}/usr/share/zoneinfo/${zone}" ]]; then
        record_problem "Time zone '${zone}' does not exist - set to UTC (change it with timeconfig)"
        zone="UTC"
    fi
    rm -f "${root}/etc/localtime" "${root}/etc/localtime-copied-from"
    ln -s "/usr/share/zoneinfo/${zone}" "${root}/etc/localtime"
    {
        echo "# /etc/hardwareclock"
        echo "#"
        echo "# Tells how the hardware clock time is stored."
        echo "# You should run timeconfig to edit this file."
        echo
        echo "UTC"
    } > "${root}/etc/hardwareclock"
    einfo "Time zone: ${zone}"
}

# _set_locale — LANG for login shells
_set_locale() {
    local root="${SYS_ROOT:-}" lang="${LOCALE}"
    if [[ ! -d "${root}/usr/lib64/locale/${lang%.UTF-8}.utf8" ]]; then
        record_problem "Language '${lang}' is not in the system - set to en_US.UTF-8"
        lang="en_US.UTF-8"
    fi
    _set_shell_line "${root}/etc/profile.d/lang.sh" "export LANG=" "${lang}"
    if [[ -f "${root}/etc/profile.d/lang.csh" ]]; then
        _set_shell_line "${root}/etc/profile.d/lang.csh" "setenv LANG " "${lang}"
    fi
    einfo "Language: ${lang}"
}

# _set_keymap — the console keyboard; rc.M runs the script when it is executable
_set_keymap() {
    local root="${SYS_ROOT:-}" map="${KEYMAP:-us}" found
    found=$(find "${root}/usr/share/kbd/keymaps" -name "${map}.map.gz" 2>/dev/null | head -1) || found=""
    if [[ -z "${found}" ]]; then
        record_problem "Keyboard map '${map}' does not exist - the console keeps the US layout"
        return 0
    fi
    {
        echo "#!/bin/sh"
        echo "# Load the keyboard map. More maps are in /usr/share/kbd/keymaps."
        echo "if [ -x /usr/bin/loadkeys ]; then"
        echo " /usr/bin/loadkeys ${map}.map"
        echo "fi"
    } > "${root}/etc/rc.d/rc.keymap"
    chmod 755 "${root}/etc/rc.d/rc.keymap"
    einfo "Console keyboard: ${map}"
}

# _configure_slackpkg — one server, the signing key and the -current switch
#
# Without the key slackpkg downloads one by itself on the first update; without
# the "current" file it stops to ask whether -current is really wanted.
_configure_slackpkg() {
    local root="${SYS_ROOT:-}" file gpg
    file="${root}/etc/slackpkg/mirrors"
    if [[ ! -f "${file}" ]]; then
        record_problem "slackpkg is not installed - the system has no tool for updates"
        return 0
    fi
    sed -i -E 's|^[[:space:]]*([a-z]+://)|# \1|' "${file}"
    echo "$(slackware_mirror)/${SLACKWARE_TREE}/" >> "${file}"
    mkdir -p "${root}/var/lib/slackpkg"
    touch "${root}/var/lib/slackpkg/current"

    # When gpg makes this directory itself it also turns on its key daemon. Its socket
    # is in /run/user/0, which goes with the last login of root: from then on every
    # package of an upgrade waited 20 seconds for it (29.12.2026, test machine).
    mkdir -p "${root}/root" && ( umask 077; mkdir -p "${root}/root/.gnupg" ) || \
        record_problem "Cannot create ${root}/root/.gnupg for the Slackware key"
    # slackpkg takes the first of these it finds, each has its own keyring
    for gpg in gpg1 gpg2 gpg; do
        command -v "${gpg}" &>/dev/null || continue
        try "Importing the Slackware key for slackpkg (${gpg})" \
            env HOME="${root}/root" "${gpg}" --batch --import "${DATA_DIR}/slackware-key.asc"
    done
    # Daemons gpg has started would keep the target busy after the installation
    HOME="${root}/root" gpgconf --kill all &>/dev/null || true
    einfo "slackpkg: $(tail -1 "${file}")"
}

# _run_setup_scripts — Scripts the packages leave for after the installation
#
# Only those that do not ask anything: certificates, fonts, MIME types, icons.
# The rest are dialogs about things already settled here (time zone, services,
# boot loader) or not needed (mouse on the console, LILO).
_run_setup_scripts() {
    local root="${SYS_ROOT:-}" script name
    for script in "${root}"/var/lib/pkgtools/setup/setup.*; do
        name="${script##*/setup.}"
        case "${name}" in
            0[2-9].*|1[0-9].*|htmlview|cups-genppdupdate) ;;
            *) continue ;;
        esac
        [[ -x "${script}" ]] || continue
        # shellcheck disable=SC2016  # expanded by the inner bash
        try "Running setup script ${name}" \
            bash -c 'cd "$1/" && "./var/lib/pkgtools/setup/setup.$2" / "$3" < /dev/null' _ "${root}" "${name}" "${ROOT_PARTITION:-}"
    done
    # setup.11.cacerts hides its errors, and without the result https does not work
    if [[ -d "${root}/etc/ssl/certs" && ! -s "${root}/etc/ssl/certs/ca-certificates.crt" ]]; then
        record_problem "The list of certificate authorities is empty - run update-ca-certificates --fresh"
    fi
}

# _boot_problem <text> <phase>... — note a problem and have the phases repeated
# Their checkpoints say "done"; without this every --resume would skip them and
# stop at the same check again. Adds to the caller's list.
_boot_problem() {
    local phase
    problems+=("$1")
    shift
    for phase in "$@"; do checkpoint_forget "${phase}"; done
}

# system_finalize — Last phase: would this system start?
# Everything above can report success while a file is missing. Checked here, so
# that the answer comes from the installer and not from a black screen.
system_finalize() {
    local root="${SYS_ROOT:-}" cfg entry kernel initrd file ok=0
    local -a problems=()
    cfg="${root}${GRUB_CFG}"
    # The first menu entry is the one that starts by itself
    entry=$(awk '/^[[:space:]]*menuentry / { if (seen++) exit } seen { print }' "${cfg}" 2>/dev/null) || entry=""
    kernel=$(sed -nE 's#^[[:space:]]*linux[[:space:]]+[^[:space:]]*(/vmlinuz-[^[:space:]]+).*#\1#p' <<< "${entry}" | head -1) || kernel=""
    # Several files on one line: the microcode packages of the full set come before
    # the initrd itself. GRUB stops at the first one it cannot find.
    initrd=$(awk '$1 == "initrd" { for (i = 2; i <= NF; i++) { sub(/^.*\//, "", $i); print $i } exit }' <<< "${entry}")
    for file in ${initrd}; do
        if [[ ! -s "${root}/boot/${file}" ]]; then ok=0; break; fi
        if [[ "${file}" == initrd-* ]]; then ok=1; fi
    done
    if [[ -z "${kernel}" || ! -s "${root}/boot${kernel}" ]]; then _boot_problem "${GRUB_CFG} does not start an existing kernel" bootloader; fi
    if [[ ${ok} -eq 0 ]]; then _boot_problem "${GRUB_CFG} does not load an existing initrd" initrd bootloader; fi
    if btrfs_root_on_subvolume && [[ "${entry}" != *"rootflags=subvol=@"* ]]; then
        _boot_problem "${GRUB_CFG} does not name the @ subvolume" bootloader
    fi
    if [[ -z "$(find "${root}/boot/efi/EFI/${EFI_BOOTLOADER_ID}" -name 'grub*.efi' -size +0 2>/dev/null)" ]]; then
        _boot_problem "no boot loader on the EFI partition" bootloader
    fi
    if ! awk '$1 !~ /^#/ && $2 == "/" { ok = 1 } END { exit !ok }' "${root}/etc/fstab" 2>/dev/null; then
        _boot_problem "/etc/fstab has no root filesystem" fstab initrd
    fi
    if [[ ${#problems[@]} -gt 0 ]]; then
        local problem
        for problem in "${problems[@]}"; do eerror "  - ${problem}"; done
        die "The installed system would not start: ${problems[0]}. Run ./install.sh --resume to repeat the steps behind it."
    fi
    einfo "The installed system has a kernel, an initrd, a boot loader and an fstab"
}

# generate_fstab — Generate /etc/fstab
generate_fstab() {
    einfo "Generating /etc/fstab..."

    # FSTAB_ROOT is empty in production; tests write elsewhere
    local fstab="${FSTAB_ROOT:-}/etc/fstab"

    {
        echo "# /etc/fstab"
        echo "# Generated by ${INSTALLER_NAME} v${INSTALLER_VERSION}"
        echo "#"
        echo "# <fs>                                  <mountpoint>  <type>  <opts>                                  <dump/pass>"

        # Root filesystem
        local root_uuid
        root_uuid=$(get_uuid "${ROOT_PARTITION}") || true

        if [[ -n "${root_uuid}" ]]; then
            if [[ "${FILESYSTEM}" == "btrfs" && -n "${BTRFS_SUBVOLUMES:-}" ]]; then
                local -a parts
                IFS=':' read -ra parts <<< "${BTRFS_SUBVOLUMES}"
                local idx
                for (( idx = 0; idx < ${#parts[@]}; idx += 2 )); do
                    local subvol="${parts[$idx]}"
                    local mpoint="${parts[$((idx + 1))]}"
                    local pass=2
                    [[ "${mpoint}" == "/" ]] && pass=1
                    echo "UUID=${root_uuid}   ${mpoint}          btrfs   subvol=${subvol},compress=zstd,noatime,defaults  0 ${pass}"
                done
            else
                local root_opts="noatime,defaults"
                [[ "${FILESYSTEM}" == "btrfs" ]] && root_opts="compress=zstd,${root_opts}"
                echo "UUID=${root_uuid}   /             ${FILESYSTEM}    ${root_opts}        0 1"
            fi
        else
            echo "${ROOT_PARTITION}              /             ${FILESYSTEM:-btrfs}     noatime,defaults        0 1"
        fi

        # ESP partition
        if [[ -n "${ESP_PARTITION:-}" ]]; then
            local esp_uuid
            esp_uuid=$(get_uuid "${ESP_PARTITION}") || true
            if [[ -n "${esp_uuid}" ]]; then
                echo "UUID=${esp_uuid}   /boot/efi     vfat    noatime,defaults        0 2"
            else
                echo "${ESP_PARTITION}              /boot/efi     vfat    noatime,defaults        0 2"
            fi
        fi

        # Swap partition
        if [[ "${SWAP_TYPE:-}" == "partition" && -n "${SWAP_PARTITION:-}" ]]; then
            local swap_uuid
            swap_uuid=$(get_uuid "${SWAP_PARTITION}") || true
            if [[ -n "${swap_uuid}" ]]; then
                echo "UUID=${swap_uuid}   none          swap    sw              0 0"
            else
                echo "${SWAP_PARTITION}              none          swap    sw              0 0"
            fi
        fi

        # As the official installer writes them. rc.udev runs "mount /dev/shm",
        # which does nothing without its line here.
        echo "devpts            /dev/pts      devpts  gid=5,mode=620          0 0"
        echo "proc              /proc         proc    defaults                0 0"
        echo "tmpfs             /dev/shm      tmpfs   nosuid,nodev,noexec     0 0"

        # No tmpfs on /tmp: Slackware does not use one, and source builds unpack
        # there — a Rust build in RAM would not fit on a small machine.

    } > "${fstab}"

    einfo "fstab generated"
}

# _set_password_hash — chpasswd with the hash in neither argv nor the log
#
# try() logs the whole command, and argv is visible to everyone in `ps`; the
# environment of a root process is not.
_set_password_hash() {
    local user="$1" hash="$2"
    _PASSWORD_HASH="${hash}" try "Setting password for ${user}" \
        bash -c 'printf "%s:%s\n" "$1" "${_PASSWORD_HASH}" | chpasswd -e' -- "${user}"
}

# _root_password_is_empty — SHADOW_FILE is overridable for tests
_root_password_is_empty() {
    grep -q '^root::' "${SHADOW_FILE:-/etc/shadow}" 2>/dev/null
}

# _finish_account <user> — What useradd does after it has written /etc/passwd
#
# That file goes straight to the disk, the group and the home directory follow. A
# power cut in between, and the resumed run found the account, took it for complete
# and left the user without a home directory (29.12.2026, in the test machine).
# Nobody has logged in yet, so files from /etc/skel can be written again.
_finish_account() {
    local user="$1" uid gid home mode owner
    IFS=: read -r _ _ uid gid _ home _ < <(awk -F: -v u="${user}" '$1 == u { print; exit }' "${PASSWD_FILE:-/etc/passwd}") || true
    [[ -n "${gid:-}" ]] || return 0
    if ! awk -F: -v g="${gid}" '$3 == g { found = 1 } END { exit !found }' "${GROUP_FILE:-/etc/group}"; then
        try "Creating group ${user}" groupadd -g "${gid}" "${user}"
    fi
    [[ "${home}" == /home/?* ]] || return 0
    home="${SYS_ROOT:-}${home}"
    # Copying /etc/skel would also give the directory itself the mode of that one.
    # useradd makes it with mode 0 as root, and only at the end gives it to the user with
    # HOME_MODE or what UMASK leaves. So what is there counts only if it is his.
    read -r owner mode < <(stat -c '%u %a' "${home}" 2>/dev/null || true) || true
    if [[ "${owner:-}" != "${uid}" || "${mode:-0}" == "0" ]]; then
        mode=$(awk '$1 == "HOME_MODE" { h = $2 } $1 == "UMASK" { u = $2 } END { print h, u }' "${SYS_ROOT:-}/etc/login.defs" 2>/dev/null) || mode=""
        if [[ "${mode}" =~ ^([0-7]+)\  ]]; then mode="${BASH_REMATCH[1]}"
        elif [[ "${mode}" =~ ^\ ([0-7]+)$ ]]; then mode=$(printf '%o' $(( 0777 & ~8#${BASH_REMATCH[1]} )))
        else mode=755; fi
    fi
    try "Creating ${home}" mkdir -p "${home}"
    try "Opening ${home}" chmod 700 "${home}"
    try "Filling ${home}" cp -a "${SYS_ROOT:-}/etc/skel/." "${home}/"
    # The mode first: whoever finds the directory in his hands takes it for finished
    try "Setting the mode of ${home}" chmod "${mode}" "${home}"
    try "Giving ${home} to ${user}" chown -R "${uid}:${gid}" "${home}"
}

# _drop_account_leftovers — What a power cut leaves behind useradd and chpasswd
#
# They write a new /etc/shadow as shadow.cioXXXXXX and rename it. Cut in between, the
# finished system kept a copy with password hashes for good (29.12.2026, in the test
# machine). Nobody else changes accounts in here, so a lock is a leftover, too.
_drop_account_leftovers() {
    local file left
    for file in passwd shadow group gshadow subuid subgid; do
        for left in "${SYS_ROOT:-}/etc/${file}".cio?????? "${SYS_ROOT:-}/etc/${file}".[0-9]* "${SYS_ROOT:-}/etc/${file}.lock"; do
            if [[ -e "${left}" ]]; then try "Removing ${left}" rm -f "${left}"; fi
        done
    done
}

# system_create_users — Create root password and user account
system_create_users() {
    einfo "Creating users..."
    _drop_account_leftovers

    # Slackware ships root with an EMPTY password (root:: in /etc/shadow), so a
    # skipped or failed step here leaves a system anyone can log into as root.
    # Without a hash the account is locked instead.
    if [[ -n "${ROOT_PASSWORD_HASH:-}" ]]; then
        _set_password_hash root "${ROOT_PASSWORD_HASH}"
    else
        ewarn "ROOT_PASSWORD_HASH is empty - locking the root password"
        ewarn "To set one later: boot a live medium, chroot in and run 'passwd'."
        try "Locking the root password" usermod -p '!' root
    fi
    if [[ "${DRY_RUN:-0}" != "1" ]] && _root_password_is_empty; then
        die "root still has an empty password - anyone could log in as root. Aborting."
    fi

    # Create regular user
    if [[ -n "${USERNAME:-}" ]]; then
        local groups="${USER_GROUPS:-${DEFAULT_USER_GROUPS}}"

        # Filter out groups that don't exist on the target system
        local valid_groups=""
        local g
        IFS=',' read -ra _groups <<< "${groups}"
        for g in "${_groups[@]}"; do
            # The file, not getent: that one comes with the full glibc package, and
            # without it every group looked missing and was left out
            if awk -F: -v g="${g}" '$1 == g { found = 1 } END { exit !found }' "${GROUP_FILE:-/etc/group}" 2>/dev/null; then
                valid_groups+="${valid_groups:+,}${g}"
            else
                ewarn "Group '${g}' does not exist, skipping"
            fi
        done
        groups="${valid_groups:-wheel}"

        einfo "Creating user: ${USERNAME}"
        local -a gecos=()
        [[ -n "${USER_FULLNAME:-}" ]] && gecos=(-c "${USER_FULLNAME}")
        if ! id "${USERNAME}" &>/dev/null; then
            try "Creating user ${USERNAME}" \
                useradd -m -G "${groups}" -s /bin/bash "${gecos[@]}" "${USERNAME}"
        else
            # Left by an interrupted run: finish what useradd would have done.
            # Anything else with this name is not ours to take over.
            local uid
            uid=$(id -u "${USERNAME}" 2>/dev/null) || uid=""
            if [[ "${uid}" =~ ^[0-9]+$ && ${uid} -lt 1000 ]]; then
                die "'${USERNAME}' is a system account of Slackware - choose another user name"
            fi
            try "Updating user ${USERNAME}" \
                usermod -G "${groups}" -s /bin/bash "${gecos[@]}" "${USERNAME}"
            _finish_account "${USERNAME}"
        fi

        if [[ -n "${USER_PASSWORD_HASH:-}" ]]; then
            _set_password_hash "${USERNAME}" "${USER_PASSWORD_HASH}"
        fi

        if ! _configure_sudo_wheel; then
            # With root locked and no working sudo, nobody can administer — or in the worst case even log into —
            # this machine. That is worth aborting for, not warning about.
            if [[ -z "${ROOT_PASSWORD_HASH:-}" ]]; then
                die "Could not grant sudo to the wheel group and root has no password - the installed system would be unadministrable."
            fi
            ewarn "Could not grant sudo to the wheel group - ${USERNAME} will have to su to root."
        fi

        einfo "User ${USERNAME} created with groups: ${groups}"
    fi
}

# _configure_sudo_wheel — grant sudo to the wheel group
#
# Used to be two `sed`s un-commenting the %wheel line in /etc/sudoers, both with
# `|| true`. If upstream ever changes that comment (a space, a tab, a different
# variant of the entry), neither pattern matches, `|| true` swallows it and the
# user gets a system with NO sudo — discovered after the first boot, on a machine
# whose root account ships locked.
#
# A drop-in is deterministic: it does not depend on the contents of a
# package-managed file, and `visudo -cf` verifies the result. A syntax error in
# sudoers locks sudo out for everyone, so the check is not optional.
# SUDO_ROOT is empty in production; it exists so this is testable off a live machine.
_configure_sudo_wheel() {
    local root="${SUDO_ROOT:-}"
    local sudoers="${root}/etc/sudoers"
    local dropin="${root}/etc/sudoers.d/10-wheel"

    # No /etc/sudoers at all means the sudo package is not installed. Writing a drop-in then produces a file nothing will ever read, and the
    # function would report success, defeating the die() gate below it.
    if [[ ! -f "${sudoers}" ]]; then
        eerror "${sudoers} does not exist - sudo is not installed, a drop-in would be dead weight"
        return 1
    fi

    # The whole approach rests on one condition: /etc/sudoers must actually pull
    # the directory in. Modern sudo writes `@includedir`, older ones `#includedir`
    # — both are live directives, not comments.
    if ! grep -Eq '^[[:space:]]*[#@]includedir[[:space:]]+/etc/sudoers\.d' "${sudoers}"; then
        ewarn "/etc/sudoers does not include /etc/sudoers.d - falling back to editing it directly"
        sed -i 's/^# \(%wheel ALL=(ALL:ALL) ALL\)/\1/' "${sudoers}" 2>/dev/null || true
        sed -i 's/^# \(%wheel ALL=(ALL) ALL\)/\1/' "${sudoers}" 2>/dev/null || true
        if grep -Eq '^[[:space:]]*%wheel[[:space:]]+ALL=' "${sudoers}"; then
            einfo "Granted sudo to wheel (edited /etc/sudoers)"
            return 0
        fi
        eerror "Could not enable sudo for the wheel group in ${sudoers#"${root}"}"
        return 1
    fi

    mkdir -p "${root}/etc/sudoers.d" || return 1
    printf '%%wheel ALL=(ALL:ALL) ALL\n' > "${dropin}" || return 1
    chmod 0440 "${dropin}" || return 1

    # visudo may be missing in a minimal chroot — that is a reason to skip the
    # check, not to undo a drop-in whose content we control and know is valid.
    if command -v visudo >/dev/null 2>&1; then
        if ! visudo -cf "${dropin}" >/dev/null 2>&1; then
            rm -f "${dropin}"
            eerror "visudo rejected ${dropin#"${root}"} - removed it rather than risk locking sudo out"
            return 1
        fi
    else
        ewarn "visudo not available - ${dropin#"${root}"} written without syntax verification"
    fi

    einfo "Granted sudo to wheel (${dropin#"${root}"}, mode 0440)"
    return 0
}

# _disk_is_rotational — true for a spinning disk
#
# Returns 1 (not rotational) when the answer is unknown as well. That is the
# deliberate direction: `fstrim -av` skips filesystems whose device does not
# support discard, so scheduling it on a device we cannot classify costs
# nothing, while NOT scheduling it on an unusual storage stack (dm, md, virtio,
# an NVMe behind a controller that hides the attribute) would silently drop TRIM
# on the machines most likely to need it.
_disk_is_rotational() {
    local disk="$1"
    local root="${TRIM_ROOT:-}"
    local name attr

    name="$(basename "${disk}")"
    attr="${root}/sys/block/${name}/queue/rotational"

    [[ -r "${attr}" ]] || return 1
    [[ "$(cat "${attr}" 2>/dev/null)" == "1" ]]
}

# setup_periodic_trim — weekly fstrim for SSDs
#
# There is no fstrim.timer without systemd. Slackware's crontab runs everything
# in /etc/cron.weekly, so one script is enough.
#
# A weekly job rather than `discard=async` in the mount options, deliberately:
# one script covers every filesystem (btrfs, ext4, xfs) and a weekly batch cannot
# stall I/O the way continuous discard does on cheap SSDs.
setup_periodic_trim() {
    local root="${TRIM_ROOT:-}"
    local disk="${TARGET_DISK:-}"

    if [[ -z "${disk}" ]]; then
        ewarn "No target disk known - skipping periodic TRIM setup"
        return 0
    fi

    if _disk_is_rotational "${disk}"; then
        einfo "Skipping periodic TRIM: ${disk} is a rotational disk"
        return 0
    fi

    mkdir -p "${root}/etc/cron.weekly"
    cat > "${root}/etc/cron.weekly/fstrim" << 'EOF'
#!/bin/sh
# Weekly TRIM — installed by the Slackware installer.
# `-a` covers every mounted filesystem that supports discard; without
# --quiet-unsupported the others would send mail to root every week.
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH
exec fstrim --quiet-unsupported -av
EOF
    chmod 0755 "${root}/etc/cron.weekly/fstrim"

    einfo "Weekly TRIM scheduled (/etc/cron.weekly/fstrim)"

    # dm-crypt does not pass discard through unless the mapping is opened with
    # allow-discards. Saying "scheduled" and nothing more would be misleading.
    if [[ "${LUKS_ENABLED:-no}" == "yes" && "${LUKS_ALLOW_DISCARDS:-no}" != "yes" ]]; then
        ewarn "LUKS is enabled: the weekly job will NOT trim the encrypted root."
    fi
}
