#!/usr/bin/env bash
# tests/e2e/vm.sh — maszyna wirtualna do testów instalatora
#
#   vm.sh setup              pobierz live ISO (suma SHA-256), wyjmij jądro, zrób klucz
#   vm.sh live <dysk> [GB]   start z live ISO; dysk powstaje, gdy go nie ma
#   vm.sh disk <dysk>        zimny start z dysku
#   vm.sh wpusc              klucz SSH na live ISO przez konsolę szeregową
#   vm.sh ssh [polecenie]    root w maszynie
#   vm.sh wgraj              skopiuj instalator do /root/slackware w maszynie
#   vm.sh drzewo             kopia -current z obrazu DVD (5,5 GB) dla serwera pakietów
#   vm.sh shot <plik.png>    zrzut ekranu; vm.sh qmp … — klawisze (qmp.py)
#   vm.sh stan | stop        czy działa | wyłącz
#
# Obok QEMU działa serwer.py: maszyna widzi go jako https://10.0.2.2:$HTTPS_PORT
# (na gospodarzu 127.0.0.1). Oba w jednej jednostce systemd i pod jednym limitem.
#
# Wszystko leży w $VM_DIR (dyski w plikach) i słucha tylko na 127.0.0.1. Sieć
# gospodarza bez zmian: QEMU w trybie użytkownika. Partycjonowanie zawsze w
# środku maszyny, nigdy na dyskach gospodarza.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VM_DIR="${VM_DIR:-${HOME}/vm/slackware}"
NAME="vm-slackware"
SSH_PORT="${SSH_PORT:-2231}"
VNC_DISPLAY="${VNC_DISPLAY:-3}"          # 3 = port 5903
HTTPS_PORT="${HTTPS_PORT:-8443}"
# Gospodarz niesie też inne usługi: twardy limit na cały proces QEMU, a pamięć
# gościa mniejsza o to, czego QEMU potrzebuje dla siebie.
CPUS=4
# Po tym numerze gosc.sh poznaje dysk, który wolno mu skasować
DISK_SERIAL="SLACKWARE-TEST"
GUEST_MEM="${GUEST_MEM:-5G}"         # mniej: czy GRUB ma dość pamięci na Argon2id
LIMITS=(-p MemoryMax=6G -p MemorySwapMax=0 -p "CPUQuota=$(( CPUS * 100 ))%" -p CPUWeight=20)

LIVE_URL="https://repo-default.voidlinux.org/live/current"
LIVE_ISO="void-live-x86_64-20250202-base.iso"
DVD_URL="https://slackware.nl/slackware/slackware64-current-iso"
DVD_ISO="slackware64-current-install-dvd.iso"
LIVE_USER="root" LIVE_PASS="voidlinux"
LIVE_CMDLINE="root=live:CDLABEL=VOID_LIVE ro init=/sbin/init rd.luks=0 rd.md=0 rd.dm=0 loglevel=4 vconsole.keymap=us locale.LANG=en_US.UTF-8 rd.live.overlay.overlayfs=1 console=tty0 console=ttyS0,115200"

die() { echo "vm.sh: $*" >&2; exit 1; }

find_qemu() {
    local q
    for q in qemu-system-x86_64 /usr/libexec/qemu-kvm; do
        if command -v "${q}" >/dev/null; then command -v "${q}"; return 0; fi
    done
    die "brak QEMU"
}

find_ovmf() {   # CODE|VARS
    local f
    for f in /usr/share/edk2/ovmf/OVMF_"$1".fd /usr/share/OVMF/OVMF_"$1".fd \
             /usr/share/edk2/x64/OVMF_"$1".4m.fd /usr/share/OVMF/OVMF_"$1"_4M.fd; do
        if [[ -f "${f}" ]]; then echo "${f}"; return 0; fi
    done
    die "brak OVMF_$1.fd"
}

# Tylko nasza maszyna: jednostka systemd o naszej nazwie, nie dopasowanie po "qemu"
is_running() { systemctl --user is-active --quiet "${NAME}.service"; }

# nazwa dysku trafia do ścieżki i do opcji QEMU, gdzie przecinek rozdziela pola
disk_name() { [[ "${1:-}" =~ ^[A-Za-z0-9_-]+$ ]] || die "nazwa dysku: litery, cyfry, - i _"; echo "$1"; }

setup() {
    mkdir -p "${VM_DIR}"; cd "${VM_DIR}"
    if [[ ! -f "${LIVE_ISO}" ]]; then
        local sum
        curl -fsSL -o sha256sum.txt "${LIVE_URL}/sha256sum.txt"
        sum=$(sed -n "s/^SHA256 (${LIVE_ISO}) = //p" sha256sum.txt)
        [[ -n "${sum}" ]] || die "brak sumy dla ${LIVE_ISO}"
        curl -fsSL -C - -o "${LIVE_ISO}.part" "${LIVE_URL}/${LIVE_ISO}"
        echo "${sum}  ${LIVE_ISO}.part" | sha256sum -c - || die "zła suma ${LIVE_ISO}.part"
        mv "${LIVE_ISO}.part" "${LIVE_ISO}"
    fi
    [[ -f vmlinuz ]] || python3 "${HERE}/iso.py" "${LIVE_ISO}" /boot/vmlinuz vmlinuz
    [[ -f initrd ]]  || python3 "${HERE}/iso.py" "${LIVE_ISO}" /boot/initrd initrd
    [[ -f id_vm ]]   || ssh-keygen -q -t ed25519 -N "" -C "${NAME}" -f id_vm
    [[ -f serwer.crt ]] || openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 \
        -subj "/CN=${NAME}" -addext "subjectAltName=IP:10.0.2.2" -keyout serwer.key -out serwer.crt 2>/dev/null
    chmod 600 serwer.key
    echo "gotowe: ${VM_DIR}"
}

tree() {
    mkdir -p "${VM_DIR}"; cd "${VM_DIR}"
    [[ ! -d drzewo ]] || die "${VM_DIR}/drzewo już jest; nowsze: usuń katalog i powtórz"
    curl -fsSL -C - -o "${DVD_ISO}" "${DVD_URL}/${DVD_ISO}"
    python3 "${HERE}/iso.py" --drzewo "${DVD_ISO}" drzewo.nowe
    # Suma obrazu z tego samego serwera niczego by nie dowiodła; liczy się lista w środku
    ( cd drzewo.nowe && grep -E ' \./slackware64/.*\.txz$' CHECKSUMS.md5 | md5sum -c --quiet - ) || die "drzewo niezgodne z CHECKSUMS.md5"
    mv drzewo.nowe drzewo
    rm "${DVD_ISO}"
    echo "drzewo: ${VM_DIR}/drzewo"
}

start() {   # live|disk <dysk> [GB]
    local mode="$1" disk size="${3:-45}"
    disk=$(disk_name "${2:-}")
    cd "${VM_DIR}" 2>/dev/null || die "najpierw: vm.sh setup"
    is_running && die "maszyna już działa — jedna naraz (vm.sh stop)"
    [[ -w /dev/kvm ]] || die "brak dostępu do /dev/kvm"

    if [[ ! -f "${disk}.qcow2" ]]; then
        [[ "${mode}" == "live" ]] || die "nie ma dysku ${disk}.qcow2"
        qemu-img create -q -f qcow2 "${disk}.qcow2" "${size}G"
    fi
    [[ -f "${disk}.vars.fd" ]] || cp "$(find_ovmf VARS)" "${disk}.vars.fd"
    chmod u+w "${disk}.vars.fd"

    # shellcheck disable=SC2054  # przecinki należą do opcji QEMU
    local -a q=(
        -name "${NAME}" -machine q35,accel=kvm -cpu host -smp "${CPUS}" -m "${GUEST_MEM}"
        -drive "if=pflash,format=raw,readonly=on,file=$(find_ovmf CODE)"
        -drive "if=pflash,format=raw,file=${VM_DIR}/${disk}.vars.fd"
        -drive "file=${VM_DIR}/${disk}.qcow2,if=none,id=d0,format=qcow2,discard=unmap"
        # Jak dysk SSD na SATA: nieobrotowy, z TRIM i sektorem fizycznym 4 KB
        -device "ide-hd,drive=d0,bus=ide.0,bootindex=1,serial=${DISK_SERIAL},rotation_rate=1,logical_block_size=512,physical_block_size=4096"
        -device virtio-rng-pci
        -netdev "user,id=n0,hostfwd=tcp:127.0.0.1:${SSH_PORT}-:22" -device virtio-net-pci,netdev=n0
        -vga std -display none -vnc "127.0.0.1:${VNC_DISPLAY}"
        -qmp "unix:${VM_DIR}/qmp.sock,server=on,wait=off"
        -chardev "socket,id=s0,path=${VM_DIR}/serial.sock,server=on,wait=off,logfile=${VM_DIR}/serial.log"
        -serial chardev:s0
    )
    if [[ "${mode}" == "live" ]]; then
        q+=(-cdrom "${VM_DIR}/${LIVE_ISO}" -kernel "${VM_DIR}/vmlinuz" -initrd "${VM_DIR}/initrd" -append "${LIVE_CMDLINE}")
    fi

    rm -f qmp.sock serial.sock serial.log
    export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    systemctl --user reset-failed "${NAME}.service" 2>/dev/null || true
    # shellcheck disable=SC2016  # rozwija wewnętrzny bash
    systemd-run --user --quiet --collect --unit="${NAME}" "${LIMITS[@]}" -- \
        bash -c 'if [[ -f "$2/serwer.crt" ]]; then python3 "$1" "$2" "$3" & fi; shift 3; exec "$@"' _ \
        "${HERE}/serwer.py" "${VM_DIR}" "${HTTPS_PORT}" "$(find_qemu)" "${q[@]}"
    sleep 2
    is_running || { journalctl --user -u "${NAME}" -n 20 --no-pager >&2; die "QEMU nie wystartował"; }
    echo "start: ${mode} ${disk} (ssh 127.0.0.1:${SSH_PORT}, vnc 127.0.0.1:$(( 5900 + VNC_DISPLAY )))"
}

vm_ssh() {
    ssh -i "${VM_DIR}/id_vm" -p "${SSH_PORT}" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=5 \
        -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR root@127.0.0.1 "$@"
}

let_in() {
    python3 "${HERE}/konsola.py" "${VM_DIR}/serial.sock" "${VM_DIR}/id_vm.pub" "${LIVE_USER}" "${LIVE_PASS}"
    local i
    for i in $(seq 1 30); do
        if vm_ssh true 2>/dev/null; then echo "SSH działa (próba ${i})"; return 0; fi
        sleep 1
    done
    die "klucz wpuszczony, ale SSH nie odpowiada"
}

upload() {
    local repo; repo="$(cd "${HERE}/../.." && pwd)"
    vm_ssh 'rm -rf /root/slackware && mkdir -p /root/slackware'
    tar -C "${repo}" -cf - install.sh configure.sh lib tui data hooks presets tests | vm_ssh 'tar -C /root/slackware -xf -'
    [[ ! -f "${VM_DIR}/serwer.crt" ]] || vm_ssh 'cat > /root/serwer.crt' < "${VM_DIR}/serwer.crt"
    echo "instalator w /root/slackware"
}

stop() {
    if is_running; then systemctl --user stop "${NAME}.service"; fi
    echo "zatrzymana"
}

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export QMP_SOCK="${VM_DIR}/qmp.sock"
cmd="${1:-}"
if [[ $# -gt 0 ]]; then shift; fi
case "${cmd}" in
    setup) setup ;;
    drzewo) tree ;;
    live)  start live "$@" ;;
    disk)  start disk "$@" ;;
    wpusc) let_in ;;
    ssh)   vm_ssh "$@" ;;
    wgraj) upload ;;
    shot)  python3 "${HERE}/qmp.py" shot "$(realpath -m "${1:?plik}")" ;;
    qmp)   python3 "${HERE}/qmp.py" "$@" ;;
    stan)  if is_running; then echo "działa"; else echo "nie działa"; exit 1; fi ;;
    stop)  stop ;;
    *)     sed -n '2,21p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
