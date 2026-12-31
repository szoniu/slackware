#!/usr/bin/env bash
# hibernation.sh — Saving the memory to the swap area and waking up from it
#
# The work is done by data/system/hibernation-setup, which stays on the system: the
# place of a swap file has to be told to the next start again whenever the file is
# made anew. What can go wrong and what was measured: docs/hibernacja.md.
source "${LIB_DIR}/protection.sh"

# memory_mib — what the kernel has, or nothing. PROC_MEMINFO is for tests.
memory_mib() {
    awk '$1 == "MemTotal:" { print int($2 / 1024); exit }' "${PROC_MEMINFO:-/proc/meminfo}" 2>/dev/null || true
}

# hibernation_swap_mib — swap area to propose: the memory, rounded up to a full GiB.
# The kernel does not count what the firmware keeps, so this is about what is built in.
hibernation_swap_mib() {
    local memory
    memory=$(memory_mib)
    if [[ ! "${memory}" =~ ^[1-9][0-9]*$ ]]; then echo "${SWAP_DEFAULT_SIZE_MIB}"; return 0; fi
    echo $(( (memory + 1023) / 1024 * 1024 ))
}

# hibernation_problem — why the chosen swap area cannot hold the memory, or nothing.
# The same rule as in hibernation-setup, which looks at the finished system.
hibernation_problem() {
    local memory
    if [[ "${SWAP_TYPE:-}" != "file" && "${SWAP_TYPE:-}" != "partition" ]]; then
        echo "requires a swap file or a swap partition, SWAP_TYPE is '${SWAP_TYPE:-zram}'"
        return 0
    fi
    # None: an installation resumed after its swap area was made
    if [[ -z "${SWAP_SIZE_MIB:-}" ]]; then return 0; fi
    if [[ ! "${SWAP_SIZE_MIB}" =~ ^[1-9][0-9]{0,8}$ ]]; then echo "requires the size of the swap area as a number of MiB (got '${SWAP_SIZE_MIB}')"; return 0; fi
    memory=$(memory_mib)
    if [[ "${memory}" =~ ^[1-9][0-9]*$ && ${SWAP_SIZE_MIB} -lt ${memory} ]]; then
        echo "requires swap at least as large as the memory: SWAP_SIZE_MIB is ${SWAP_SIZE_MIB}, the memory ${memory} MiB"
    fi
}

# _hibernation_install — What every system gets, hibernation chosen or not
#
# The command, for whoever makes a swap file later. The hook, because a snapshot starts
# with its own initrd: taken before hibernation was set up, it would still have to drop a
# saved session. And the ban: with swap on the disk Plasma shows "Hibernate", and may
# choose it by itself when the battery runs out.
_hibernation_install() {
    local root="${SYS_ROOT:-}"
    install_system_file hibernation-setup /usr/local/sbin/hibernation-setup
    install_system_file drop-image.sh /etc/dracut/hooks/pre-mount/11-drop-image.sh
    mkdir -p "${root}/etc/dracut.conf.d"
    printf '%s\n' "# Written by the Slackware installer: see /etc/dracut/hooks/pre-mount/11-drop-image.sh" \
        'install_items+=" /etc/dracut/hooks/pre-mount/11-drop-image.sh dd "' > "${root}/etc/dracut.conf.d/zz-drop-image.conf"
    _hibernation_tool off --no-build >/dev/null || record_problem "Hibernation could not be switched off - do not use it, the unsaved work would be lost"
}

# hibernation_configure — Phase swap, before the initrd and the GRUB menu are made.
# Never a reason to stop: without hibernation the computer still works.
hibernation_configure() {
    local out
    _hibernation_install
    [[ "${HIBERNATION:-no}" == "yes" ]] || return 0

    # The next phase sets the same generator
    _set_initrd_generator
    if ! out=$(_hibernation_tool on --no-build); then
        record_problem "Hibernation could not be set up: ${out}"
        return 0
    fi
    einfo "${out}"
}

# hibernation_finish — Phase finalize: offered only if the finished system would wake up
hibernation_finish() {
    local out swap_file
    # Again: the phase swap may have been done by an installer that did not know of it
    if [[ "${HIBERNATION:-no}" != "yes" || ! -x "${SYS_ROOT:-}/usr/local/sbin/hibernation-setup" ]]; then _hibernation_install; fi
    if [[ "${HIBERNATION:-no}" != "yes" ]]; then return 0; fi
    # After --resume nobody has turned the file on
    swap_file=$(swap_file_path)
    if [[ "${SWAP_TYPE:-}" == "file" && -f "${SYS_ROOT:-}${swap_file}" ]] && ! swap_is_active "${swap_file}"; then
        swapon "${swap_file}" >> "${LOG_FILE}" 2>&1 || true
    fi
    if ! out=$(_hibernation_tool check --installer); then
        record_problem "The desktop does not offer hibernation. ${out}"
        return 0
    fi
    einfo "${out}"
}

# _hibernation_tool <arguments> — its messages, also those of a failure
_hibernation_tool() { HIBERNATION_ROOT="${SYS_ROOT:-}" "${SYS_ROOT:-}/usr/local/sbin/hibernation-setup" "$@" 2>&1; }
