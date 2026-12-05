#!/bin/sh
#
# Copyright (C) 2026 Steven Tiberius Queue <7queue@gmail.com>
# Co-developed with Gemini
# All rights reserved.
#
# Redistribution and use in source and binary forms, with or without
# modification, are permitted provided that the following conditions are met:
#
# 1. Redistributions of source code must retain the above copyright notice,
#    this list of conditions and the following disclaimer.
#
# 2. Redistributions in binary form must reproduce the above copyright
#    notice, this list of conditions and the following disclaimer in the
#    documentation and/or other materials provided with the distribution.
#
# THIS SOFTWARE IS PROVIDED ``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES,
# INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY
# AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
# AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY,
# OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
# SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
# INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
# CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
# ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
# POSSIBILITY OF SUCH DAMAGE.
#

STATE_DIR="/var/run/disasterrecovery"
PID_FILE="${STATE_DIR}/init.pid"
LOG_FILE="${STATE_DIR}/init.log"
STATUS_FILE="/var/db/disasterrecovery_init_status.json"
mkdir -p "${STATE_DIR}"
exec > "${LOG_FILE}" 2>&1

record_init_status() {
    printf '{"last_run":"%s","status":"%s","disk":"%s","swap":"%s","message":"%s"}\n' \
        "$(date '+%Y-%m-%d %H:%M:%S %Z')" "$1" "$2" "$3" "$4" > "${STATUS_FILE}.tmp"
    mv "${STATUS_FILE}.tmp" "${STATUS_FILE}"
}

if [ -f "${PID_FILE}" ]; then
    OLD_PID=$(cat "${PID_FILE}" 2>/dev/null)
    if [ -n "${OLD_PID}" ] && [ "${OLD_PID}" != "$$" ] && kill -0 "${OLD_PID}" 2>/dev/null; then
        echo "Initialization already running under PID ${OLD_PID}" >&2
        exit 1
    fi
fi
echo "$$" > "${PID_FILE}"
trap 'rm -f "${PID_FILE}"' EXIT

TARGET_DISK="$1"
SWAP_SIZE="${2:-none}"

record_init_status "running" "${TARGET_DISK:-none}" "$SWAP_SIZE" "Validating target disk ${TARGET_DISK}..."

if [ -z "$TARGET_DISK" ]; then
    record_init_status "error" "none" "$SWAP_SIZE" "No target disk specified"
    exit 1
fi

SYNC_PID_FILE="${STATE_DIR}/sync.pid"
if [ -f "$SYNC_PID_FILE" ] && kill -0 "$(cat "$SYNC_PID_FILE" 2>/dev/null)" 2>/dev/null; then
    record_init_status "error" "$TARGET_DISK" "$SWAP_SIZE" "Cannot initialize disk while a background ZFS clone is actively running."
    exit 1
fi

ROOT_DATASET=$(df -P / | awk 'NR==2 {print $1}')
BOOT_POOL="${ROOT_DATASET%%/*}"
[ -z "$BOOT_POOL" ] && BOOT_POOL=$(zpool list -H -o name | head -n 1)

BOOT_PART=$(zpool status -P "$BOOT_POOL" 2>/dev/null | awk '/\/dev\// {sub("/dev/", "", $1); print $1; exit}')
BOOT_DISK=$(echo "$BOOT_PART" | sed -E 's/(p[0-9]+|s[0-9]+[a-z]*)$//')

if [ "$TARGET_DISK" = "$BOOT_DISK" ]; then
    record_init_status "error" "$TARGET_DISK" "$SWAP_SIZE" "SAFETY ABORT: Target disk matches active boot disk"
    exit 1
fi

if [ ! -c "/dev/${TARGET_DISK}" ]; then
    record_init_status "error" "$TARGET_DISK" "$SWAP_SIZE" "Device /dev/${TARGET_DISK} does not exist"
    exit 1
fi

if [ "$BOOT_POOL" = "zroot_backup" ]; then
    NEW_POOL="zroot"
    ALT_ROOT="/mnt/zroot_restore"
    AUTOTRIM_OPT="on"
    LBL_BOOT="gptboot0"
    LBL_EFI="efiboot0"
    LBL_SWAP="swap0"
    LBL_ZFS="zfs0"
else
    NEW_POOL="zroot_backup"
    ALT_ROOT="/mnt/zroot_backup"
    AUTOTRIM_OPT="off"
    LBL_BOOT="gptbootbackup"
    LBL_EFI="efibackup"
    LBL_SWAP="swapbackup"
    LBL_ZFS="zfsbackup"
fi

record_init_status "running" "$TARGET_DISK" "$SWAP_SIZE" "Detaching existing mounts, swap, and pools on /dev/${TARGET_DISK}..."

umount -f /tmp/efi_backup_mnt >/dev/null 2>&1 || true
for MNT_DEV in $(mount | awk '{print $1}'); do
    case "$MNT_DEV" in
        /dev/${TARGET_DISK}p*|/dev/${TARGET_DISK}s*)
            umount -f "$MNT_DEV" >/dev/null 2>&1 || true
            ;;
    esac
done
for SWP in $(swapinfo -k 2>/dev/null | awk 'NR>1 {print $1}'); do
    case "$SWP" in
        /dev/${TARGET_DISK}p*|/dev/${TARGET_DISK}s*)
            swapoff "$SWP" >/dev/null 2>&1 || true
            ;;
    esac
done

for GPT_LBL in $(gpart show -l "$TARGET_DISK" 2>/dev/null | awk 'NR>1 && $4 != "-" && $4 != "" {print $4}'); do
    if geom label status 2>/dev/null | grep -Eq "^[[:space:]]*gpt/${GPT_LBL}[[:space:]]+.*[[:space:]]+${TARGET_DISK}(p[0-9]+|s[0-9]+)"; then
        umount -f "/dev/gpt/${GPT_LBL}" >/dev/null 2>&1 || true
        swapoff "/dev/gpt/${GPT_LBL}" >/dev/null 2>&1 || true
    fi
done

if [ "$NEW_POOL" != "$BOOT_POOL" ] && zpool list -H -o name 2>/dev/null | grep -qx "$NEW_POOL"; then
    for DS in $(zfs list -H -o name -r "$NEW_POOL" 2>/dev/null | sort -r); do
        zfs unmount -f "$DS" >/dev/null 2>&1 || true
    done
    zpool destroy -f "$NEW_POOL" >/dev/null 2>&1 || zpool export -f "$NEW_POOL" >/dev/null 2>&1 || true
fi

for ACTIVE_POOL in $(zpool list -H -o name 2>/dev/null); do
    [ "$ACTIVE_POOL" = "$BOOT_POOL" ] && continue
    if zpool status -P "$ACTIVE_POOL" 2>/dev/null | grep -Eq "(^|[[:space:]]|/dev/)${TARGET_DISK}(p[0-9]+|s[0-9]+|[[:space:]]|$)"; then
        for DS in $(zfs list -H -o name -r "$ACTIVE_POOL" 2>/dev/null | sort -r); do
            zfs unmount -f "$DS" >/dev/null 2>&1 || true
        done
        zpool destroy -f "$ACTIVE_POOL" >/dev/null 2>&1 || zpool export -f "$ACTIVE_POOL" >/dev/null 2>&1 || true
    fi
done

record_init_status "running" "$TARGET_DISK" "$SWAP_SIZE" "Creating GPT partitions and flashing BIOS + EFI bootloaders on /dev/${TARGET_DISK}..."

gpart destroy -F "$TARGET_DISK" >/dev/null 2>&1 || true
if ! gpart create -s gpt "$TARGET_DISK" >/dev/null 2>&1; then
    record_init_status "error" "$TARGET_DISK" "$SWAP_SIZE" "Failed to create GPT on ${TARGET_DISK}"
    exit 1
fi

gpart add -t freebsd-boot -l "$LBL_BOOT" -s 512k -a 4k "$TARGET_DISK" >/dev/null 2>&1
gpart bootcode -b /boot/pmbr -p /boot/gptzfsboot -i 1 "$TARGET_DISK" >/dev/null 2>&1

gpart add -t efi -l "$LBL_EFI" -s 260M -a 4k "$TARGET_DISK" >/dev/null 2>&1
newfs_msdos -F 32 -c 1 "/dev/${TARGET_DISK}p2" >/dev/null 2>&1
mkdir -p /tmp/efi_backup_mnt
if ! mount -t msdosfs "/dev/${TARGET_DISK}p2" /tmp/efi_backup_mnt >/dev/null 2>&1; then
    record_init_status "error" "$TARGET_DISK" "$SWAP_SIZE" "Failed to mount EFI partition ${TARGET_DISK}p2"
    exit 1
fi
mkdir -p /tmp/efi_backup_mnt/EFI/BOOT /tmp/efi_backup_mnt/EFI/freebsd
cp /boot/loader.efi /tmp/efi_backup_mnt/EFI/BOOT/BOOTX64.efi
cp /boot/loader.efi /tmp/efi_backup_mnt/EFI/freebsd/loader.efi
umount /tmp/efi_backup_mnt
rmdir /tmp/efi_backup_mnt

if [ "$SWAP_SIZE" = "2G" ] || [ "$SWAP_SIZE" = "4G" ]; then
    gpart add -t freebsd-swap -l "$LBL_SWAP" -s "$SWAP_SIZE" -a 4k "$TARGET_DISK" >/dev/null 2>&1
    gpart add -t freebsd-zfs -l "$LBL_ZFS" -a 4k "$TARGET_DISK" >/dev/null 2>&1
    ZFS_PART="${TARGET_DISK}p4"
else
    gpart add -t freebsd-zfs -l "$LBL_ZFS" -a 4k "$TARGET_DISK" >/dev/null 2>&1
    ZFS_PART="${TARGET_DISK}p3"
fi

record_init_status "running" "$TARGET_DISK" "$SWAP_SIZE" "Creating ZFS pool ${NEW_POOL} on /dev/${ZFS_PART}..."

if [ "$NEW_POOL" = "zroot_backup" ]; then
    ORIG_TRIM=$(sysctl -n vfs.zfs.vdev.trim_on_init 2>/dev/null || echo 1)
    sysctl vfs.zfs.vdev.trim_on_init=0 >/dev/null 2>&1 || true
fi

if ! zpool create -f -o ashift=12 -o altroot="$ALT_ROOT" -o autotrim="$AUTOTRIM_OPT" \
    -O compression=lz4 -O atime=off -O mountpoint=none \
    "$NEW_POOL" "/dev/${ZFS_PART}" >/dev/null 2>&1; then
    [ "$NEW_POOL" = "zroot_backup" ] && sysctl "vfs.zfs.vdev.trim_on_init=${ORIG_TRIM}" >/dev/null 2>&1 || true
    record_init_status "error" "$TARGET_DISK" "$SWAP_SIZE" "Failed to create ${NEW_POOL} on ${ZFS_PART}"
    exit 1
fi

[ "$NEW_POOL" = "zroot_backup" ] && sysctl "vfs.zfs.vdev.trim_on_init=${ORIG_TRIM}" >/dev/null 2>&1 || true

if ! zpool export "$NEW_POOL" >/dev/null 2>&1; then
    MSG="Created ${NEW_POOL} on ${ZFS_PART}, but failed to export cleanly"
    logger -t disasterrecovery "$MSG"
    record_init_status "error" "$TARGET_DISK" "$SWAP_SIZE" "$MSG"
    exit 1
fi

MSG="Initialized ${TARGET_DISK} with BIOS+EFI bootcode, swap=${SWAP_SIZE:-none}, and pool=${NEW_POOL} on ${ZFS_PART}"
logger -t disasterrecovery "$MSG"
record_init_status "ok" "$TARGET_DISK" "${SWAP_SIZE:-none}" "$MSG"
