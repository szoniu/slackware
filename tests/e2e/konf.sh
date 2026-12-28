#!/usr/bin/env bash
# tests/e2e/konf.sh [ZMIENNA=wartość...] — konfiguracja instalacji testowej na stdout
# Hasła są jawne celowo: istnieją tylko w maszynie testowej.
set -euo pipefail
hash_of() { openssl passwd -6 -stdin <<< "$1"; }
cat <<K
TARGET_DISK='/dev/vda'
PARTITION_SCHEME='auto'
FILESYSTEM='btrfs'
BTRFS_SUBVOLUMES='@:/:@home:/home:@var-log:/var/log:@snapshots:/.snapshots'
ENABLE_SNAPSHOTS='no'
LUKS_ENABLED='no'
SWAP_TYPE='zram'
HOSTNAME='proba'
TIMEZONE='Europe/Warsaw'
LOCALE='pl_PL.UTF-8'
KEYMAP='pl'
PACKAGE_SET='minimal'
MIRROR_URL='https://10.0.2.2:8443/dobre'
USERNAME='jan'
USER_FULLNAME='Jan Próbny'
ROOT_PASSWORD_HASH='$(hash_of "root-haslo-1")'
USER_PASSWORD_HASH='$(hash_of "jan-haslo-1")'
K
for kv in "$@"; do printf "%s='%s'\n" "${kv%%=*}" "${kv#*=}"; done
