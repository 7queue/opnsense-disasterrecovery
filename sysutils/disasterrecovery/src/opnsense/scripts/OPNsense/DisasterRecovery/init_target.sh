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

TARGET_DISK="$1"
SWAP_SIZE="$2"

if [ -z "$TARGET_DISK" ]; then
    printf '{"status":"error","message":"No target disk specified"}\n'
    exit 1
fi

BOOT_POOL=$(zpool list -H -o name | head -n 1)
BOOT_PART=$(zpool status -P "$BOOT_POOL" 2>/dev/null | awk '/\/dev\// {sub("/dev/", "", $1); print $1; exit}')
BOOT_DISK=$(echo "$BOOT_PART" | sed -E 's/(p[0-9]+|s[0-9]+[a-z]*)$//')

if [ "$TARGET_DISK" = "$BOOT_DISK" ]; then
    printf '{"status":"error","message":"SAFETY ABORT: Target disk matches active boot disk"}\n'
    exit 1
fi

if [ ! -c "/dev/${TARGET_DISK}" ]; then
    printf '{"status":"error","message":"Device /dev/%s does not exist"}\n' "$TARGET_DISK"
    exit 1
fi

# Determine target pool name: if booted from zroot_backup, provision replacement as 'zroot'
if [ "$BOOT_POOL" = "zroot_backup" ]; then
    NEW_POOL="zroot"
    ALT_ROOT="/mnt/zroot_restore"
else
    NEW_POOL="zroot_backup"
    ALT_ROOT="/mnt/zroot_backup"
fi

# Clean up any stale EFI mount or exported target pool
umount -f /tmp/efi_backup_mnt >/dev/null 2>&1 || true
if zpool list -H -o name 2>/dev/null | grep -qx "$NEW_POOL"; then
    zpool export -f "$NEW_POOL" >/dev/null 2>&1 || true
fi

# Clear any leftover ZFS labels on existing partitions before destroying GPT
for PART in /dev/${TARGET_DISK}p*; do
    [ -c "$PART" ] && zpool labelclear -f "$PART" >/dev/null 2>&1 || true
done

# Wipe existing partition table and create fresh GPT
gpart destroy -F "$TARGET_DISK" >/dev/null 2>&1 || true
if ! gpart create -s gpt "$TARGET_DISK" >/dev/null 2>&1; then
    printf '{"status":"error","message":"Failed to create GPT on %s"}\n' "$TARGET_DISK"
    exit 1
fi

# Partition 1: 512K Legacy BIOS ZFS Boot Partition
gpart add -t freebsd-boot -l gptbootbackup -s 512k -a 4k "$TARGET_DISK" >/dev/null 2>&1
gpart bootcode -b /boot/pmbr -p /boot/gptzfsboot -i 1 "$TARGET_DISK" >/dev/null 2>&1

# Partition 2: 260M EFI System Partition
gpart add -t efi -l efibackup -s 260M -a 4k "$TARGET_DISK" >/dev/null 2>&1
newfs_msdos -F 32 -c 1 "/dev/${TARGET_DISK}p2" >/dev/null 2>&1
mkdir -p /tmp/efi_backup_mnt
if ! mount -t msdosfs "/dev/${TARGET_DISK}p2" /tmp/efi_backup_mnt >/dev/null 2>&1; then
    printf '{"status":"error","message":"Failed to mount EFI partition %sp2"}\n' "$TARGET_DISK"
    exit 1
fi
mkdir -p /tmp/efi_backup_mnt/EFI/BOOT /tmp/efi_backup_mnt/EFI/freebsd
cp /boot/loader.efi /tmp/efi_backup_mnt/EFI/BOOT/BOOTX64.efi
cp /boot/loader.efi /tmp/efi_backup_mnt/EFI/freebsd/loader.efi
umount /tmp/efi_backup_mnt
rmdir /tmp/efi_backup_mnt

# Optional Partition 3: Swap (2G or 4G) + Final ZFS Partition
if [ "$SWAP_SIZE" = "2G" ] || [ "$SWAP_SIZE" = "4G" ]; then
    gpart add -t freebsd-swap -l swapbackup -s "$SWAP_SIZE" -a 4k "$TARGET_DISK" >/dev/null 2>&1
    gpart add -t freebsd-zfs -l zfsbackup -a 4k "$TARGET_DISK" >/dev/null 2>&1
    ZFS_PART="${TARGET_DISK}p4"
else
    gpart add -t freebsd-zfs -l zfsbackup -a 4k "$TARGET_DISK" >/dev/null 2>&1
    ZFS_PART="${TARGET_DISK}p3"
fi

if ! zpool create -f -o ashift=12 -o altroot="$ALT_ROOT" \
    -O compression=lz4 -O atime=off -O mountpoint=none \
    "$NEW_POOL" "/dev/${ZFS_PART}" >/dev/null 2>&1; then
    printf '{"status":"error","message":"Failed to create %s on %s"}\n' "$NEW_POOL" "$ZFS_PART"
    exit 1
fi

zpool export "$NEW_POOL" >/dev/null 2>&1

printf '{"status":"ok","message":"Initialized %s with BIOS+EFI bootcode, swap=%s, and pool=%s on %s"}\n' \
    "$TARGET_DISK" "${SWAP_SIZE:-none}" "$NEW_POOL" "$ZFS_PART"
