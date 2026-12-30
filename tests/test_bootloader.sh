#!/usr/bin/env bash
# tests/test_bootloader.sh — wpis EFI ma wskazywać partycję, na której naprawdę jest GRUB
#
# Wyjście efibootmgr przepisane z maszyny testowej 28.12.2026.
source "$(dirname "${BASH_SOURCE[0]}")/helpers.sh"
load_libs
DRY_RUN=0
ATRAPY="${T:?}/atrapy"; mkdir -p "${ATRAPY}"; PATH="${ATRAPY}:${PATH}"
NOWA=1bd9dd90-2901-4c40-b5f1-6b0f27f47fcd STARA=dc67c298-d67d-4013-8f55-0797f123a0e8
ESP_PARTITION=/dev/vda1
export T NOWA
printf '#!/bin/sh\necho "$BLKID_GUID"\n' > "${ATRAPY}/blkid"
cat > "${ATRAPY}/efibootmgr" <<'E'
#!/usr/bin/env bash
if [[ "$1" == --create ]]; then
    echo "$*" >> "${T}/efi.log"; [[ "${EFI_ODMOWA:-0}" == 0 ]] || exit 1
    printf 'Boot0005* Slackware\tHD(1,GPT,%s,0x800,0x100000)/File(\\EFI\\Slackware\\grubx64.efi)\n' "${NOWA}" >> "${T}/wpisy"
fi
echo "BootOrder: 0002,0000"; cat "${T}/wpisy"
E
chmod +x "${ATRAPY}"/*
_wpis() { printf 'Boot0002* %s\tHD(1,GPT,%s,0x800,0x100000)/File(\\EFI\\%s\\grubx64.efi)\n' "$1" "$2" "$1"; }
# _efi <wpisy> — co zrobił instalator i co zostało w podsumowaniu
_efi() {
    printf 'Boot0000* BootManagerMenuApp\tFvVol(7cb8)/FvFile(eec2)\n%s\n' "$1" > "${T}/wpisy"; : > "${T}/efi.log"; : > "${SKIPPED_LOG}"
    ( export BLKID_GUID="${GUID-${NOWA}}"; _ensure_efi_entry ) >/dev/null 2>&1 || echo "kod $?"
    echo "$(wc -l < "${T}/efi.log") $(cut -f2 "${SKIPPED_LOG}")"
}

echo "=== Wpis EFI ==="
export SYS_ROOT="${T}/sys"; ZAPAS="${SYS_ROOT}/boot/efi/EFI/BOOT/BOOTX64.EFI"; mkdir -p "${ZAPAS%/*}"; echo grub > "${ZAPAS}"
assert_eq "wpis na naszą partycję: nic do zrobienia" "0 " "$(_efi "$(_wpis Slackware "${NOWA}")")"
assert_eq "GUID wielkimi literami to ten sam" "0 " "$(_efi "$(_wpis Slackware "${NOWA^^}")")"
assert_eq "po poprzedniej instalacji został wpis na skasowaną partycję: dodaje własny" "1 " "$(_efi "$(_wpis Slackware "${STARA}")")"
assert_eq "…na właściwy dysk i partycję" "--create --disk /dev/vda --part 1 --label Slackware --loader \\EFI\\Slackware\\grubx64.efi" "$(cat "${T}/efi.log")"
assert_contains "…a stary zostawia, bo może to być Slackware z innego dysku" "${STARA}" "$(cat "${T}/wpisy")"
assert_eq "wpis nieaktywny firmware pomija: dodaje własny" "1 " "$(_efi "$(_wpis Slackware "${NOWA}" | sed 's/^Boot0002\*/Boot0002 /')")"
assert_eq "brak wpisu: dodaje" "1 " "$(_efi "")"
assert_eq "inny system na tej samej partycji to nie nasz wpis" "1 " "$(_efi "$(_wpis Inny "${NOWA}")")"
( ESP_PARTITION=/dev/nvme0n1p1; _efi "" >/dev/null )
assert_contains "NVMe: dysk i numer" "--disk /dev/nvme0n1 --part 1 " "$(cat "${T}/efi.log")"
assert_contains "nie da się ustalić partycji: ślad w podsumowaniu, bez sukcesu" "0 The firmware has no boot entry" "$(GUID="" _efi "$(_wpis Slackware "${STARA}")")"
assert_contains "firmware odmawia, ale GRUB jest też w EFI/BOOT: dalej, ze śladem" "1 The firmware has no boot entry" "$(EFI_ODMOWA=1; export EFI_ODMOWA; _efi "")"
rm "${ZAPAS}"
assert_eq "…a bez niego: stop" "kod 1" "$(EFI_ODMOWA=1; export EFI_ODMOWA; _efi "" | head -1)"

finish
