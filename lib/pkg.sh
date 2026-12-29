#!/usr/bin/env bash
# pkg.sh — Slackware packages: signed list, download, verification, installpkg
#
# Chain of trust: the key fingerprint in constants.sh -> the signature of
# CHECKSUMS.md5 -> the MD5 of every file -> the package's own signature. A check
# that fails ends the installation. None of them may ever run under plain try():
# its menu has "skip this step" (gentoo#9). What can fail for an innocent reason
# (the network) runs under try_must(), which offers no way past it.
#
# Everything lives in the state directory on the target disk:
#   index/      CHECKSUMS.md5, its signature, the chosen packages, the server
#   files/      downloaded packages, removed when all of them are installed
#   installed   journal: packages that are completely on the disk
source "${LIB_DIR}/protection.sh"

# Seconds between attempts while the server is being updated
: "${PKG_RETRY_DELAY:=15}"
readonly PKG_BATCH=40              # packages per download batch and progress step
readonly PKG_SYNC_EVERY=20         # packages between two journal writes
readonly PKG_MIN_FREE_KIB=204800   # less than this left means the disk ran full

# Without these the tree is not the one this installer knows how to boot
readonly -a PKG_ESSENTIAL=(aaa_base etc pkgtools kernel-generic grub dracut mkinitrd)

# Files by which package scripts recognise the official installer. Without them
# the script of openssh restarts sshd - of the live medium, whose place is then
# taken by one running inside the target - and the one of sysvinit pokes init.
: "${PKG_MARKERS:=/usr/lib/setup/setup /etc/slack-installer}"

# An older list is accepted only after a question. The tree changes almost daily;
# a list from weeks ago is a dead mirror or somebody replaying a signed but old
# state with known holes. Own threshold; the e2e tests use a frozen tree.
: "${PKG_MAX_AGE_DAYS:=30}"

PKG_MIRROR=""
_PKG_AGE_ACCEPTED=0 # 1 = the user agreed to an old list
_PKG_SIGNED_AT=0    # newest list accepted in this run, seconds since 1970
_PKG_GPGHOME=""
_PKG_TOOLS=""
_PKG_VERIFIED=0
declare -ga _PKG_MARKERS_MADE=()
declare -gA _PKG_DONE=()

_pkg_dir() { printf '%s' "${MOUNTPOINT}${TARGET_STATE_DIR}/packages"; }

# pkg_cleanup — Temporary things on the live medium; called by the exit trap
pkg_cleanup() {
    if [[ -n "${_PKG_GPGHOME}" ]]; then
        gpgconf --homedir "${_PKG_GPGHOME}" --kill all &>/dev/null || true
        rm -rf "${_PKG_GPGHOME}"
        _PKG_GPGHOME=""
    fi
    if [[ -n "${_PKG_TOOLS}" ]]; then rm -rf "${_PKG_TOOLS}"; _PKG_TOOLS=""; fi
    if [[ ${#_PKG_MARKERS_MADE[@]} -gt 0 ]]; then rm -f "${_PKG_MARKERS_MADE[@]}"; _PKG_MARKERS_MADE=(); fi
}

# _pkg_status — One line about the progress, on the screen and in the log
# Straight to the terminal: under try() standard output goes to the log.
_pkg_status() {
    einfo "$1"
    if [[ -n "${DIALOG_CMD:-}" && "${NON_INTERACTIVE:-0}" != "1" ]] && { : > /dev/tty; } 2>/dev/null; then
        dialog_infobox "Installing Slackware" "$1\n\nPlease wait. See ${LOG_FILE} for details." \
            > /dev/tty 2>/dev/null || true
    fi
}

# --- Signatures ---

# _pkg_keyring — A keyring holding exactly one key: the pinned one
_pkg_keyring() {
    if [[ -n "${_PKG_GPGHOME}" && -d "${_PKG_GPGHOME}" ]]; then return 0; fi
    _PKG_GPGHOME=$(mktemp -d "${TMPDIR:-/tmp}/slackware-gpg.XXXXXX") || die "Cannot create a temporary directory"
    chmod 700 "${_PKG_GPGHOME}"
    export _PKG_GPGHOME

    local keys=""
    if _pkg_gpg --import "${DATA_DIR}/slackware-key.asc" >> "${LOG_FILE}" 2>&1; then
        keys=$(_pkg_gpg --with-colons --fingerprint --list-keys 2>>"${LOG_FILE}" | \
            awk -F: '$1 == "pub" { want = 1 } $1 == "fpr" && want { print $10; want = 0 }') || keys=""
    fi
    [[ "${keys}" == "${SLACKWARE_KEY_FPR}" ]] || \
        die "The Slackware key could not be loaded (got '${keys:-nothing}'). Packages cannot be verified on this live medium."
}

_pkg_gpg() {
    gpg --homedir "${_PKG_GPGHOME}" --batch --no-tty --no-auto-check-trustdb --trust-model always "$@"
}

# _pkg_signed <file> — is <file>.asc a good signature of <file> by THE key?
# Exit status 0 of gpg alone is not enough: the fingerprint has to match too.
# Prints when it was signed: "2026-12-28 1798431476".
_pkg_signed() {
    local status
    status=$(_pkg_gpg --status-fd 1 --verify "$1.asc" "$1" 2>>"${LOG_FILE}") || return 1
    awk -v key="${SLACKWARE_KEY_FPR}" \
        '$2 == "VALIDSIG" && $NF == key { print $4, $5; ok = 1 } END { exit !ok }' <<< "${status}"
}

# --- The list of packages ---

_pkg_curl() {
    curl -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 20 \
        --retry 3 --speed-limit 1000 --speed-time 60 "$@"
}

_pkg_is_plain_url() {
    local re='^https://[A-Za-z0-9._~:/%+-]+$'
    [[ "$1" =~ ${re} ]]
}

# _pkg_resolve_mirror — Settle on ONE server for the whole installation
#
# mirrors.slackware.com serves some requests itself and redirects others to a
# mirror nearby (seen 28.12.2026: the list from one, the packages from another).
# While one of them is being updated the two do not match, so the server behind
# the redirect is asked for directly from here on.
_pkg_resolve_mirror() {
    local asked tail="/${SLACKWARE_TREE}/PACKAGES.TXT" effective
    asked=$(slackware_mirror)
    effective=$(_pkg_curl -r 0-0 -o /dev/null -w '%{url_effective}' "${asked}${tail}") || {
        eerror "${asked}${tail} cannot be downloaded"
        return 1
    }
    PKG_MIRROR="${asked}"
    # The address comes from the server and goes into a curl config file
    if [[ "${effective}" == *"${tail}" ]] && _pkg_is_plain_url "${effective}"; then
        PKG_MIRROR="${effective%"${tail}"}"
    fi
    einfo "Package server: ${PKG_MIRROR}"
}

# _pkg_saved_mirror <dir> — the server the list on the disk came from
_pkg_saved_mirror() {
    local saved=""
    read -r saved < "$1/index/mirror" 2>/dev/null || true
    if _pkg_is_plain_url "${saved}"; then printf '%s' "${saved}"; else slackware_mirror; fi
}

# _pkg_fetch_index <dir> — One attempt at a signed list
# Returns 1: not downloaded, 2: the signature is wrong, 3: not a usable tree,
# 4: signed, but older than the list this run has already seen
_pkg_fetch_index() {
    local dir="$1" file signed_on signed_at
    rm -rf "${dir}"
    mkdir -p "${dir}"
    for file in CHECKSUMS.md5 CHECKSUMS.md5.asc; do
        _pkg_curl -o "${dir}/${file}" "${PKG_MIRROR}/${SLACKWARE_TREE}/${file}" || return 1
    done
    signed_on=$(_pkg_signed "${dir}/CHECKSUMS.md5") || return 2
    signed_at="${signed_on#* }"
    [[ "${signed_at}" =~ ^[0-9]+$ ]] || return 2
    if [[ ${signed_at} -lt ${_PKG_SIGNED_AT} ]]; then return 4; fi
    printf '%s\n' "${PKG_MIRROR}" > "${dir}/mirror"
    _pkg_choose "${dir}" || return 3
    _PKG_SIGNED_AT=${signed_at}
    einfo "Package list signed on ${signed_on% *}: $(wc -l < "${dir}/list") packages to install"
}

# _pkg_refresh_index <dir> — A signed list, or no installation
#
# The server replaces the list and its signature one after the other, so a
# mismatch can be a matter of seconds. After three attempts it is not.
# Runs in the main shell only (outer process): die must end the installer.
_pkg_refresh_index() {
    local dir="$1" attempt rc=0
    _pkg_keyring
    for attempt in 1 2 3; do
        if [[ ${attempt} -gt 1 ]]; then sleep "${PKG_RETRY_DELAY}"; fi
        rc=0
        _pkg_fetch_index "${dir}.new" || rc=$?
        case "${rc}" in
            0)  rm -rf "${dir}"
                mv "${dir}.new" "${dir}"
                return 0 ;;
            1)  ewarn "The package list could not be downloaded (attempt ${attempt})" ;;
            2)  ewarn "The signature of the package list does not match (attempt ${attempt})" ;;
            4)  ewarn "The server returned an OLDER package list than before (attempt ${attempt})" ;;
            *)  break ;;
        esac
    done
    case "${rc}" in
        1) return 1 ;;
        2) die "The package list from ${PKG_MIRROR} is NOT signed by the Slackware key. Nothing from this server will be installed. Choose another server." ;;
        4) die "${PKG_MIRROR} keeps returning an older package list than a moment ago. Choose another server." ;;
        *) die "The package tree on ${PKG_MIRROR} does not have the packages this installer needs (see ${LOG_FILE})." ;;
    esac
}

# _pkg_choose <dir> — Write <dir>/list: "md5 md5-of-asc series/file name"
#
# Sorted by path in the C locale, which is the order of the official installer:
# series a first, aaa_* at its beginning. Lines of an unexpected shape are left
# out; the names go into paths and on command lines. Called where errexit is off,
# so a list cut short by a full disk has to be caught here.
_pkg_choose() {
    local dir="$1" missing
    awk '
        NF != 2 || length($1) != 32 || $1 !~ /^[0-9a-f]+$/ { next }
        $2 !~ /^\.\/slackware64\/[a-z0-9]+\/[A-Za-z0-9][A-Za-z0-9_+.-]*$/ { next }
        { path = substr($2, 15) }
        path ~ /\.t[gx]z\.asc$/ { sub(/\.asc$/, "", path); asc[path] = $1; next }
        path ~ /\.t[gx]z$/      { sum[path] = $1 }
        END {
            for (path in sum) {
                name = path
                sub(/^.*\//, "", name)
                sub(/-[^-]+-[^-]+-[^-]+$/, "", name)
                print sum[path], (path in asc ? asc[path] : "-"), path, name
            }
        }' "${dir}/CHECKSUMS.md5" | LC_ALL=C sort -k3,3 > "${dir}/all" || return 1

    if [[ "${PACKAGE_SET:-full}" == "minimal" ]]; then
        sed 's/#.*//' "${DATA_DIR}/packages-minimal.txt" | tr -s ' \t' '\n\n' | sed '/^$/d' > "${dir}/names"
        awk 'FILENAME == ARGV[1] { want[$1] = 1; next } $4 in want' "${dir}/names" "${dir}/all" > "${dir}/list" || return 1
    else
        printf '%s\n' "${PKG_ESSENTIAL[@]}" > "${dir}/names"
        cp "${dir}/all" "${dir}/list" || return 1
    fi
    # FILENAME, not NR == FNR: with an empty first file that one takes the second
    # for the first and finds nothing missing.
    missing=$(awk 'FILENAME == ARGV[1] { have[$4] = 1; next } !($1 in have)' "${dir}/list" "${dir}/names" | paste -sd' ' -)
    if [[ -n "${missing}" ]]; then
        eerror "Not in the package tree: ${missing}"
        return 1
    fi
    missing=$(awk '$2 == "-" { print $3 }' "${dir}/list" | paste -sd' ' -)
    if [[ -n "${missing}" ]]; then
        eerror "Listed without a signature: ${missing}"
        return 1
    fi
    return 0
}

# pkg_probe — Can this live medium get and verify packages at all?
#
# Part of preflight, before the disk is touched. It answers several questions
# at once: does the server have the tree, does gpg here accept the old
# DSA/SHA-1 signature (a distribution with a strict policy may refuse), is the
# clock sane, are the packages of the chosen set there.
pkg_probe() {
    local dir
    # Resuming: list and packages are on the disk and are verified again there. The
    # file alone is not enough: a target of an earlier run can still be mounted when
    # the user has chosen to start over, and that disk is about to be erased.
    if [[ "${_KEEP_DISK:-0}" == "1" && -f "$(_pkg_dir)/started" ]]; then
        einfo "The package list is already on the target disk - not asking the server"
        _pkg_keyring
        return 0
    fi
    dir=$(mktemp -d "${TMPDIR:-/tmp}/slackware-index.XXXXXX") || die "Cannot create a temporary directory"
    try_must "Checking the package server" _pkg_resolve_mirror
    try_must "Checking the signed package list" _pkg_refresh_index "${dir}/index"
    rm -rf "${dir}"
    _pkg_check_age
}

# _pkg_check_age — A signature says who, not when: ask before using an old list
# Asks once per run; every newly downloaded list goes through here.
_pkg_check_age() {
    local days
    if [[ ${_PKG_AGE_ACCEPTED} -eq 1 ]]; then return 0; fi
    days=$(( ($(date +%s) - _PKG_SIGNED_AT) / 86400 ))
    if [[ ${days} -lt -1 ]]; then
        ewarn "The package list was signed in the future - the clock of this machine is wrong"
    fi
    if [[ ${days} -le ${PKG_MAX_AGE_DAYS} ]]; then return 0; fi
    ewarn "The package list on ${PKG_MIRROR} is ${days} days old"
    if [[ "${NON_INTERACTIVE:-0}" == "1" ]]; then
        die "The package list on ${PKG_MIRROR} is ${days} days old, more than ${PKG_MAX_AGE_DAYS}. Choose another server, or set PKG_MAX_AGE_DAYS if this is intended. Nothing was changed."
    fi
    on_terminal dialog_yesno "Old Package List" \
        "The package list on this server was signed ${days} days ago:\n\n  ${PKG_MIRROR}\n\n\
Slackware -current usually changes every few days. The server may be\n\
abandoned, and the packages may have known security holes.\n\n\
Install from it anyway?" "defaultno" || die "Aborted: old package list. Nothing was changed."
    _PKG_AGE_ACCEPTED=1
}

# _pkg_load_journal — Read which packages are done into _PKG_DONE
_pkg_load_journal() {
    local short journal
    journal="$(_pkg_dir)/installed"
    _PKG_DONE=()
    [[ -f "${journal}" ]] || return 0
    while IFS= read -r short; do
        if [[ -n "${short}" ]]; then _PKG_DONE["${short}"]=1; fi
    done < "${journal}"
}

_pkg_short() {   # a/bash-5.3-x86_64-1.txz -> bash-5.3-x86_64-1
    local short="${1##*/}"
    printf '%s' "${short%.t?z}"
}

# _pkg_pending <dir> — Write <dir>/pending: the part of the list not installed yet
#
# pkgtools comes along whenever anything does: installpkg is taken out of it.
# The numbers have to add up. An empty file must mean "everything is installed"
# and never "something went wrong while making it".
_pkg_pending() {
    local dir="$1" journal="$1/installed" counts
    [[ -f "${journal}" ]] || journal=/dev/null
    counts=$(awk -v out="${dir}/pending" '
        BEGIN { printf "" > out }
        FILENAME == ARGV[1] { done[$1] = 1; next }
        {
            total++
            short = $3
            sub(/^.*\//, "", short)
            sub(/\.t[gx]z$/, "", short)
            if (!(short in done)) { print > out; left++ }
            else { finished++; if ($4 == "pkgtools") tools = $0 }
        }
        END { if (left && tools != "") print tools > out; print total + 0, left + finished }
        ' "${journal}" "${dir}/index/list") || return 1
    [[ "${counts}" =~ ^([1-9][0-9]*)\ ([0-9]+)$ && "${BASH_REMATCH[1]}" == "${BASH_REMATCH[2]}" && -f "${dir}/pending" ]] || {
        eerror "The package list on the target disk cannot be read"
        return 1
    }
}

# pkg_all_on_disk — Is an interrupted installation past the point where it needs a server?
# pkg_install starts only after every file has been downloaded.
pkg_all_on_disk() {
    mountpoint -q "${MOUNTPOINT}" 2>/dev/null && [[ -f "$(_pkg_dir)/started" ]]
}

# pkg_index — Phase: the signed list on the target disk
pkg_index() {
    local dir
    dir=$(_pkg_dir)
    ( umask 077; mkdir -p "${dir}" )
    _pkg_load_journal

    # From the moment pkg_install starts the list is frozen: a newer one would mix
    # two states of the tree. Not "when the journal has entries": the first ones
    # are written after a batch, and a crash before that left packages behind that
    # nothing knew about. All files were downloaded before that point.
    if [[ -f "${dir}/started" ]]; then
        _pkg_keyring
        _pkg_signed "${dir}/index/CHECKSUMS.md5" >/dev/null || \
            die "The package list saved on the disk is damaged. Start the installation from scratch."
        _pkg_choose "${dir}/index" || die "The package list saved on the disk is damaged. Start the installation from scratch."
        PKG_MIRROR=$(_pkg_saved_mirror "${dir}")
        einfo "Continuing with the package list of the interrupted installation (${#_PKG_DONE[@]} packages done)"
        return 0
    fi

    # preflight has settled on one already; asking again could end up on another,
    # with an older state of the tree
    if [[ -z "${PKG_MIRROR}" ]]; then try_must "Choosing the package server" _pkg_resolve_mirror; fi
    try_must "Downloading the signed package list" _pkg_refresh_index "${dir}/index"
    _pkg_check_age
}

# --- Download ---

# _pkg_drop_bad <dir> — Remove downloaded files that do not match the list
_pkg_drop_bad() {
    local dir="$1" file
    [[ -d "${dir}/files" ]] || return 0
    awk '{ print $1 "  " $3; print $2 "  " $3 ".asc" }' "${dir}/index/list" > "${dir}/sums"
    while IFS= read -r file; do
        rm -f "${dir}/files/${file}"
    done < <(cd "${dir}/files" && LC_ALL=C md5sum -c "${dir}/sums" 2>/dev/null | sed -n 's/: FAILED.*$//p')
    # Versions that are no longer on the list
    while IFS= read -r file; do
        rm -f "${dir}/files/${file}"
    done < <(cd "${dir}/files" && find . -type f | sed 's|^\./||' | \
        awk 'FILENAME == ARGV[1] { want[$2] = 1; next } !($1 in want)' "${dir}/sums" -)
}

# _pkg_missing_files <dir> — "md5 path" of what still has to be downloaded
_pkg_missing_files() {
    local dir="$1" sum asc path
    while read -r sum asc path _; do
        if [[ ! -f "${dir}/files/${path}" ]]; then printf '%s %s\n' "${sum}" "${path}"; fi
        if [[ ! -f "${dir}/files/${path}.asc" ]]; then printf '%s %s\n' "${asc}" "${path}.asc"; fi
    done < "${dir}/pending"
}

# _pkg_download_batch <dir> <file with "md5 path" lines>
# A file gets its name only after its checksum matched; until then it is .part.
# The exit status of curl does not matter: what counts is what arrived.
_pkg_download_batch() {
    local dir="$1" batch="$2" sum path
    while read -r sum path; do
        mkdir -p "${dir}/files/${path%/*}"
        printf 'url = "%s"\noutput = "%s"\n' \
            "${PKG_MIRROR}/${SLACKWARE_TREE}/slackware64/${path}" "${dir}/files/${path}.part"
    done < "${batch}" > "${batch}.curl"
    _pkg_curl --parallel --parallel-max 6 -K "${batch}.curl" 2>&1 || true
    while read -r sum path; do
        if [[ ! -f "${dir}/files/${path}.part" ]]; then continue; fi
        if [[ "$(md5sum < "${dir}/files/${path}.part")" == "${sum} "* ]]; then
            mv "${dir}/files/${path}.part" "${dir}/files/${path}"
        else
            ewarn "Wrong checksum, not used: ${path}"
            rm -f "${dir}/files/${path}.part"
        fi
    done < "${batch}"
}

# _pkg_download_all <dir> — Everything on the list, from one state of the tree
#
# The server can change while a long download runs: files disappear and new
# versions replace them. So the list is read again at the end (and whenever
# files are missing), and only the differences are downloaded.
_pkg_download_all() {
    local dir="$1" left total stalled=0 before=-1 rc
    _pkg_drop_bad "${dir}"
    while true; do
        # Under try() errexit is off, so every step that matters says so itself
        _pkg_pending "${dir}" && _pkg_missing_files "${dir}" > "${dir}/missing" || return 1
        left=$(wc -l < "${dir}/missing")
        total=$(wc -l < "${dir}/pending")

        if [[ ${left} -eq ${before} ]]; then stalled=$(( stalled + 1 )); else stalled=0; fi
        if [[ ${stalled} -ge 2 ]]; then
            eerror "${PKG_MIRROR} does not deliver ${left} files that match the signed list, for example:"
            eerror "  $(head -3 "${dir}/missing" | cut -d' ' -f2 | paste -sd' ' -)"
            eerror "Free space on the target: $(_pkg_free_kib) KiB"
            return 1
        fi
        # First pass: nothing has been tried yet, the list is fresh
        if [[ ${before} -ne -1 && ! -f "${dir}/started" ]]; then
            if [[ ${stalled} -gt 0 ]]; then sleep "${PKG_RETRY_DELAY}"; fi
            rc=0
            _pkg_fetch_index "${dir}/index.new" || rc=$?
            if [[ ${rc} -ne 0 ]]; then
                # Ours is signed and complete or not; a bad new one changes neither
                ewarn "Could not check whether the server has changed (code ${rc}) - keeping the current list"
            elif [[ "$(md5sum < "${dir}/index.new/CHECKSUMS.md5")" != "$(md5sum < "${dir}/index/CHECKSUMS.md5")" ]]; then
                ewarn "The package server has changed in the meantime - downloading the differences"
                rm -rf "${dir}/index"
                mv "${dir}/index.new" "${dir}/index"
                _pkg_drop_bad "${dir}"
                before=-2
                continue
            fi
            rm -rf "${dir}/index.new"
        fi
        if [[ ${left} -eq 0 ]]; then break; fi

        before=${left}
        rm -f "${dir}"/batch.*
        split -l $(( PKG_BATCH * 2 )) -a 4 "${dir}/missing" "${dir}/batch."
        local batch
        for batch in "${dir}"/batch.????; do
            _pkg_status "Downloading packages: $(( total - (left + 1) / 2 )) of ${total}"
            _pkg_download_batch "${dir}" "${batch}"
            left=$(( left - $(wc -l < "${batch}") ))
        done
        rm -f "${dir}"/batch.*
    done
    rm -f "${dir}/missing" "${dir}/sums"
    # The journal is only as good as the files it stands on after a power cut
    _pkg_sync
}

# pkg_download — Phase
pkg_download() {
    local dir
    dir=$(_pkg_dir)
    [[ -n "${PKG_MIRROR}" ]] || PKG_MIRROR=$(_pkg_saved_mirror "${dir}")
    _pkg_keyring
    _pkg_load_journal
    try_must "Downloading packages" _pkg_download_all "${dir}"
}

# --- Verification ---

# pkg_verify — Phase: checksum and signature of every package, again
#
# Counts what was proven good, not what failed: a job that dies, a missing file
# or a gpg that cannot start all leave the package off the good list.
pkg_verify() {
    local dir bad count
    dir=$(_pkg_dir)
    _pkg_keyring
    _pkg_load_journal
    _pkg_pending "${dir}" || die "Nothing was installed"
    count=$(wc -l < "${dir}/pending")
    _pkg_status "Verifying signatures: ${count} packages"

    # shellcheck disable=SC2016  # expanded by the inner bash
    cut -d' ' -f1-3 "${dir}/pending" | (
        cd "${dir}/files" 2>/dev/null || exit 0
        export LOG_FILE SLACKWARE_KEY_FPR
        xargs -r -P "$(nproc 2>/dev/null || echo 2)" -n 24 bash -c "$(declare -f _pkg_gpg _pkg_signed)"'
            while [[ $# -ge 3 ]]; do
                if md5sum --status -c <<< "$1  $3" && md5sum --status -c <<< "$2  $3.asc" && \
                   _pkg_signed "$3" >/dev/null; then echo "$3"; fi
                shift 3
            done' _
    ) > "${dir}/verified" 2>>"${LOG_FILE}" || true

    bad=$(awk 'FILENAME == ARGV[1] { good[$1] = 1; next } !($3 in good) { print $3 }' "${dir}/verified" "${dir}/pending")
    if [[ -n "${bad}" ]]; then
        local file
        while IFS= read -r file; do
            eerror "NOT verified: ${file}"
            rm -f "${dir}/files/${file}" "${dir}/files/${file}.asc"
        done <<< "${bad}"
        die "$(wc -l <<< "${bad}") package(s) failed verification, among them $(head -1 <<< "${bad}"). They were removed and nothing was installed from them. Run ./install.sh --resume to download them again."
    fi
    rm -f "${dir}/pending" "${dir}/verified"
    _PKG_VERIFIED=1
    einfo "All ${count} packages carry a valid signature of the Slackware key"
}

# --- Installation ---

_pkg_free_kib() { df -Pk "${MOUNTPOINT}" 2>/dev/null | awk 'NR == 2 { print $4 }'; }

_pkg_sync() { sync -f "${MOUNTPOINT}" 2>/dev/null || sync; }

# _pkg_make_markers — Tell package scripts that this is an installer
_pkg_make_markers() {
    local file
    for file in ${PKG_MARKERS}; do
        if [[ -e "${file}" ]]; then continue; fi
        if ! { mkdir -p "${file%/*}" && : > "${file}" && chmod 755 "${file}"; } 2>/dev/null; then
            die "Cannot create ${file} on the live medium. Package scripts need it to leave the running system alone."
        fi
        _PKG_MARKERS_MADE+=("${file}")
    done
}

# _pkg_accounts <passwd|group> — The file with the accounts of Slackware
#
# Scripts of packages say "chown root:utmp" while they run on the live medium, and
# utmp has the number 14 on Void: uucp in Slackware. So installpkg gets a view of its
# own (unshare -m) in which /etc/passwd and /etc/group are the ones of the target, or
# of the package "etc" as long as that is not installed. (Found by the sister project
# multiboot, 29.12.2026.)
_pkg_accounts() {
    if [[ -s "${MOUNTPOINT}/etc/$1" ]]; then echo "${MOUNTPOINT}/etc/$1"; else echo "${_PKG_TOOLS}/accounts/$1"; fi
}

# _pkg_install_one <package file> <name with version>
#
# installpkg throws away the errors of tar and exits with 0 on a full disk, so
# the result is checked here: the file list in the database is written after the
# files, and there has to be space left.
#
# TAR_OPTIONS: the tar of the live medium would look the names of the owners up in ITS
# /etc/passwd. Fedora or Debian have a polkitd and a messagebus, too, under other
# numbers, and the installed system would find files that belong to nobody. And since
# the fix for CVE-2025-45582 tar does not write through a link with ".." in it, which
# is what /var/log/setup is: files got lost, without a word from installpkg (Fedora 45,
# 29.12.2026). It still does with --absolute-names; the signatures have been checked.
_pkg_install_one() {
    local file="$1" short="$2" lines free
    # shellcheck disable=SC2016  # expanded by the inner bash
    unshare -m bash -c 'mount --bind "$1" /etc/passwd && mount --bind "$2" /etc/group || exit 1; shift 2; exec "$@"' _ \
        "$(_pkg_accounts passwd)" "$(_pkg_accounts group)" \
        env -i PATH="${_PKG_TOOLS}/quiet:${PATH}:/usr/sbin:/sbin" HOME=/root TERM="${TERM:-linux}" LC_ALL=C \
        INSIDE_INSTALLER=true INSTLOCKDIR="${_PKG_TOOLS}/lock" TAR_OPTIONS="--numeric-owner --absolute-names" \
        "${_PKG_TOOLS}/sbin/installpkg" --root "${MOUNTPOINT}" --terse --terselength 78 "${file}" \
        < /dev/null || return 1
    lines=$(sed -n '/^FILE LIST:/,$p' "${MOUNTPOINT}/var/lib/pkgtools/packages/${short}" 2>/dev/null | wc -l)
    if [[ ${lines} -lt 2 ]]; then
        eerror "installpkg left no file list for ${short}"
        return 1
    fi
    free=$(_pkg_free_kib)
    if [[ "${free}" =~ ^[0-9]+$ && ${free} -lt ${PKG_MIN_FREE_KIB} ]]; then
        eerror "The target disk is full (${free} KiB left)"
        return 1
    fi
    return 0
}

# _pkg_lost_files — Files the packages list that are not on the disk
#
# installpkg hides the errors of tar, and its list comes from tar as well: a name is in
# there whether the file was written or not. Left out is what the scripts of packages
# move into place; with that, nothing is missing after a good installation of the full
# set of 28.12.2026.
#
# Both lists go through files: an error behind <(...) is lost, and an empty first list
# would say that nothing is missing (grep fails on one). On the target, the live medium may have little memory.
_pkg_lost_files() {
    local file dir
    dir=$(_pkg_dir)
    (
        cd "${MOUNTPOINT}" || exit 1
        export LC_ALL=C TMPDIR="${dir}"
        find var/lib/pkgtools/packages -type f -exec awk 'FNR == 1 { on = 0 } on { print } /^FILE LIST:/ { on = 1 }' {} + | \
            grep -vE '^(\./|install/|dev/|var/lib/rpm/tmp/)|incoming/|\.new$|/$|\\' | sort -u > "${dir}/listed" || exit 1
        find . -path ./dev -prune -o ! -type d -print | sed 's|^\./||' | sort -u > "${dir}/present" || exit 1
        # Most are found in one go, only the rest (behind links) one by one
        comm -23 "${dir}/listed" "${dir}/present" > "${dir}/lost" || exit 1
        while IFS= read -r file; do if [[ ! -e "${file}" && ! -L "${file}" ]]; then printf '%s\n' "${file}"; fi; done < "${dir}/lost"
        rm -f "${dir}/listed" "${dir}/present" "${dir}/lost"
    )
}

# pkg_install — Phase
#
# The package database is no record of progress: installpkg writes the entry
# before it unpacks the files. Hence a journal of our own, written only after
# the files are really on the disk. What was in flight is installed once more.
pkg_install() {
    local dir path name short count=0 total
    local -a batch=()
    dir=$(_pkg_dir)
    if [[ "${_PKG_VERIFIED}" != "1" ]]; then pkg_verify; fi
    _pkg_load_journal
    total=$(wc -l < "${dir}/index/list")

    # As in the official installer, nothing is mounted inside the target yet:
    # the devs package would otherwise replace device nodes of the live medium.
    local inner
    for inner in dev proc sys run; do
        if mountpoint -q "${MOUNTPOINT}/${inner}" 2>/dev/null; then chroot_teardown; break; fi
    done
    : > "${dir}/started"
    _pkg_sync
    # Left by an installpkg that was killed
    rm -rf "${MOUNTPOINT}"/installpkg-* "${MOUNTPOINT}/var/lib/pkgtools/setup/tmp"

    _PKG_TOOLS=$(mktemp -d "${TMPDIR:-/tmp}/slackware-pkgtools.XXXXXX") || die "Cannot create a temporary directory"
    path=$(awk '$4 == "pkgtools" { print $3 }' "${dir}/index/list")
    if [[ -f "${dir}/files/${path}" ]]; then
        tar -xf "${dir}/files/${path}" -C "${_PKG_TOOLS}" || die "Cannot unpack ${path}"
    fi
    # The accounts, see _pkg_accounts
    mkdir "${_PKG_TOOLS}/accounts" || die "Cannot write to ${_PKG_TOOLS}"
    path=$(awk '$4 == "etc" { print $3 }' "${dir}/index/list")
    local name_file
    for name_file in passwd group; do
        if [[ -f "${dir}/files/${path}" ]]; then
            { tar -xOf "${dir}/files/${path}" "etc/${name_file}.new" 2>/dev/null || tar -xOf "${dir}/files/${path}" "./etc/${name_file}.new"; } \
                > "${_PKG_TOOLS}/accounts/${name_file}" 2>>"${LOG_FILE}" || true
        fi
        if [[ ! -s "$(_pkg_accounts "${name_file}")" ]]; then die "The package 'etc' has no ${name_file} file"; fi
    done
    _pkg_make_markers
    # Scripts of pipewire and kscreenlocker end the sound server and the screen lock
    # by name, whatever runs them. Here that would be those of the live medium.
    local tool
    mkdir "${_PKG_TOOLS}/quiet" || die "Cannot write to ${_PKG_TOOLS}"
    for tool in killall pkill; do
        printf '#!/bin/sh\nexit 0\n' > "${_PKG_TOOLS}/quiet/${tool}"
        chmod 755 "${_PKG_TOOLS}/quiet/${tool}"
    done

    while read -r _ _ path name <&3; do
        count=$(( count + 1 ))
        short=$(_pkg_short "${path}")
        if [[ -n "${_PKG_DONE[${short}]:-}" ]]; then continue; fi
        if (( count % 10 == 1 )); then _pkg_status "Installing packages: ${count} of ${total} (${name})"; fi
        try_must "Installing ${short}" _pkg_install_one "${dir}/files/${path}" "${short}"
        batch+=("${short}")
        if [[ ${#batch[@]} -ge ${PKG_SYNC_EVERY} ]]; then
            _pkg_sync
            printf '%s\n' "${batch[@]}" >> "${dir}/installed"
            batch=()
        fi
    done 3< "${dir}/index/list"
    if [[ ${#batch[@]} -gt 0 ]]; then
        _pkg_sync
        printf '%s\n' "${batch[@]}" >> "${dir}/installed"
    fi

    _pkg_pending "${dir}" || die "The installation of packages is not complete"
    [[ ! -s "${dir}/pending" ]] || die "Not installed: $(cut -d' ' -f4 "${dir}/pending" | paste -sd' ' -)"

    local lost
    if ! lost=$(_pkg_lost_files); then
        record_problem "It could not be checked whether all files of the packages got onto the disk"
    elif [[ -n "${lost}" ]]; then
        elog "Files that are not on the disk:"$'\n'"${lost}"
        printf '%s\n' "${lost}" > "${MOUNTPOINT}/var/log/slackware-installer-lost-files.txt" || true
        record_problem "$(wc -l <<< "${lost}") files of the packages did not get onto the disk, among them $(head -3 <<< "${lost}" | paste -sd' ' -) (all of them: /var/log/slackware-installer-lost-files.txt)"
    fi

    try_must "Updating the library cache" chroot "${MOUNTPOINT}" /sbin/ldconfig
    rm -rf "${dir}/files"
    pkg_cleanup
    einfo "All ${total} packages installed"
}
