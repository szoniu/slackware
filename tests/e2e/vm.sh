#!/usr/bin/env bash
# tests/e2e/vm.sh — maszyna wirtualna do testów instalatora
#
#   vm.sh setup              pobierz live ISO (suma SHA-256), wyjmij jądro, zrób klucz
#   vm.sh live <dysk> [GB]   start z live ISO; dysk powstaje, gdy go nie ma (45 GB albo DYSK_GB)
#   vm.sh disk <dysk>        zimny start z dysku
#   vm.sh wpusc              klucz SSH na live ISO przez konsolę szeregową
#   vm.sh ssh [polecenie]    root w maszynie
#   vm.sh wgraj              skopiuj instalator do /root/slackware w maszynie
#   vm.sh drzewo             kopia -current z obrazu DVD (5,5 GB) dla serwera pakietów
#   vm.sh starsze [pelne]    pakiety krótkiej listy (albo wszystkie) z lustra, które stanęło na starszym -current
#   vm.sh shot <plik.png>    zrzut ekranu; vm.sh ekran kolor X,Y — piksel (ekran.py); vm.sh qmp … — klawisze (qmp.py)
#   vm.sh stan | stop        czy działa | wyłącz
#   vm.sh odetnij            odcięcie zasilania: gość nie dopisze już niczego na dysk
#   vm.sh kopia <dysk> <kopia>  dysk działającej maszyny taki, jaki zostałby po odcięciu zasilania w tej chwili
#   vm.sh z_obrazu <plik.img> <dysk> <GB>  dysk maszyny z gotowego obrazu, powiększony (pendrive.sh)
#   vm.sh obraz              raz, na gospodarzu bez systemd: obraz Dockera z QEMU
#
# Obok QEMU działa serwer.py: maszyna widzi go jako https://10.0.2.2:$HTTPS_PORT
# (na gospodarzu 127.0.0.1). Oba w jednej jednostce systemd i pod jednym limitem,
# a tam, gdzie systemd nie ma, w jednym kontenerze Dockera o tej samej nazwie.
#
# VM_GPU=3d daje maszynie kartę virtio z akceleracją (tylko w kontenerze, przez
# /dev/dri gospodarza). Domyślna std to zwykły VGA bez 3D. Instalator nie zna żadnej z nich.
# fhd to ten sam zwykły VGA z ekranem 1920x1080, na którym pulpit.sh trafia w to, co klika:
# do hibernacji, której jądro z kartą 3D odmawia.
#
# VM_RTC='+1 hour' przesuwa zegar sprzętowy maszyny, jak po Windows, który trzyma w
# nim czas lokalny. Bez tego jest dokładny i w UTC, więc błędów zegara nie widać.
# Wyłącza też kvmclock: z nim jądro bierze czas wprost od gospodarza i zegara
# sprzętowego nie używa. HPET jest wyłączony zawsze, bo zabiera przerwania zegarowi i
# hwclock kończy się po 10 s błędem "select() ... timed out".
#
# VM_SECBOOT=1 (z VM_LIVE=fedora): firmware z kluczami Microsoftu i włączonym Secure
# Bootem. Live ISO rusza wtedy z napędu, przez swój podpisany shim, a klucz SSH wpuszcza
# "klopoty.sh secureboot", bo konsoli szeregowej nie ma.
#
# VM_DRUGI=<nazwa> dokłada drugi dysk (4 GB, numer seryjny OBCY-DYSK), a VM_ZAMIANA=1
# zamienia ich kolejność, jak bywa po restarcie: nasz jest wtedy /dev/sdb.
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
VM_GPU="${VM_GPU:-std}"
# Po tym numerze gosc.sh poznaje dysk, który wolno mu skasować
DISK_SERIAL="SLACKWARE-TEST"
GUEST_MEM="${GUEST_MEM:-5G}"         # mniej: czy GRUB ma dość pamięci na Argon2id
LIMITS=(-p MemoryMax=6G -p MemorySwapMax=0 -p "CPUQuota=$(( CPUS * 100 ))%" -p CPUWeight=20)

# VM_LIVE=fedora: drugie live ISO, z innej rodziny (systemd, dnf, SELinux, zaostrzona
# polityka kryptograficzna). Tak samo trzeba je najpierw pobrać: VM_LIVE=fedora vm.sh setup
VM_LIVE="${VM_LIVE:-void}"
DVD_URL="https://slackware.nl/slackware/slackware64-current-iso"
DVD_ISO="slackware64-current-install-dvd.iso"
# Lustro, które stanęło 19.10.2026: jądro 7.2.11, GRUB 2.16-4, starsze pkgtools
# i slackpkg. Komplet z podpisaną listą, więc instalator przyjmuje go jak każde inne.
OLD_URL="${OLD_URL:-http://mirror.datacenter.by/pub/slackware}"
IMAGE="vm-slackware"
LIVE_USER="root"
case "${VM_LIVE}" in
    void)   LIVE_URL="https://repo-default.voidlinux.org/live/current" LIVE_SUMS="sha256sum.txt"
            LIVE_ISO="void-live-x86_64-20250202-base.iso" LIVE_PASS="voidlinux"
            LIVE_KERNEL="/boot/vmlinuz" LIVE_INITRD="/boot/initrd" LIVE_BOOT=""
            LIVE_CMDLINE="root=live:CDLABEL=VOID_LIVE ro init=/sbin/init rd.luks=0 rd.md=0 rd.dm=0 loglevel=4 vconsole.keymap=us locale.LANG=en_US.UTF-8 rd.live.overlay.overlayfs=1 console=tty0 console=ttyS0,115200" ;;
    fedora) LIVE_URL="https://dl.fedoraproject.org/pub/fedora/linux/releases/45/Spins/x86_64/iso" LIVE_SUMS="Fedora-Spins-45-1.4-x86_64-CHECKSUM"
            LIVE_ISO="Fedora-i3-Live-45-1.4.x86_64.iso" LIVE_PASS=""
            LIVE_KERNEL="/boot/x86_64/loader/linux" LIVE_INITRD="/boot/x86_64/loader/initrd" LIVE_BOOT="fedora-"
            LIVE_CMDLINE="root=live:CDLABEL=Fedora-i3-Live-45 rd.live.image console=tty0 console=ttyS0,115200" ;;
    *)      echo "vm.sh: VM_LIVE: void albo fedora" >&2; exit 1 ;;
esac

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
    if [[ ${DOCKER} -eq 1 ]]; then echo "/usr/share/edk2/ovmf/OVMF_$1.fd"; return 0; fi
    for f in /usr/share/edk2/ovmf/OVMF_"$1".fd /usr/share/OVMF/OVMF_"$1".fd \
             /usr/share/edk2/x64/OVMF_"$1".4m.fd /usr/share/OVMF/OVMF_"$1"_4M.fd; do
        if [[ -f "${f}" ]]; then echo "${f}"; return 0; fi
    done
    die "brak OVMF_$1.fd"
}

if command -v systemctl >/dev/null; then DOCKER=0; else DOCKER=1; fi
# Tylko nasza maszyna: jednostka albo kontener o naszej nazwie, nie dopasowanie po "qemu"
is_running() {
    if [[ ${DOCKER} -eq 1 ]]; then [[ "$(docker inspect -f '{{.State.Running}}' "${NAME}" 2>/dev/null)" == true ]]
    else systemctl --user is-active --quiet "${NAME}.service"; fi
}
# w_obrazie <polecenie…> — narzędzia QEMU: z gospodarza albo z obrazu
w_obrazie() {
    if [[ ${DOCKER} -eq 0 ]]; then "$@"; return; fi
    docker run --rm --network none --user "$(id -u):$(id -g)" -v "${VM_DIR}:${VM_DIR}" -w "${VM_DIR}" "${IMAGE}" "$@"
}

# nazwa dysku trafia do ścieżki i do opcji QEMU, gdzie przecinek rozdziela pola
disk_name() { [[ "${1:-}" =~ ^[A-Za-z0-9_-]+$ ]] || die "nazwa dysku: litery, cyfry, - i _"; echo "$1"; }

setup() {
    mkdir -p "${VM_DIR}"; cd "${VM_DIR}"
    if [[ ! -f "${LIVE_ISO}" ]]; then
        local sum
        curl -fsSL -o sha256sum.txt "${LIVE_URL}/${LIVE_SUMS}"
        sum=$(sed -n "s/^SHA256 (${LIVE_ISO}) = //p" sha256sum.txt)
        [[ -n "${sum}" ]] || die "brak sumy dla ${LIVE_ISO}"
        curl -fsSL -C - -o "${LIVE_ISO}.part" "${LIVE_URL}/${LIVE_ISO}"
        echo "${sum}  ${LIVE_ISO}.part" | sha256sum -c - || die "zła suma ${LIVE_ISO}.part"
        mv "${LIVE_ISO}.part" "${LIVE_ISO}"
    fi
    [[ -f "${LIVE_BOOT}vmlinuz" ]] || python3 "${HERE}/iso.py" "${LIVE_ISO}" "${LIVE_KERNEL}" "${LIVE_BOOT}vmlinuz"
    [[ -f "${LIVE_BOOT}initrd" ]]  || python3 "${HERE}/iso.py" "${LIVE_ISO}" "${LIVE_INITRD}" "${LIVE_BOOT}initrd"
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
    local mode="$1" disk size="${3:-${DYSK_GB:-45}}"
    disk=$(disk_name "${2:-}")
    cd "${VM_DIR}" 2>/dev/null || die "najpierw: vm.sh setup"
    is_running && die "maszyna już działa — jedna naraz (vm.sh stop)"
    # W Dockerze dostęp daje --group-add, na gospodarzu konto nie musi go mieć
    [[ -w /dev/kvm || ( ${DOCKER} -eq 1 && -c /dev/kvm ) ]] || die "brak dostępu do /dev/kvm"

    if [[ ! -f "${disk}.qcow2" ]]; then
        [[ "${mode}" == "live" ]] || die "nie ma dysku ${disk}.qcow2"
        w_obrazie qemu-img create -q -f qcow2 "${disk}.qcow2" "${size}G"
    fi
    local sb="" maszyna="q35,accel=kvm,hpet=off" procesor="host"
    if [[ -n "${VM_RTC:-}" ]]; then procesor+=",kvmclock=off"; fi
    if [[ "${VM_SECBOOT:-0}" == 1 ]]; then sb=".secboot" maszyna+=",smm=on"; fi
    [[ -f "${disk}.vars.fd" ]] || w_obrazie cat "$(find_ovmf "VARS${sb}")" > "${disk}.vars.fd"
    chmod u+w "${disk}.vars.fd"

    local -a drugi=()
    local nasz=0 obcy=1
    if [[ "${VM_ZAMIANA:-0}" == 1 ]]; then nasz=1 obcy=0; fi
    if [[ -n "${VM_DRUGI:-}" ]]; then
        local plik; plik="$(disk_name "${VM_DRUGI}").qcow2"
        [[ -f "${plik}" ]] || w_obrazie qemu-img create -q -f qcow2 "${plik}" 4G
        # shellcheck disable=SC2054
        drugi=(-drive "file=${VM_DIR}/${plik},if=none,id=d1,format=qcow2" -device "ide-hd,drive=d1,bus=ide.${obcy},serial=OBCY-DYSK,rotation_rate=1")
    fi

    # shellcheck disable=SC2054  # przecinki należą do opcji QEMU
    local -a q=(
        -name "${NAME}" -machine "${maszyna}" -cpu "${procesor}" -smp "${CPUS}" -m "${GUEST_MEM}"
        -drive "if=pflash,format=raw,readonly=on,file=$(find_ovmf "CODE${sb}")"
        -drive "if=pflash,format=raw,file=${VM_DIR}/${disk}.vars.fd"
        -drive "file=${VM_DIR}/${disk}.qcow2,if=none,id=d0,format=qcow2,discard=unmap"
        # Jak dysk SSD na SATA: nieobrotowy, z TRIM i sektorem fizycznym 4 KB
        -device "ide-hd,drive=d0,bus=ide.${nasz},bootindex=1,serial=${DISK_SERIAL},rotation_rate=1,logical_block_size=512,physical_block_size=4096"
        "${drugi[@]}"
        -device virtio-rng-pci
        -rtc "base=$(date -u -d "${VM_RTC:-now}" +%Y-%m-%dT%H:%M:%S)"
        -netdev "user,id=n0,hostfwd=tcp:127.0.0.1:${SSH_PORT}-:22" -device virtio-net-pci,netdev=n0
        -vnc "127.0.0.1:${VNC_DISPLAY}"
        # Mysz w punktach ekranu (qmp.py click) i karta dźwiękowa, której nikt nie słucha
        -device virtio-tablet-pci -audiodev none,id=a0 -device intel-hda -device hda-duplex,audiodev=a0
        -qmp "unix:${VM_DIR}/qmp.sock,server=on,wait=off"
        -chardev "socket,id=s0,path=${VM_DIR}/serial.sock,server=on,wait=off,logfile=${VM_DIR}/serial.log"
        -serial chardev:s0
    )
    local -a dri=()
    # shellcheck disable=SC2054
    case "${VM_GPU}" in
        std) q+=(-vga std -display none) ;;
        fhd) q+=(-vga none -device VGA,xres=1920,yres=1080 -display none) ;;
        3d)  [[ ${DOCKER} -eq 1 && -c /dev/dri/renderD128 ]] || die "VM_GPU=3d: potrzebny kontener i /dev/dri/renderD128"
             q+=(-device virtio-vga-gl,xres=1920,yres=1080 -display egl-headless,rendernode=/dev/dri/renderD128)
             dri=(--device /dev/dri/renderD128 --group-add "$(stat -c %g /dev/dri/renderD128)" -e HOME=/tmp) ;;
        *)   die "VM_GPU: std, fhd albo 3d" ;;
    esac
    if [[ "${mode}" == "live" && -n "${sb}" ]]; then
        # shellcheck disable=SC2054
        q+=(-global driver=cfi.pflash01,property=secure,value=on -drive "file=${VM_DIR}/${LIVE_ISO},if=none,id=cd,media=cdrom,readonly=on" -device ide-cd,drive=cd,bus=ide.2,bootindex=0)
    elif [[ "${mode}" == "live" ]]; then
        q+=(-cdrom "${VM_DIR}/${LIVE_ISO}" -kernel "${VM_DIR}/${LIVE_BOOT}vmlinuz" -initrd "${VM_DIR}/${LIVE_BOOT}initrd" -append "${LIVE_CMDLINE}")
    fi

    rm -f qmp.sock serial.sock serial.log
    # shellcheck disable=SC2016  # rozwija wewnętrzny bash
    local -a run=(bash -c 'if [[ -f "$2/serwer.crt" ]]; then python3 "$1" "$2" "$3" & fi; shift 3; exec "$@"' _
        "${HERE}/serwer.py" "${VM_DIR}" "${HTTPS_PORT}")
    if [[ ${DOCKER} -eq 1 ]]; then
        docker rm "${NAME}" >/dev/null 2>&1 || true
        # Sieć gospodarza, bo wszystko i tak słucha na 127.0.0.1; niczego w niej nie zmienia
        docker run -d --init --name "${NAME}" --network host --user "$(id -u):$(id -g)" --group-add "$(stat -c %g /dev/kvm)" \
            --device /dev/kvm "${dri[@]}" --cpus "${CPUS}" --cpu-shares 200 --memory 6g --memory-swap 6g \
            -v "${VM_DIR}:${VM_DIR}" -v "${HERE}:${HERE}:ro" -w "${VM_DIR}" "${IMAGE}" "${run[@]}" qemu-system-x86_64 "${q[@]}" >/dev/null
    else
        export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
        systemctl --user reset-failed "${NAME}.service" 2>/dev/null || true
        systemd-run --user --quiet --collect --unit="${NAME}" "${LIMITS[@]}" -- "${run[@]}" "$(find_qemu)" "${q[@]}"
    fi
    sleep 2
    if ! is_running; then
        if [[ ${DOCKER} -eq 1 ]]; then docker logs --tail 20 "${NAME}" >&2; else journalctl --user -u "${NAME}" -n 20 --no-pager >&2; fi
        die "QEMU nie wystartował"
    fi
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
    if is_running; then
        if [[ ${DOCKER} -eq 1 ]]; then docker stop -t 5 "${NAME}" >/dev/null; else systemctl --user stop "${NAME}.service"; fi
    fi
    if [[ ${DOCKER} -eq 1 ]]; then docker rm "${NAME}" >/dev/null 2>&1 || true; fi
    echo "zatrzymana"
}

cut_power() {
    if [[ ${DOCKER} -eq 1 ]]; then docker kill -s KILL "${NAME}" >/dev/null; else systemctl --user kill --signal=SIGKILL "${NAME}.service"; fi
    while is_running; do sleep 1; done
    echo "zasilanie odcięte"
}

# Zatrzymana maszyna ma na dysku wszystko, co gość wysłał, a w kopii nie ma tego, co trzymał w pamięci.
# QEMU przy "stop" zapisuje też własne tablice qcow2, więc plik da się skopiować w biegu.
copy_running() {
    local z cel kod=0; z=$(disk_name "$1"); cel=$(disk_name "$2")
    is_running || die "maszyna nie działa"
    python3 "${HERE}/qmp.py" cmd '{"execute": "stop"}' > /dev/null
    cp --reflink=auto "${VM_DIR}/${z}.qcow2" "${VM_DIR}/${cel}.qcow2" && cp "${VM_DIR}/${z}.vars.fd" "${VM_DIR}/${cel}.vars.fd" || kod=1
    python3 "${HERE}/qmp.py" cmd '{"execute": "cont"}' > /dev/null
    [[ ${kod} -eq 0 ]] || die "kopia się nie udała"
}

# Obraz jest poza $VM_DIR, a kontener widzi tylko ten katalog
from_image() {
    local cel kod=0; cel=$(disk_name "${2:-}"); [[ -f "${1:-}" ]] || die "nie ma pliku ${1:-}"
    if is_running; then die "maszyna działa, a to nadpisuje jej dysk"; fi
    cp --reflink=auto "$1" "${VM_DIR}/${cel}.raw"
    { w_obrazie qemu-img convert -f raw -O qcow2 "${VM_DIR}/${cel}.raw" "${VM_DIR}/${cel}.qcow2" &&
        w_obrazie qemu-img resize -q "${VM_DIR}/${cel}.qcow2" "${3:?rozmiar w GB}G"; } || kod=1
    rm "${VM_DIR}/${cel}.raw"
    [[ ${kod} -eq 0 ]] || die "z obrazu nie powstał dysk"
}

image() {
    [[ ${DOCKER} -eq 1 ]] || die "tu jest systemd, wystarczy QEMU z pakietu"
    docker build -q -t "${IMAGE}" -f "${HERE}/Containerfile" "${HERE}"
}

# starsze [pelne] — bez argumentu tylko pakiety krótkiej listy: 250 MB zamiast całego drzewa.
# Co ma tę samą sumę w nowszym drzewie, jest z niego kopiowane; pełne to potem ok. 4 GB pobierania.
older() {
    local url="${OLD_URL}/slackware64-current" names="${HERE}/../../data/packages-minimal.txt" cel=starsze
    if [[ "${1:-}" == pelne ]]; then names=""; cel=starsze-pelne; fi
    mkdir -p "${VM_DIR}"; cd "${VM_DIR}"
    [[ ! -d "${cel}" ]] || die "${VM_DIR}/${cel} już jest"
    rm -rf "${cel}.nowe"; mkdir "${cel}.nowe"; cd "${cel}.nowe"
    curl -fsS --remote-name-all "${url}"/{CHECKSUMS.md5,CHECKSUMS.md5.asc,PACKAGES.TXT,FILELIST.TXT,ChangeLog.txt,GPG-KEY}
    curl -fsS --create-dirs -o slackware64/PACKAGES.TXT "${url}/slackware64/PACKAGES.TXT"    # z tego są rozmiary
    if [[ -n "${names}" ]]; then sed 's/#.*//' "${names}" | tr -s ' \t' '\n\n'; fi | awk -v wszystkie="$([[ -n "${names}" ]] || echo 1)" '
        FILENAME == "-" { if ($1 != "") want[$1] = 1; next }
        $2 ~ /^\.\/slackware64\/.*\.txz(\.asc)?$/ {
            name = $2; sub(/^.*\//, "", name); sub(/\.asc$/, "", name); sub(/-[^-]+-[^-]+-[^-]+$/, "", name)
            if (wszystkie || name in want) print }' - CHECKSUMS.md5 > sumy.txt
    if [[ -f ../drzewo/CHECKSUMS.md5 ]]; then
        LC_ALL=C comm -12 <(LC_ALL=C sort sumy.txt) <(LC_ALL=C sort ../drzewo/CHECKSUMS.md5) | awk '{ print substr($2, 3) }' |
            while IFS= read -r p; do
                if [[ -f "../drzewo/${p}" ]]; then mkdir -p "${p%/*}"; cp --reflink=auto "../drzewo/${p}" "${p}"; fi
            done
    fi
    awk '{ print substr($2, 3) }' sumy.txt | while IFS= read -r p; do [[ -f "${p}" ]] || printf 'url = "%s/%s"\noutput = "%s"\n' "${url}" "${p}" "${p}"; done > pobierz.curl
    [[ ! -s pobierz.curl ]] || curl -fsS --create-dirs --parallel --parallel-max 4 --retry 3 -K pobierz.curl
    md5sum -c --quiet sumy.txt || die "pakiety niezgodne z listą"
    cd ..; mv "${cel}.nowe" "${cel}"
    echo "starsze drzewo z $(head -1 "${cel}/ChangeLog.txt"): ${VM_DIR}/${cel}"
}

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export QMP_SOCK="${VM_DIR}/qmp.sock"
cmd="${1:-}"
if [[ $# -gt 0 ]]; then shift; fi
case "${cmd}" in
    setup) setup ;;
    drzewo) tree ;;
    starsze) older "$@" ;;
    obraz) image ;;
    live)  start live "$@" ;;
    disk)  start disk "$@" ;;
    wpusc) let_in ;;
    ssh)   vm_ssh "$@" ;;
    wgraj) upload ;;
    shot)  python3 "${HERE}/ekran.py" "$(( 5900 + VNC_DISPLAY ))" zrzut "${1:?plik}" ;;
    ekran) python3 "${HERE}/ekran.py" "$(( 5900 + VNC_DISPLAY ))" "$@" ;;
    qmp)   python3 "${HERE}/qmp.py" "$@" ;;
    stan)  if is_running; then echo "działa"; else echo "nie działa"; exit 1; fi ;;
    stop)  stop ;;
    odetnij) cut_power ;;
    kopia) copy_running "$@" ;;
    z_obrazu) from_image "$@" ;;
    *)     sed -n '2,27p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
