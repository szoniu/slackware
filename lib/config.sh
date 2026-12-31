#!/usr/bin/env bash
# config.sh — Save, load and validate the configuration
source "${LIB_DIR}/protection.sh"

# config_save — Write all CONFIG_VARS as VARIABLE='value' lines
config_save() {
    local file="${1:-${CONFIG_FILE}}"
    local dir
    dir="$(dirname "${file}")"
    mkdir -p "${dir}"

    # The file contains password hashes. umask covers a new file, chmod one that
    # is already there.
    (
        umask 077
        : >> "${file}"
        chmod 600 "${file}"
        {
            echo "#!/usr/bin/env bash"
            echo "# Slackware TUI Installer configuration"
            echo "# Generated: $(date -Iseconds)"
            echo "# Version: ${INSTALLER_VERSION}"
            echo ""

            local var
            for var in "${CONFIG_VARS[@]}"; do
                if [[ -n "${!var+x}" ]]; then
                    # Use ${VAR@Q} for safe quoting
                    echo "${var}=${!var@Q}"
                fi
            done
        } > "${file}"
    )

    einfo "Configuration saved to ${file}"
}

# _is_config_var — is this a name the installer knows?
_is_config_var() {
    local known
    for known in "${CONFIG_VARS[@]}"; do
        if [[ "$1" == "${known}" ]]; then return 0; fi
    done
    return 1
}

# _config_unquote — Read one shell-quoted value WITHOUT executing anything
# Usage: _config_unquote <variable to set> <text after the "=">
#
# config_load used to filter variable NAMES and then `source` the file, so a
# preset with HOSTNAME="$(...)" ran its command as root (void#40, gentoo#9).
# Accepted is what ${VAR@Q} produces ('...', \', $'...') plus what a person
# writes by hand: "..." and a bare word, both without anything the shell would
# expand. Everything else is an error, not a guess.
_config_unquote() {
    local -n _out="$1"
    local rest="$2" piece="" ch oct
    _out=""

    # Regexes in variables: quoting rules inside [[ =~ ]] are a trap of their own.
    local re_single="^'([^']*)'"
    local re_double='^"([^"$`\\]*)"'
    local re_bare='^[]A-Za-z0-9_./:@,+=%^{}~[-]+'
    local re_octal='^\\([0-7]{1,3})'
    local re_hex='^\\x([0-9A-Fa-f]{1,2})'

    while [[ -n "${rest}" ]]; do
        if [[ "${rest}" =~ ${re_single} || "${rest}" =~ ${re_double} ]]; then
            _out+="${BASH_REMATCH[1]}"
            rest="${rest:${#BASH_REMATCH[0]}}"
        elif [[ "${rest}" == "\\'"* ]]; then
            _out+="'"
            rest="${rest:2}"
        elif [[ "${rest}" == "\$'"* ]]; then
            rest="${rest:2}"
            while [[ "${rest}" != "'"* ]]; do
                [[ -n "${rest}" ]] || return 1    # no closing quote
                if [[ "${rest}" =~ ${re_octal} ]]; then
                    piece="${BASH_REMATCH[0]}"
                    printf -v oct '%03o' "$(( 8#${BASH_REMATCH[1]} & 255 ))"
                    printf -v ch '%b' "\\0${oct}"
                elif [[ "${rest}" =~ ${re_hex} ]]; then
                    piece="${BASH_REMATCH[0]}"
                    printf -v ch '%b' "${piece}"
                elif [[ "${rest}" == \\* ]]; then
                    piece="${rest:0:2}"
                    case "${piece}" in
                        \\\\|\\\'|\\\"|\\\?) ch="${piece:1}" ;;
                        \\a|\\b|\\e|\\E|\\f|\\n|\\r|\\t|\\v) printf -v ch '%b' "${piece}" ;;
                        *) return 1 ;;
                    esac
                else
                    piece="${rest%%[\\\']*}"
                    ch="${piece}"
                fi
                _out+="${ch}"
                rest="${rest:${#piece}}"
            done
            rest="${rest:1}"
        elif [[ "${rest}" =~ ${re_bare} ]]; then
            _out+="${BASH_REMATCH[0]}"
            rest="${rest:${#BASH_REMATCH[0]}}"
        elif [[ "${rest}" =~ ^[[:space:]]+(#.*)?$ ]]; then
            break    # trailing blanks or a comment
        else
            return 1
        fi
    done
    return 0
}

# config_load — Load configuration from file
#
# All or nothing: the file is read in full first, and a line that cannot be read
# rejects it. Skipping the line instead would install with a default the user
# never saw — on a file that decides which disk gets wiped.
config_load() {
    local file="${1:-${CONFIG_FILE}}"

    if [[ ! -f "${file}" ]]; then
        eerror "Configuration file not found: ${file}"
        return 1
    fi

    local -A loaded=()
    local line name value line_num=0 bad=0
    while IFS= read -r line || [[ -n "${line}" ]]; do
        (( line_num++ )) || true
        line="${line%$'\r'}"
        [[ "${line}" =~ ^[[:space:]]*(#.*)?$ ]] && continue

        if [[ ! "${line}" =~ ^[[:space:]]*([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
            eerror "${file}:${line_num}: not a VARIABLE='value' line"
            bad=1
            continue
        fi
        name="${BASH_REMATCH[1]}"
        value="${BASH_REMATCH[2]}"

        if ! _is_config_var "${name}"; then
            ewarn "Unknown variable at line ${line_num}: ${name} (skipping)"
            continue
        fi
        # The value itself stays out of the log: it may be a password hash.
        if ! _config_unquote value "${value}"; then
            eerror "${file}:${line_num}: ${name} is not a plain value (commands and variables are not allowed)"
            bad=1
            continue
        fi
        loaded["${name}"]="${value}"
    done < "${file}"

    if [[ ${bad} -ne 0 ]]; then
        eerror "Configuration NOT loaded from ${file}"
        return 1
    fi

    for name in "${!loaded[@]}"; do
        printf -v "${name}" '%s' "${loaded[${name}]}"
        # Password hashes stay out of the environment: every child process and
        # hook would inherit them.
        [[ "${name}" == *_PASSWORD_HASH ]] && continue
        # Intentional indirect export of the variable *named* by ${name}.
        # shellcheck disable=SC2163
        export "${name}"
    done

    # A btrfs config that never set a layout (a hand-written preset, or one saved
    # after the preset skip jumped over the filesystem screen) would otherwise
    # reach mount_filesystems with no subvolumes: nothing gets created and
    # `mount -o subvol=@` fails right after mkfs. Unset means "never chosen", so
    # take the default the screen offers; an explicit empty value (the user
    # declined subvolumes) is kept.
    if [[ "${FILESYSTEM:-}" == "btrfs" && -z "${BTRFS_SUBVOLUMES+x}" ]]; then
        BTRFS_SUBVOLUMES="${BTRFS_DEFAULT_SUBVOLUMES}"
        export BTRFS_SUBVOLUMES
        einfo "No btrfs subvolume layout in ${file} - using the default"
    fi

    einfo "Configuration loaded from ${file}"
}

# _validate_subvolumes — Print what is wrong with BTRFS_SUBVOLUMES, one per line
_validate_subvolumes() {
    local layout="$1"
    [[ -n "${layout}" ]] || return 0    # explicitly no subvolumes

    local -a parts
    IFS=':' read -ra parts <<< "${layout}"
    # read drops an empty field at the end, so a colon too many would go unnoticed
    if (( ${#parts[@]} % 2 != 0 )) || [[ "${layout}" == *: ]]; then
        echo "BTRFS_SUBVOLUMES='${layout}' - must be name:mountpoint pairs"
        return 0
    fi

    local i root_ok=0
    for (( i = 0; i < ${#parts[@]}; i += 2 )); do
        local name="${parts[i]}" mpoint="${parts[i+1]}"
        # No "." or ".." components: they would lead out of the target, or past
        # the /var check below
        if [[ ! "${name}" =~ ^[A-Za-z0-9@_-][A-Za-z0-9@_.-]*$ ]] || \
           [[ ! "${mpoint}" =~ ^(/|(/[A-Za-z0-9_.-]+)+)$ || "${mpoint}/" == */./* || "${mpoint}/" == */../* ]]; then
            echo "BTRFS_SUBVOLUMES: '${name}:${mpoint}' - bad name or mount point"
        fi
        if [[ "${name}" == "@" && "${mpoint}" == "/" ]]; then root_ok=1; fi
        case "${mpoint}" in
            /var|/var/lib|/var/lib/pkgtools|/var/lib/pkgtools/*)
                # The package database has to roll back together with /, or the
                # system claims packages that are not the ones on the disk.
                echo "BTRFS_SUBVOLUMES: ${mpoint} cannot be a separate subvolume (the package database lives there)" ;;
        esac
    done
    if [[ ${root_ok} -eq 0 ]]; then
        echo "BTRFS_SUBVOLUMES='${layout}' - the root has to be @:/"
    fi
}

# _unsnapshotable <layout> — the first mount point that has to go back together with
# the system: kernel, programs, settings. /usr/local is the owner's.
_unsnapshotable() {
    local -a parts
    local i
    IFS=':' read -ra parts <<< "$1"
    for (( i = 1; i < ${#parts[@]}; i += 2 )); do
        case "${parts[i]}" in
            /usr/local|/usr/local/*) ;;
            /boot|/boot/*|/usr|/usr/*|/etc|/etc/*|/lib|/lib/*|/lib64|/lib64/*|/bin|/sbin)
                echo "${parts[i]}"
                return 0 ;;
        esac
    done
}

# validate_config — Check configuration consistency before installation
# Prints error messages to stdout. Returns 0 if valid, 1 if errors found.
#
# _validate_phase_pending — is the phase that consumes a field still ahead?
#
# In "full" mode every phase is ahead by definition. In "resume" mode the
# answer comes from the checkpoints, which _copy_resume_data() has already
# copied into CHECKPOINT_DIR by the time the gate runs (lib/resume.sh) — so a
# field whose phase is done is not demanded. Unknown state answers "pending",
# which is the strict side.
_validate_phase_pending() {
    local mode="$1" phase="$2"
    [[ "${mode}" != "resume" ]] && return 0
    declare -F checkpoint_reached >/dev/null || return 0
    checkpoint_reached "${phase}" && return 1
    return 0
}

# _matches_ascii <text> <pattern> — With [a-z] meaning those 26 letters
# In en_US.UTF-8 bash counts "ł" among them, and useradd does not.
_matches_ascii() {
    local LC_ALL=C
    [[ "$1" =~ $2 ]]
}

# $1 — validation mode:
#   full   (default) every field the wizard collects must be present. Used by
#          the summary screen and by --install, where the config file is
#          expected to be complete.
#   resume a field is demanded only while the phase that consumes it is still
#          ahead. An inferred --resume config cannot recover USERNAME or the
#          password hashes (nothing readable stores them); demanding those would
#          turn every inferred resume into a full wizard run. Keying on the
#          checkpoint rather than on "MODE=resume" also closes the opposite
#          hole: a resume that crashed BEFORE the users phase still has to
#          carry account fields, or it would install a system nobody can log
#          into. Every other check applies in both modes.
validate_config() {
    local mode="${1:-full}"
    local -a errors=()

    # --- Required variables (must be non-empty) ---
    local -a required=(TARGET_DISK FILESYSTEM)
    _validate_phase_pending "${mode}" "system_config" && required+=(HOSTNAME TIMEZONE LOCALE)
    _validate_phase_pending "${mode}" "users"         && required+=("${ACCOUNT_VARS[@]}")
    local var
    for var in "${required[@]}"; do
        if [[ -z "${!var:-}" ]]; then
            errors+=("${var} is required but not set")
        fi
    done

    # --- Enum validation (only check if non-empty) ---
    # Anything but the whole disk is refused here, before the first write: a
    # preset asking for dual-boot must never end up as "wipe it all".
    if [[ "${PARTITION_SCHEME:-auto}" != "auto" ]]; then
        errors+=("PARTITION_SCHEME='${PARTITION_SCHEME}' - only auto (the whole disk) is supported")
    fi

    if [[ -n "${FILESYSTEM:-}" ]] && \
       [[ "${FILESYSTEM}" != "ext4" && "${FILESYSTEM}" != "btrfs" && "${FILESYSTEM}" != "xfs" ]]; then
        errors+=("FILESYSTEM='${FILESYSTEM}' - must be ext4, btrfs, or xfs")
    fi

    if [[ -n "${SWAP_TYPE:-}" ]] && \
       [[ "${SWAP_TYPE}" != "zram" && "${SWAP_TYPE}" != "partition" && "${SWAP_TYPE}" != "file" && "${SWAP_TYPE}" != "none" ]]; then
        errors+=("SWAP_TYPE='${SWAP_TYPE}' - must be zram, partition, file, or none")
    fi

    if [[ "${PACKAGE_SET:-full}" != "full" && "${PACKAGE_SET:-full}" != "minimal" ]]; then
        errors+=("PACKAGE_SET='${PACKAGE_SET}' - must be full or minimal (minimal is for tests)")
    fi

    for var in ENABLE_SNAPSHOTS LUKS_ENABLED LUKS_ALLOW_DISCARDS HIBERNATION; do
        if [[ "${!var:-no}" != "no" && "${!var:-no}" != "yes" ]]; then
            errors+=("${var}='${!var}' - must be yes or no")
        fi
    done

    # --- btrfs layout and snapshots ---
    # An unset layout is fine: config_load fills in the default.
    local layout="${BTRFS_SUBVOLUMES-${BTRFS_DEFAULT_SUBVOLUMES}}" problem
    if [[ "${FILESYSTEM:-}" == "btrfs" ]]; then
        while IFS= read -r problem; do
            [[ -n "${problem}" ]] && errors+=("${problem}")
        done < <(_validate_subvolumes "${layout}")
    fi

    if [[ "${ENABLE_SNAPSHOTS:-no}" == "yes" ]]; then
        if [[ "${FILESYSTEM:-}" != "btrfs" ]]; then
            errors+=("ENABLE_SNAPSHOTS=yes requires FILESYSTEM=btrfs (got '${FILESYSTEM:-unset}')")
        elif problem=$(_unsnapshotable "${layout}"); [[ -n "${problem}" ]]; then
            errors+=("ENABLE_SNAPSHOTS=yes, but ${problem} has a subvolume of its own - a snapshot of the system would not contain it")
        elif [[ ":${layout}:" != *":@snapshots:/.snapshots:"* ]]; then
            errors+=("ENABLE_SNAPSHOTS=yes requires @snapshots:/.snapshots in BTRFS_SUBVOLUMES")
        fi
    fi

    # --- LUKS ---
    # A stale yes from a preset would otherwise sit in the config claiming a
    # security trade-off that nothing acts on — the option only has meaning
    # for a container this installer opens.
    if [[ "${LUKS_ALLOW_DISCARDS:-no}" == "yes" && "${LUKS_ENABLED:-no}" != "yes" ]]; then
        errors+=("LUKS_ALLOW_DISCARDS=yes requires LUKS_ENABLED=yes")
    fi

    if [[ "${LUKS_ENABLED:-no}" == "yes" ]]; then
        # disk_plan_auto assigns LUKS_PARTITION and runs AFTER this gate on every
        # path, so an empty value is normal before it. ROOT_PARTITION pointing at
        # a mapper node proves the plan already ran; then an empty one is a real
        # defect: crypttab and the GRUB cmdline have no UUID to point at.
        if [[ -z "${LUKS_PARTITION:-}" && "${ROOT_PARTITION:-}" == /dev/mapper/* ]]; then
            errors+=("LUKS_ENABLED=yes and root is ${ROOT_PARTITION}, but LUKS_PARTITION is empty")
        fi
        # Memory pages, keys included, would land on the disk in the clear.
        if [[ "${SWAP_TYPE:-}" == "partition" ]]; then
            errors+=("SWAP_TYPE=partition is not encrypted - with LUKS choose zram, a swap file or none")
        fi
        if [[ " ${LUKS_VARIANTS[*]} " != *" ${LUKS_VARIANT:-${LUKS_VARIANT_DEFAULT}} "* ]]; then
            errors+=("LUKS_VARIANT='${LUKS_VARIANT}' - must be one of: ${LUKS_VARIANTS[*]}")
        fi
        if ! is_dm_name "${LUKS_NAME:-cryptroot}"; then
            errors+=("LUKS_NAME='${LUKS_NAME}' - only letters, digits, underscore and hyphen")
        fi
    fi

    # --- Format validation ---
    # Hostname: RFC 1123
    if [[ -n "${HOSTNAME:-}" ]] && \
       ! _matches_ascii "${HOSTNAME}" '^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$'; then
        errors+=("HOSTNAME='${HOSTNAME}' - invalid (RFC 1123: alphanumeric + hyphens, 1-63 chars)")
    fi

    # The same rule useradd applies; the name also becomes a path under /home.
    if [[ -n "${USERNAME:-}" ]] && \
       ! _matches_ascii "${USERNAME}" '^[a-z_][a-z0-9_-]{0,31}$'; then
        errors+=("USERNAME='${USERNAME}' - only lowercase letters, digits, underscore and hyphen")
    elif [[ -n "${USERNAME:-}" && "${SYSTEM_ACCOUNTS}" == *" ${USERNAME} "* ]]; then
        errors+=("USERNAME='${USERNAME}' - Slackware uses this name for a system account")
    fi

    # The hash goes to chpasswd as "user:hash" lines; a line break in it would
    # set the password of another account.
    for var in ROOT_PASSWORD_HASH USER_PASSWORD_HASH; do
        if [[ "${!var:-}" == *[:[:space:]]* ]]; then
            errors+=("${var} - is not a password hash (contains a colon or white space)")
        fi
    done

    # A colon separates /etc/passwd fields, so useradd rejects it
    if [[ "${USER_FULLNAME:-}" == *[:$'\n']* ]]; then
        errors+=("USER_FULLNAME - cannot contain a colon or a line break")
    fi

    if [[ -n "${LOCALE:-}" ]] && \
       [[ ! "${LOCALE}" =~ ^[a-z]{2,3}_[A-Z]{2}\.UTF-8$ ]]; then
        errors+=("LOCALE='${LOCALE}' - must match xx_XX.UTF-8 format")
    fi

    if [[ -n "${KEYMAP:-}" && ! "${KEYMAP}" =~ ^[A-Za-z0-9_][A-Za-z0-9_.-]*$ ]]; then
        errors+=("KEYMAP='${KEYMAP}' - only letters, digits, dot, underscore and hyphen")
    fi

    if [[ -n "${TIMEZONE:-}" ]] && \
       [[ ! "${TIMEZONE}" =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]]; then
        errors+=("TIMEZONE='${TIMEZONE}' - must look like Europe/Warsaw")
    fi

    # http:// is upgraded by slackware_mirror() at runtime; anything else is fatal.
    # Quotes and backslashes would mean something in the config file curl reads.
    if [[ -n "${MIRROR_URL:-}" && ! "${MIRROR_URL}" =~ ^https?://[A-Za-z0-9._~:/%+-]+$ ]]; then
        errors+=("MIRROR_URL='${MIRROR_URL}' - must be an http(s):// URL without special characters")
    fi

    # The size is used once: by the disks phase for a partition, by the swap
    # phase for a file. An inferred --resume config past that point has none.
    local size_phase=""
    case "${SWAP_TYPE:-}" in
        partition) size_phase="disks" ;;
        file)      size_phase="swap" ;;
    esac
    # Nine digits are a petabyte; more is a size in bytes, and sfdisk would give the
    # whole disk to swap without a word
    if [[ -n "${size_phase}" && ! "${SWAP_SIZE_MIB:-}" =~ ^[1-9][0-9]{0,8}$ ]] && \
       _validate_phase_pending "${mode}" "${size_phase}"; then
        errors+=("SWAP_TYPE=${SWAP_TYPE} requires SWAP_SIZE_MIB, a number of MiB (got '${SWAP_SIZE_MIB:-}')")
    fi

    # --- Hibernation ---
    if [[ "${HIBERNATION:-no}" == "yes" ]]; then
        problem=$(hibernation_problem)
        if [[ -n "${problem}" ]]; then errors+=("HIBERNATION=yes ${problem}"); fi
    fi

    # --- Block device checks (skip in DRY_RUN) ---
    if [[ "${DRY_RUN:-0}" != "1" && -n "${TARGET_DISK:-}" ]]; then
        if [[ ! -b "${TARGET_DISK}" ]]; then
            errors+=("TARGET_DISK='${TARGET_DISK}' - block device does not exist")
        elif problem=$(disk_problem "${TARGET_DISK}"); [[ -n "${problem}" ]]; then
            errors+=("TARGET_DISK='${TARGET_DISK}' - ${problem}")
        elif [[ "${PACKAGE_SET:-full}" == "full" ]]; then
            local bytes root_mib need=${MIN_ROOT_MIB}
            bytes=$(disk_size_bytes "${TARGET_DISK}")
            if [[ ! "${bytes}" =~ ^[0-9]+$ ]]; then
                :    # not known: nothing to compare
            elif (( bytes < MIN_DISK_BYTES )); then
                errors+=("TARGET_DISK='${TARGET_DISK}' - $(( bytes / 1000000000 )) GB is too small, the full package set needs $(( MIN_DISK_BYTES / 1000000000 )) GB")
            else
                # A disk that is large enough can still be eaten up by swap, and it
                # would show after an hour, on a disk already erased
                root_mib=$(( bytes / 1048576 - ESP_SIZE_MIB ))
                if [[ "${SWAP_TYPE:-}" == @(partition|file) && "${SWAP_SIZE_MIB:-}" =~ ^[1-9][0-9]{0,8}$ ]]; then
                    root_mib=$(( root_mib - SWAP_SIZE_MIB ))
                fi
                if [[ "${FILESYSTEM:-}" == "btrfs" ]]; then need=${MIN_ROOT_MIB_BTRFS}; fi
                if (( root_mib < need )); then
                    errors+=("TARGET_DISK='${TARGET_DISK}' - $(( root_mib / 1024 )) GiB are left for the system on ${FILESYSTEM:-?}, the full package set needs $(( need / 1024 )) GiB. Use a larger disk, less swap or btrfs")
                fi
            fi
        fi
    fi

    # --- Output ---
    if [[ ${#errors[@]} -gt 0 ]]; then
        local err
        for err in "${errors[@]}"; do
            echo "- ${err}"
        done
        return 1
    fi

    return 0
}

# validate_config_gate — Pre-flight validation for entry points that skip the
# summary screen.
#
# validate_config() used to have exactly ONE production caller (tui/summary.sh),
# so `--install` (config file straight to screen_progress) and the inferred
# `--resume` path ran with NO gate at all: a hand-edited preset or a value
# recovered from a half-installed system went to the destructive phases with its
# enums, block devices and cross-field consistency unchecked (void#27).
#
# Called from screen_progress() before anything touches the disk. On the wizard
# path this repeats the summary screen's check, which is free and keeps the gate
# in one place rather than three.
#
# Failure handling differs by context on purpose:
#   - non-interactive: die, because there is nobody to fix the config and the
#     next step formats a disk.
#   - interactive: show the errors and offer the wizard, which is the friendlier
#     answer on --resume after a crash — the alternative is telling someone
#     mid-recovery to go hand-edit a file.
validate_config_gate() {
    local mode="full"
    [[ "${MODE:-}" == "resume" ]] && mode="resume"

    local errors
    errors=$(validate_config "${mode}") && return 0

    eerror "Configuration validation failed:"
    local line
    while IFS= read -r line; do
        [[ -n "${line}" ]] && eerror "  ${line}"
    done <<< "${errors}"

    if [[ "${NON_INTERACTIVE:-0}" == "1" ]] || ! declare -F dialog_yesno >/dev/null; then
        die "Refusing to start the installation with an invalid configuration"
    fi

    # dialog/whiptail collapse embedded newlines when wrapping (that is what
    # --cr-wrap exists for), so a multi-line error list would arrive as one
    # run-on paragraph. The rest of the repo builds dialog text with literal
    # \n sequences, which dialog does expand — so match that.
    notify "Configuration Errors" \
        "The configuration cannot be installed as it stands:\n\n${errors//$'\n'/\\n}"

    if ! declare -F run_configuration_wizard >/dev/null; then
        die "Refusing to start the installation with an invalid configuration"
    fi

    if ! dialog_yesno "Fix Configuration" \
        "Open the configuration wizard to correct this?\n\nChoosing 'No' aborts the installation."; then
        die "Aborted - configuration was not corrected"
    fi

    run_configuration_wizard

    # The wizard's own summary screen validates in "full" mode, but it can be
    # left by other routes; re-check rather than trust that it was reached.
    errors=$(validate_config "${mode}") && return 0

    die "Configuration is still invalid after the wizard:"$'\n'"${errors}"
}
