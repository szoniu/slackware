#!/usr/bin/env bash
# hardware.sh — Hardware detection: CPU, GPU, disks, installed OSes, peripherals
source "${LIB_DIR}/protection.sh"

# --- CPU Detection ---

# detect_cpu — Detect CPU vendor, model name, core count
detect_cpu() {
    CPU_VENDOR=$(grep -m1 'vendor_id' /proc/cpuinfo 2>/dev/null | awk -F': ' '{print $2}') || CPU_VENDOR="unknown"
    CPU_MODEL=$(grep -m1 'model name' /proc/cpuinfo 2>/dev/null | awk -F': ' '{print $2}') || CPU_MODEL="unknown"
    CPU_CORES=$(nproc 2>/dev/null) || CPU_CORES=4

    export CPU_VENDOR CPU_MODEL CPU_CORES

    einfo "CPU: ${CPU_MODEL}"
    einfo "CPU cores: ${CPU_CORES}"
}

# --- GPU Detection ---

# PCI vendor IDs
readonly GPU_VENDOR_NVIDIA="10de"
readonly GPU_VENDOR_AMD="1002"
readonly GPU_VENDOR_INTEL="8086"

# _classify_gpu_vendor — Return vendor name from PCI vendor ID
_classify_gpu_vendor() {
    case "$1" in
        "${GPU_VENDOR_NVIDIA}") echo "nvidia" ;;
        "${GPU_VENDOR_AMD}")    echo "amd" ;;
        "${GPU_VENDOR_INTEL}")  echo "intel" ;;
        *)                      echo "unknown" ;;
    esac
}

# detect_gpu — Detect all GPUs, classify iGPU/dGPU, detect hybrid setups
#
# Only names the hardware; it does not promise a driver. void recommended one
# here and then installed nothing for a card it did not know, which left a black
# login screen in a virtual machine (void#38). On Slackware there is nothing to
# choose: mesa is one package and belongs to every install with a desktop.
detect_gpu() {
    GPU_VENDOR=""
    GPU_DEVICE_ID=""
    GPU_DEVICE_NAME=""
    HYBRID_GPU="no"
    IGPU_VENDOR=""
    IGPU_DEVICE_NAME=""
    DGPU_VENDOR=""
    DGPU_DEVICE_NAME=""

    # Collect all GPU lines from lspci
    local -a gpu_lines=()
    local line
    while IFS= read -r line; do
        [[ -z "${line}" ]] && continue
        gpu_lines+=("${line}")
    done < <(lspci -nn 2>/dev/null | grep -i 'vga\|3d\|display' || true)

    if [[ ${#gpu_lines[@]} -eq 0 ]]; then
        ewarn "No GPU detected via lspci"
        GPU_VENDOR="unknown"
        export GPU_VENDOR GPU_DEVICE_ID GPU_DEVICE_NAME
        export HYBRID_GPU IGPU_VENDOR IGPU_DEVICE_NAME DGPU_VENDOR DGPU_DEVICE_NAME
        return
    fi

    # Parse each GPU: extract PCI slot, vendor ID, device ID, name
    local -a gpu_slots=() gpu_vendor_ids=() gpu_device_ids=() gpu_names=() gpu_vendors=()
    local gpu_line
    for gpu_line in "${gpu_lines[@]}"; do
        einfo "GPU line: ${gpu_line}"

        # PCI slot is the first field (e.g. "00:02.0" or "01:00.0")
        local pci_slot
        pci_slot=$(echo "${gpu_line}" | awk '{print $1}') || true

        # Extract vendor:device from [xxxx:yyyy]
        local pci_ids
        pci_ids=$(echo "${gpu_line}" | grep -o '\[[0-9a-fA-F]\{4\}:[0-9a-fA-F]\{4\}\]' | tail -1) || true
        local vid did
        vid=$(echo "${pci_ids}" | tr -d '[]' | cut -d: -f1)
        did=$(echo "${pci_ids}" | tr -d '[]' | cut -d: -f2)

        local vname
        vname=$(_classify_gpu_vendor "${vid}")

        local dname
        dname=$(echo "${gpu_line}" | sed 's/.*: //')

        gpu_slots+=("${pci_slot}")
        gpu_vendor_ids+=("${vid}")
        gpu_device_ids+=("${did}")
        gpu_names+=("${dname}")
        gpu_vendors+=("${vname}")
    done

    if [[ ${#gpu_lines[@]} -ge 2 ]]; then
        # Multiple GPUs — classify iGPU vs dGPU by VENDOR COMPOSITION.
        # NVIDIA is always discrete, Intel always integrated; AMD is decided
        # from what else is present. The old "AMD on PCI bus 00 = iGPU"
        # heuristic was wrong: modern AMD APU iGPUs sit on a high bus
        # (c1:/64:), never 00 — that slot belongs to the Intel iGPU. It
        # misclassified AMD-iGPU + NVIDIA-dGPU laptops (Legion/ROG AMD),
        # which then lost hybrid/PRIME handling. Fixed first in the Gentoo
        # installer.
        local igpu_idx=-1 dgpu_idx=-1
        local i
        local -a amd_idxs=()
        for (( i=0; i<${#gpu_lines[@]}; i++ )); do
            local vendor="${gpu_vendors[$i]}"
            case "${vendor}" in
                nvidia) dgpu_idx=${i} ;;
                intel)  igpu_idx=${i} ;;
                amd)    amd_idxs+=("${i}") ;;
            esac
        done

        if (( ${#amd_idxs[@]} == 1 )); then
            if [[ ${dgpu_idx} -ge 0 && ${igpu_idx} -lt 0 ]]; then
                igpu_idx=${amd_idxs[0]}        # AMD iGPU + NVIDIA dGPU
            elif [[ ${igpu_idx} -ge 0 && ${dgpu_idx} -lt 0 ]]; then
                dgpu_idx=${amd_idxs[0]}        # Intel iGPU + AMD dGPU
            else
                dgpu_idx=${amd_idxs[0]}        # AMD as the extra GPU
            fi
        elif (( ${#amd_idxs[@]} >= 2 )); then
            # AMD iGPU + AMD dGPU (e.g. Framework 16): same driver either
            # way, assign deterministically so hybrid is reported correctly.
            igpu_idx=${amd_idxs[0]}
            dgpu_idx=${amd_idxs[1]}
        fi

        # If we found both iGPU and dGPU — hybrid setup
        if [[ ${igpu_idx} -ge 0 && ${dgpu_idx} -ge 0 ]]; then
            HYBRID_GPU="yes"
            IGPU_VENDOR="${gpu_vendors[$igpu_idx]}"
            IGPU_DEVICE_NAME="${gpu_names[$igpu_idx]}"
            DGPU_VENDOR="${gpu_vendors[$dgpu_idx]}"
            DGPU_DEVICE_NAME="${gpu_names[$dgpu_idx]}"

            # Primary GPU_VENDOR = dGPU vendor (controls driver install)
            GPU_VENDOR="${DGPU_VENDOR}"
            GPU_DEVICE_ID="${gpu_device_ids[$dgpu_idx]}"
            GPU_DEVICE_NAME="${DGPU_DEVICE_NAME}"

            einfo "Hybrid GPU detected: iGPU=${IGPU_DEVICE_NAME} + dGPU=${DGPU_DEVICE_NAME}"
        else
            # Multiple GPUs but can't classify — use first one
            HYBRID_GPU="no"
            GPU_VENDOR="${gpu_vendors[0]}"
            GPU_DEVICE_ID="${gpu_device_ids[0]}"
            GPU_DEVICE_NAME="${gpu_names[0]}"
        fi
    else
        # Single GPU
        HYBRID_GPU="no"
        GPU_VENDOR="${gpu_vendors[0]}"
        GPU_DEVICE_ID="${gpu_device_ids[0]}"
        GPU_DEVICE_NAME="${gpu_names[0]}"
    fi

    export GPU_VENDOR GPU_DEVICE_ID GPU_DEVICE_NAME
    export HYBRID_GPU IGPU_VENDOR IGPU_DEVICE_NAME DGPU_VENDOR DGPU_DEVICE_NAME

    einfo "GPU: ${GPU_DEVICE_NAME} (${GPU_VENDOR})"
    [[ "${HYBRID_GPU}" == "yes" ]] && einfo "Hybrid: ${IGPU_VENDOR} iGPU + ${DGPU_VENDOR} dGPU"

    # Explicit success: the line above is a bare test, so without a hybrid pair
    # the function would return 1 — and detect_all_hardware runs under `set -e`.
    return 0
}

# --- Peripheral Detection ---

# detect_bluetooth — Detect Bluetooth hardware via /sys/class/bluetooth
detect_bluetooth() {
    BLUETOOTH_DETECTED=0
    if [[ -d /sys/class/bluetooth ]] && ls /sys/class/bluetooth/hci* &>/dev/null 2>&1; then
        BLUETOOTH_DETECTED=1
        einfo "Bluetooth hardware detected"
    fi
    export BLUETOOTH_DETECTED
}

# detect_fingerprint — Detect fingerprint readers via USB vendor IDs
detect_fingerprint() {
    FINGERPRINT_DETECTED=0
    if ! command -v lsusb &>/dev/null; then
        export FINGERPRINT_DETECTED; return 0
    fi
    local lsusb_out
    lsusb_out=$(lsusb 2>/dev/null) || true
    # 06cb=Synaptics, 27c6=Goodix, 147e=AuthenTec, 138a=Validity
    if echo "${lsusb_out}" | grep -qiE '06cb:|27c6:|147e:|138a:'; then
        FINGERPRINT_DETECTED=1
        einfo "Fingerprint reader detected"
    # 04f3=Elan (ambivalent — touchpads and fingerprint — look for "fingerprint" in description)
    elif echo "${lsusb_out}" | grep -qi '04f3:' && echo "${lsusb_out}" | grep -qi 'fingerprint\|fprint'; then
        FINGERPRINT_DETECTED=1
        einfo "Fingerprint reader detected (Elan)"
    fi
    export FINGERPRINT_DETECTED
}

# detect_thunderbolt — Detect Thunderbolt controllers via sysfs or lspci
detect_thunderbolt() {
    THUNDERBOLT_DETECTED=0
    if [[ -d /sys/bus/thunderbolt/devices ]] && ls /sys/bus/thunderbolt/devices/[0-9]* &>/dev/null 2>&1; then
        THUNDERBOLT_DETECTED=1
        einfo "Thunderbolt controller detected"
    elif lspci -nn 2>/dev/null | grep -qi 'thunderbolt\|USB4'; then
        THUNDERBOLT_DETECTED=1
        einfo "Thunderbolt controller detected (lspci)"
    fi
    export THUNDERBOLT_DETECTED
}

# detect_sensors — Detect IIO sensors (accelerometer, gyroscope, ALS)
detect_sensors() {
    SENSORS_DETECTED=0
    if [[ -d /sys/bus/iio/devices ]]; then
        local dev
        for dev in /sys/bus/iio/devices/iio:device*; do
            [[ -d "${dev}" ]] || continue
            local dev_name
            dev_name=$(cat "${dev}/name" 2>/dev/null) || continue
            case "${dev_name}" in
                *accel*|*gyro*|*als*|*light*|*incli*)
                    SENSORS_DETECTED=1; einfo "IIO sensor detected: ${dev_name}"; break ;;
            esac
        done
    fi
    export SENSORS_DETECTED
}

# detect_webcam — Detect webcam via /sys/class/video4linux
detect_webcam() {
    WEBCAM_DETECTED=0
    if [[ -d /sys/class/video4linux ]]; then
        local dev
        for dev in /sys/class/video4linux/video*; do
            [[ -d "${dev}" ]] || continue
            local dev_name
            dev_name=$(cat "${dev}/name" 2>/dev/null) || true
            if [[ -n "${dev_name}" ]]; then
                WEBCAM_DETECTED=1; einfo "Webcam detected: ${dev_name}"; break
            fi
        done
    fi
    export WEBCAM_DETECTED
}

# --- Disk Detection ---

declare -ga AVAILABLE_DISKS=()

# lsblk_field — One value out of a line of `lsblk -P` (KEY="value" pairs)
#
# Columns separated by spaces cannot be split again: for "Samsung SSD 990 PRO"
# the model came out as "Samsung" and the transport as "SSD 990 PRO nvme"
# (void#39, gentoo#16).
lsblk_field() {
    local re="(^| )$1=\"([^\"]*)\""
    if [[ "$2" =~ ${re} ]]; then printf '%s' "${BASH_REMATCH[2]}"; fi
}

# _lsblk_mounted <columns> <device> — lsblk pairs with ALL the places it is mounted at
# MOUNTPOINT is just one of them. On btrfs / and /home are one partition, and the
# running system was not recognised when that one was /home or /var/lib/docker.
_lsblk_mounted() {
    lsblk -Pno "$1,MOUNTPOINTS" "$2" 2>/dev/null || lsblk -Pno "$1,MOUNTPOINT" "$2" 2>/dev/null    # util-linux before 2.37
}

# _mounts_in <line of the above> — one per line
_mounts_in() {
    local all
    all=$(lsblk_field MOUNTPOINTS "$1")
    printf '%b\n' "${all:-$(lsblk_field MOUNTPOINT "$1")}"
}

# detect_disks — List disks the system could be installed on
# Populates AVAILABLE_DISKS array: "device|size|model|transport"
detect_disks() {
    declare -ga AVAILABLE_DISKS=()

    local line name size model tran
    while IFS= read -r line; do
        [[ "$(lsblk_field TYPE "${line}")" == "disk" && "$(lsblk_field RO "${line}")" != "1" ]] || continue
        name=$(lsblk_field NAME "${line}")
        case "${name}" in
            ""|loop*|ram*|zram*|sr*|fd*) continue ;;
        esac
        size=$(lsblk_field SIZE "${line}")
        model=$(lsblk_field MODEL "${line}")
        tran=$(lsblk_field TRAN "${line}")
        model="${model//|/ }"
        AVAILABLE_DISKS+=("${name}|${size}|${model:-unknown}|${tran:-unknown}")
        einfo "Disk: /dev/${name} -- ${size} -- ${model:-unknown} (${tran:-unknown})"
    done < <(lsblk -dPno NAME,SIZE,MODEL,TRAN,TYPE,RO 2>/dev/null || true)

    if [[ ${#AVAILABLE_DISKS[@]} -eq 0 ]]; then
        ewarn "No suitable disks detected"
    fi
}

# disk_contents — What is on a disk now, one line per filesystem or partition
#
# Feeds the "type ERASE" gate. It does not try to recognise operating systems:
# anything on the disk is reason enough, including what this live medium cannot
# read (APFS, BitLocker), and void needed a separate detector for each of those.
#
# Returns 1 when the disk cannot be examined. "Nothing found" and "could not
# look" must not be the same answer: the first one lets Enter confirm the wipe.
disk_contents() {
    local listing line type path fstype label mpoint text
    listing=$(_lsblk_mounted PATH,TYPE,SIZE,FSTYPE,LABEL "$1") || return 1
    [[ -n "${listing}" ]] || return 1    # the disk itself is always listed

    while IFS= read -r line; do
        type=$(lsblk_field TYPE "${line}")
        path=$(lsblk_field PATH "${line}")
        fstype=$(lsblk_field FSTYPE "${line}")
        [[ "${type}" == "disk" && -z "${fstype}" ]] && continue
        label=$(lsblk_field LABEL "${line}")
        mpoint=$(_mounts_in "${line}" | paste -sd' ' -)
        text="${path}: $(lsblk_field SIZE "${line}") ${fstype:-unknown contents}"
        if [[ -n "${label}" ]]; then text+=" \"${label}\""; fi
        if [[ -n "${mpoint}" ]]; then text+=" (IN USE, mounted at ${mpoint})"; fi
        if declare -p DETECTED_OSES &>/dev/null && [[ -n "${DETECTED_OSES[${path}]:-}" ]]; then
            text+=" [${DETECTED_OSES[${path}]}]"
        fi
        printf '%s\n' "${text}"
    done <<< "${listing}"
}

# disk_problem — Why this device cannot be the target (prints nothing when it can)
#
# The wizard only offers whole writable disks; a config for --install can name
# anything. sfdisk --force would write a partition table into /dev/sda1 too, or
# over the USB stick this system is running from.
disk_problem() {
    local listing line mpoint first=1
    listing=$(_lsblk_mounted PATH,TYPE,RO "$1") || { echo "cannot be examined"; return 0; }
    while IFS= read -r line; do
        if [[ ${first} -eq 1 ]]; then
            first=0
            [[ "$(lsblk_field TYPE "${line}")" == "disk" ]] || { echo "is not a whole disk"; return 0; }
            [[ "$(lsblk_field RO "${line}")" != "1" ]] || { echo "is read-only"; return 0; }
        fi
        while IFS= read -r mpoint; do
            case "${mpoint}" in
                /|/usr|/nix|/nix/*|/iso|/cdrom|/run/initramfs/*|/run/archiso/*|/run/live/*|/lib/live/*|/usr/lib/live/*|/run/rootfsbase)
                    echo "holds the running live system"; return 0 ;;
            esac
        done < <(_mounts_in "${line}")
    done <<< "${listing}"
}

# --- Installed OS Detection ---

# detect_installed_oses — Scan partitions for installed operating systems
# Populates DETECTED_OSES associative array: partition -> OS name
detect_installed_oses() {
    declare -gA DETECTED_OSES=()
    LINUX_DETECTED=0
    WINDOWS_DETECTED=0

    einfo "Scanning for installed operating systems..."

    local part fstype
    while IFS=' ' read -r part fstype; do
        [[ -z "${part}" || -z "${fstype}" ]] && continue

        case "${fstype}" in
            ext4|xfs)
                _detect_linux_on_partition "${part}" "${fstype}" ""
                ;;
            btrfs)
                _detect_linux_on_partition "${part}" "${fstype}" ""
                if [[ -z "${DETECTED_OSES[${part}]:-}" ]]; then
                    # btrfs fallback: try subvol=@  (openSUSE, Ubuntu)
                    _detect_linux_on_partition "${part}" "${fstype}" "@"
                fi
                ;;
            ntfs)
                _detect_ntfs_on_partition "${part}"
                ;;
            BitLocker)
                DETECTED_OSES["${part}"]="Windows (BitLocker encrypted)"
                WINDOWS_DETECTED=1
                ;;
        esac
    done < <(lsblk -lno PATH,FSTYPE 2>/dev/null | awk '$2 != "" {print}')

    export LINUX_DETECTED WINDOWS_DETECTED

    # Log results
    if [[ ${#DETECTED_OSES[@]} -gt 0 ]]; then
        local p
        for p in "${!DETECTED_OSES[@]}"; do
            einfo "Detected OS: ${p} -> ${DETECTED_OSES[${p}]}"
        done
    else
        einfo "No other operating systems detected"
    fi

    serialize_detected_oses
}

# _detect_linux_on_partition — Try to find /etc/os-release on a Linux partition
# Args: partition fstype [subvol]
_detect_linux_on_partition() {
    local part="$1" fstype="$2" subvol="${3:-}"

    # Check if already mounted
    local existing_mount
    existing_mount=$(findmnt -n -o TARGET "${part}" 2>/dev/null | head -1) || true

    local tmp_mount="" needs_umount=0
    if [[ -n "${existing_mount}" ]]; then
        tmp_mount="${existing_mount}"
    else
        tmp_mount=$(mktemp -d /tmp/os-detect-XXXXXX)

        if ! mount_untouched "${part}" "${fstype}" "${tmp_mount}" "${subvol:+subvol=${subvol}}"; then
            rmdir "${tmp_mount}" 2>/dev/null || true
            return
        fi
        needs_umount=1
    fi

    if [[ -f "${tmp_mount}/etc/os-release" ]]; then
        local pretty_name
        pretty_name=$(sed -n 's/^PRETTY_NAME="\?\([^"]*\)"\?$/\1/p' "${tmp_mount}/etc/os-release" | head -1) || true
        if [[ -n "${pretty_name}" ]]; then
            DETECTED_OSES["${part}"]="${pretty_name}"
            LINUX_DETECTED=1
        fi
    fi

    if [[ "${needs_umount}" -eq 1 ]]; then
        release_untouched "${tmp_mount}" || true
        rmdir "${tmp_mount}" 2>/dev/null || true
    fi
}

# _detect_ntfs_on_partition — Check if NTFS partition is a Windows system drive
_detect_ntfs_on_partition() {
    local part="$1"

    local existing_mount
    existing_mount=$(findmnt -n -o TARGET "${part}" 2>/dev/null | head -1) || true

    local tmp_mount="" needs_umount=0
    if [[ -n "${existing_mount}" ]]; then
        tmp_mount="${existing_mount}"
    else
        tmp_mount=$(mktemp -d /tmp/os-detect-XXXXXX)

        if ! mount_untouched "${part}" ntfs "${tmp_mount}"; then
            rmdir "${tmp_mount}" 2>/dev/null || true
            return
        fi
        needs_umount=1
    fi

    if [[ -d "${tmp_mount}/Windows/System32" ]]; then
        DETECTED_OSES["${part}"]="Windows (system)"
        WINDOWS_DETECTED=1
    fi

    if [[ "${needs_umount}" -eq 1 ]]; then
        release_untouched "${tmp_mount}" || true
        rmdir "${tmp_mount}" 2>/dev/null || true
    fi
}

# serialize_detected_oses — DETECTED_OSES assoc array -> serialized string
# Format: "/dev/sda1=Windows|/dev/sda3=openSUSE Tumbleweed"
serialize_detected_oses() {
    local result="" part
    for part in "${!DETECTED_OSES[@]}"; do
        local name="${DETECTED_OSES[${part}]}"
        # Sanitize: replace | and = in OS names with -
        name="${name//|/-}"
        name="${name//=/-}"
        [[ -n "${result}" ]] && result+="|"
        result+="${part}=${name}"
    done
    DETECTED_OSES_SERIALIZED="${result}"
    export DETECTED_OSES_SERIALIZED
}

# deserialize_detected_oses — Serialized string -> DETECTED_OSES assoc array
# Restores WINDOWS_DETECTED and LINUX_DETECTED flags
deserialize_detected_oses() {
    declare -gA DETECTED_OSES=()
    WINDOWS_DETECTED="${WINDOWS_DETECTED:-0}"
    LINUX_DETECTED="${LINUX_DETECTED:-0}"

    local serialized="${DETECTED_OSES_SERIALIZED:-}"
    [[ -z "${serialized}" ]] && return 0

    local IFS='|'
    local entry
    for entry in ${serialized}; do
        local part="${entry%%=*}"
        local name="${entry#*=}"
        [[ -z "${part}" || -z "${name}" ]] && continue
        DETECTED_OSES["${part}"]="${name}"

        # Restore flags
        if [[ "${name}" == *"Windows"* ]]; then
            WINDOWS_DETECTED=1
        else
            LINUX_DETECTED=1
        fi
    done

    export WINDOWS_DETECTED LINUX_DETECTED
}

# --- Full Detection ---

# detect_all_hardware — Run all hardware detection
detect_all_hardware() {
    einfo "=== Hardware Detection ==="
    detect_cpu
    detect_gpu
    detect_bluetooth
    detect_fingerprint
    detect_thunderbolt
    detect_sensors
    detect_webcam
    detect_disks
    detect_installed_oses
    einfo "=== Hardware Detection Complete ==="
}

# get_hardware_summary — Format hardware info for display
get_hardware_summary() {
    local summary=""
    summary+="CPU: ${CPU_MODEL:-unknown}\n"
    summary+="  Cores: ${CPU_CORES:-?}\n"
    summary+="\n"
    if [[ "${HYBRID_GPU:-no}" == "yes" ]]; then
        summary+="GPU: Hybrid (iGPU + dGPU)\n"
        summary+="  iGPU: ${IGPU_DEVICE_NAME:-unknown} (${IGPU_VENDOR:-unknown})\n"
        summary+="  dGPU: ${DGPU_DEVICE_NAME:-unknown} (${DGPU_VENDOR:-unknown})\n"
    else
        summary+="GPU: ${GPU_DEVICE_NAME:-unknown}\n"
        summary+="  Vendor: ${GPU_VENDOR:-unknown}\n"
    fi
    [[ "${BLUETOOTH_DETECTED:-0}" == "1" ]] && summary+="  Bluetooth: detected\n"
    [[ "${FINGERPRINT_DETECTED:-0}" == "1" ]] && summary+="  Fingerprint reader: detected\n"
    [[ "${THUNDERBOLT_DETECTED:-0}" == "1" ]] && summary+="  Thunderbolt: detected\n"
    [[ "${SENSORS_DETECTED:-0}" == "1" ]] && summary+="  IIO sensors: detected (2-in-1)\n"
    [[ "${WEBCAM_DETECTED:-0}" == "1" ]] && summary+="  Webcam: detected\n"
    summary+="\n"
    summary+="Disks:\n"
    local entry
    for entry in "${AVAILABLE_DISKS[@]}"; do
        local name size model tran
        IFS='|' read -r name size model tran <<< "${entry}"
        summary+="  /dev/${name}: ${size} ${model} (${tran})\n"
    done
    summary+="\n"
    if [[ ${#DETECTED_OSES[@]} -gt 0 ]]; then
        summary+="Detected operating systems:\n"
        local p
        for p in "${!DETECTED_OSES[@]}"; do
            summary+="  ${p}: ${DETECTED_OSES[${p}]}\n"
        done
    else
        summary+="Detected operating systems: none\n"
    fi
    dialog_text "${summary}"
}
