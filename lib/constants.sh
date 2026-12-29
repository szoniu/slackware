#!/usr/bin/env bash
# constants.sh — Global constants for the Slackware installer
source "${LIB_DIR}/protection.sh"

readonly INSTALLER_VERSION="0.1.0"
readonly INSTALLER_NAME="Slackware TUI Installer"

# Paths (use defaults, allow override from environment)
: "${MOUNTPOINT:=/mnt/slackware}"
# The installer's own directory on the target disk: a copy of itself, the config
# with password hashes, checkpoints. Root only, and not under /tmp: --resume
# believes what it finds here, so an ordinary user of an installed system must
# not be able to put it there.
: "${TARGET_STATE_DIR:=/var/lib/slackware-installer}"
: "${CHROOT_INSTALLER_DIR:=${TARGET_STATE_DIR}/run}"
: "${LOG_FILE:=/tmp/slackware-installer.log}"
: "${SKIPPED_LOG:=/tmp/slackware-installer-skipped.log}"
# device-mapper name for the LUKS container (/dev/mapper/<name>)
: "${LUKS_NAME:=cryptroot}"
# Random key in the second slot of the container: it spares the second question
# for the passphrase. A path on the installed system; the key is created right
# there, on the encrypted root, and never exists anywhere else.
: "${LUKS_KEYFILE_TARGET:=/boot/luks-keyfile}"
# How the container is made. GRUB has to open it, so the default is the first of
# these that started a powered-off machine (docs/luks.md).
readonly -a LUKS_VARIANTS=(luks2-argon2id luks2-pbkdf2 luks1)
readonly LUKS_VARIANT_DEFAULT="luks2-argon2id"
# CHECKPOINT_DIR is where THIS process keeps its checkpoints; the SUFFIX is
# their place on the target disk, relative to its root. Inside the chroot the
# two are the same path — install.sh sets that explicitly, because the outer
# process exports its own CHECKPOINT_DIR and the chroot would inherit it.
: "${CHECKPOINT_DIR_SUFFIX:=${TARGET_STATE_DIR}/checkpoints}"
: "${CHECKPOINT_DIR:=/tmp/slackware-installer-checkpoints}"
: "${CONFIG_FILE:=/tmp/slackware-installer.conf}"

# bash sets HOSTNAME by itself (to the live medium's name), so "is it empty?"
# was never true: the name on the installed disk was not read on --resume, and a
# config without one passed validation. From here on it is an ordinary
# configuration variable.
unset HOSTNAME

# Package server: ${MIRROR_URL}/${SLACKWARE_TREE}/ holds CHECKSUMS.md5
readonly DEFAULT_MIRROR="https://mirrors.slackware.com/slackware"
readonly SLACKWARE_TREE="slackware64-current"
# The key every package and CHECKSUMS.md5 is signed with (data/slackware-key.asc,
# also https://www.slackware.com/gpg-key). A different key in that file is refused.
readonly SLACKWARE_KEY_FPR="EC5649DA401E22ABFA6736EF6A4463C040102233"

# Default btrfs layout (name:mountpoint pairs) — the filesystem screen offers it
# and config_load falls back to it when a btrfs config never set one.
# /var is deliberately not here: the package database lives in
# /var/lib/pkgtools and has to be rolled back together with the system.
readonly BTRFS_DEFAULT_SUBVOLUMES="@:/:@home:/home:@var-log:/var/log:@snapshots:/.snapshots"

# A swap file gets a subvolume of its own: btrfs refuses a snapshot of one that
# holds an active swap file, and a rollback would exchange @ under it.
readonly BTRFS_SWAP_SUBVOLUME="@swap:/swap"

# Packages this installer builds end in this tag, and slackpkg leaves them alone:
# "clean-system" removes everything the distribution does not have.
readonly PKG_TAG="_sinst"

# Partition sizes (MiB)
readonly ESP_SIZE_MIB=512
readonly SWAP_DEFAULT_SIZE_MIB=4096
# The full package set takes 25 GB unpacked and Slackware-HOWTO asks for almost
# 30 GB. 40 GB (decimal, as disks are sold) is this installer's own threshold.
readonly MIN_DISK_BYTES=40000000000
# What the root partition itself needs, without swap. The downloaded packages
# (5.3 GiB) stay next to the unpacked ones until the end. ext4 and xfs: 25.7 GiB of
# files plus the filesystem's own share. btrfs: 13 GiB, compressed. Measured
# 29.12.2026, each rounded up by a few GiB.
readonly MIN_ROOT_MIB=$(( 35 * 1024 ))
readonly MIN_ROOT_MIB_BTRFS=$(( 22 * 1024 ))

# GPT partition type GUIDs (for sfdisk)
readonly GPT_TYPE_EFI="C12A7328-F81F-11D2-BA4B-00A0C93EC93B"
readonly GPT_TYPE_LINUX="0FC63DAF-8483-4772-8E79-3D69D8477DE4"
readonly GPT_TYPE_SWAP="0657FD6D-A4AB-43C4-84E5-0933C84B4F4F"

# Timeouts
readonly COUNTDOWN_DEFAULT=10

# Gum (bundled TUI backend)
: "${GUM_VERSION:=0.17.0}"

# Exit codes for TUI screens
readonly TUI_NEXT=0
readonly TUI_BACK=1
readonly TUI_ABORT=2

# Checkpoint names
readonly -a CHECKPOINTS=(
    "preflight"
    "disks"
    "pkg_index"
    "pkg_download"
    "pkg_verify"
    "pkg_install"
    "chroot"
    # Inner chroot checkpoints:
    "system_config"
    "users"
    "fstab"
    "initrd"
    "bootloader"
    "swap"
    "services"
    "desktop"
    "desktop_build"
    "snapshots"
    "finalize"
)

# Steps that belong to a feature, as "function:stage:feature". Two uses:
#   - run_step leaves out a step whose feature is not selected (feature_wanted);
#   - the gate in install.sh refuses to touch a disk while a SELECTED feature has
#     no code yet. The stage is the one of docs/plan.md that brings it: a
#     half-written installer must not wipe a disk it cannot fill.
# A stage that adds a function changes nothing here: the gate looks at what is
# defined, not at this list alone.
readonly -a PLANNED_FUNCTIONS=(
    "resume_open_luks:2:luks"
    "snapshots_setup:3:snapshots"
    "desktop_install:4:desktop"
    "mango_build:5:mango"
    "niri_build:6:niri"
)

# What screen_user_config collects and a preset may lack. Read by
# validate_config (required) and by the preset skip in run_wizard (which
# stops at the password screen when any of these is empty) — one list, so the
# skip cannot jump past something the summary then rejects.
readonly -a ACCOUNT_VARS=(USERNAME ROOT_PASSWORD_HASH USER_PASSWORD_HASH)

# Supplementary groups of the first user (all exist in Slackware's /etc/group)
readonly DEFAULT_USER_GROUPS="wheel,audio,video,cdrom,floppy,plugdev,power,netdev,lp,scanner,input"

# Accounts Slackware's /etc/passwd already has. A user named like one of them
# would get a password on a system account: no home, no shell, no sudo.
readonly SYSTEM_ACCOUNTS=" root bin daemon adm lp sync shutdown halt mail news uucp operator games ftp smmsp mysql rpc sshd gdm ntp icecc oprofile usbmux named nslcd sddm pulse dhcpcd apache messagebus haldaemon polkitd pop postfix dovecot dovenull proftpd nobody avahi nut pcscd colord nm-openvpn ldap openvpn vmail overflowuid "

# Configuration variable names (for save/load)
readonly -a CONFIG_VARS=(
    TARGET_DISK
    # Only "auto" (the whole disk) is implemented. The variable stays so that a
    # preset from another installer of this family asking for dual-boot is
    # REJECTED, instead of being dropped as unknown and wiping the whole disk.
    PARTITION_SCHEME
    FILESYSTEM
    BTRFS_SUBVOLUMES
    ENABLE_SNAPSHOTS
    SWAP_TYPE
    SWAP_SIZE_MIB
    HOSTNAME
    MIRROR_URL
    TIMEZONE
    LOCALE
    KEYMAP
    PACKAGE_SET
    ENABLE_MANGO
    ENABLE_NIRI
    GPU_VENDOR
    GPU_DEVICE_ID
    GPU_DEVICE_NAME
    HYBRID_GPU
    IGPU_VENDOR
    IGPU_DEVICE_NAME
    DGPU_VENDOR
    DGPU_DEVICE_NAME
    ROOT_PASSWORD_HASH
    USERNAME
    USER_PASSWORD_HASH
    USER_FULLNAME
    USER_GROUPS
    ESP_PARTITION
    ROOT_PARTITION
    SWAP_PARTITION
    WINDOWS_DETECTED
    LINUX_DETECTED
    DETECTED_OSES_SERIALIZED
    BLUETOOTH_DETECTED
    FINGERPRINT_DETECTED
    THUNDERBOLT_DETECTED
    SENSORS_DETECTED
    WEBCAM_DETECTED
    LUKS_ENABLED
    LUKS_VARIANT
    LUKS_NAME
    LUKS_PARTITION
    LUKS_ALLOW_DISCARDS
)
