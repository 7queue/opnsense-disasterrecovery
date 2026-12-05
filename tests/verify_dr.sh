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
# Verification test runner for os-disasterrecovery
# Usage: sudo sh tests/verify_dr.sh <target_disk>   (e.g., da0 or nda0)
#

TARGET_DISK="$1"
PASS_CNT=0
FAIL_CNT=0
WARN_CNT=0
IMPORTED_TEMP=0

pass() { printf '[PASS] %s\n' "$1"; PASS_CNT=$((PASS_CNT + 1)); }
fail() { printf '[FAIL] %s\n' "$1"; FAIL_CNT=$((FAIL_CNT + 1)); }
warn() { printf '[WARN] %s\n' "$1"; WARN_CNT=$((WARN_CNT + 1)); }

if [ "$(id -u)" -ne 0 ]; then
    echo "Error: Run as root (sudo sh tests/verify_dr.sh <target_disk>)" >&2
    exit 1
fi

if [ -z "$TARGET_DISK" ] || [ ! -c "/dev/${TARGET_DISK}" ]; then
    echo "Usage: sudo sh tests/verify_dr.sh <target_disk>  (e.g., da0 or nda0)" >&2
    exit 1
fi

ROOT_DATASET=$(df -P / | awk 'NR==2 {print $1}')
BOOT_POOL="${ROOT_DATASET%%/*}"

if [ "$BOOT_POOL" = "zroot_backup" ]; then
    MODE="FAILOVER_RESTORE"
    TARGET_POOL="zroot"
    EXP_AUTOTRIM="on"
    EXP_BOOT_LBL="gptboot0"
    EXP_EFI_LBL="efiboot0"
    EXP_SWAP_LBL="swap0"
    EXP_ZFS_LBL="zfs0"
else
    MODE="NORMAL_BACKUP"
    TARGET_POOL="zroot_backup"
    EXP_AUTOTRIM="off"
    EXP_BOOT_LBL="gptbootbackup"
    EXP_EFI_LBL="efibackup"
    EXP_SWAP_LBL="swapbackup"
    EXP_ZFS_LBL="zfsbackup"
fi

cleanup() {
    umount /tmp/bootfs_dr_verify >/dev/null 2>&1 || true
    rmdir /tmp/bootfs_dr_verify >/dev/null 2>&1 || true
    umount /tmp/efi_dr_verify >/dev/null 2>&1 || true
    rmdir /tmp/efi_dr_verify >/dev/null 2>&1 || true
    if [ "$IMPORTED_TEMP" -eq 1 ]; then
        zpool export "$TARGET_POOL" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT

printf '=== os-disasterrecovery Verification (%s) ===\n' "$MODE"
printf 'Active Boot Pool : %s\n' "$BOOT_POOL"
printf 'Target Disk/Pool : /dev/%s -> %s\n\n' "$TARGET_DISK" "$TARGET_POOL"

# 1. Verify kernel trim_on_init is restored to 1 (when OID exists on this OpenZFS version)
if sysctl vfs.zfs.vdev.trim_on_init >/dev/null 2>&1; then
    TRIM_INIT=$(sysctl -n vfs.zfs.vdev.trim_on_init 2>/dev/null)
    if [ "$TRIM_INIT" = "1" ]; then
        pass "sysctl vfs.zfs.vdev.trim_on_init is 1"
    else
        fail "sysctl vfs.zfs.vdev.trim_on_init is '${TRIM_INIT}' (expected 1)"
    fi
else
    pass "sysctl vfs.zfs.vdev.trim_on_init not present on this OpenZFS kernel (clean)"
fi

# 2. Verify GPT labels on target disk
GPART_OUT=$(gpart show -l "$TARGET_DISK" 2>/dev/null)
for LBL in "$EXP_BOOT_LBL" "$EXP_EFI_LBL" "$EXP_ZFS_LBL"; do
    if echo "$GPART_OUT" | grep -qw "$LBL"; then
        pass "GPT label '${LBL}' present on ${TARGET_DISK}"
    else
        fail "GPT label '${LBL}' missing on ${TARGET_DISK}"
    fi
done

# 3. Verify EFI partition files (BOOTX64.efi and loader.efi)
mkdir -p /tmp/efi_dr_verify
if mount -t msdosfs "/dev/${TARGET_DISK}p2" /tmp/efi_dr_verify >/dev/null 2>&1; then
    if [ -s /tmp/efi_dr_verify/EFI/BOOT/BOOTX64.efi ] && [ -s /tmp/efi_dr_verify/EFI/freebsd/loader.efi ]; then
        pass "EFI bootloaders present on /dev/${TARGET_DISK}p2"
    else
        fail "EFI bootloaders missing inside /dev/${TARGET_DISK}p2"
    fi
    umount /tmp/efi_dr_verify >/dev/null 2>&1 || true
else
    fail "Could not mount EFI partition /dev/${TARGET_DISK}p2"
fi
rmdir /tmp/efi_dr_verify >/dev/null 2>&1 || true
# 4. Verify target pool is cleanly exported at rest, then import read-only for inspection
if zpool list -H -o name 2>/dev/null | grep -qx "$TARGET_POOL"; then
    warn "Target pool '${TARGET_POOL}' is currently imported (expected exported at rest)"
else
    pass "Target pool '${TARGET_POOL}' is cleanly exported at rest"
    if zpool import -N -o readonly=on "$TARGET_POOL" >/dev/null 2>&1; then
        IMPORTED_TEMP=1
        pass "Target pool '${TARGET_POOL}' imported cleanly (read-only)"
    else
        fail "Failed to import target pool '${TARGET_POOL}'"
    fi
fi

# 5. Inspect target pool properties and target bootfs config files
if zpool list -H -o name 2>/dev/null | grep -qx "$TARGET_POOL"; then
    TGT_HEALTH=$(zpool get -H -o value health "$TARGET_POOL" 2>/dev/null)
    TGT_TRIM=$(zpool get -H -o value autotrim "$TARGET_POOL" 2>/dev/null)
    TGT_BOOTFS=$(zpool get -H -o value bootfs "$TARGET_POOL" 2>/dev/null)

    [ "$TGT_HEALTH" = "ONLINE" ] \
        && pass "${TARGET_POOL} health is ONLINE" \
        || fail "${TARGET_POOL} health is ${TGT_HEALTH}"

    [ "$TGT_TRIM" = "$EXP_AUTOTRIM" ] \
        && pass "${TARGET_POOL} autotrim=${TGT_TRIM} (expected ${EXP_AUTOTRIM})" \
        || fail "${TARGET_POOL} autotrim=${TGT_TRIM} (expected ${EXP_AUTOTRIM})"

    case "$TGT_BOOTFS" in
        "${TARGET_POOL}/ROOT/"*)
            pass "${TARGET_POOL} bootfs=${TGT_BOOTFS}"
            mkdir -p /tmp/bootfs_dr_verify
            if mount -t zfs -o ro "$TGT_BOOTFS" /tmp/bootfs_dr_verify >/dev/null 2>&1; then
                if grep -Eq "^/dev/gpt/${EXP_EFI_LBL}[[:space:]]+/boot/efi[[:space:]]+msdosfs[[:space:]]+rw,nofail" /tmp/bootfs_dr_verify/etc/fstab 2>/dev/null && \
                   grep -Eq "^/dev/gpt/${EXP_SWAP_LBL}[[:space:]]+none[[:space:]]+swap[[:space:]]+sw,nofail" /tmp/bootfs_dr_verify/etc/fstab 2>/dev/null; then
                    pass "${TGT_BOOTFS}/etc/fstab has expected GPT labels (${EXP_EFI_LBL}, ${EXP_SWAP_LBL})"
                else
                    fail "${TGT_BOOTFS}/etc/fstab missing expected GPT labels (${EXP_EFI_LBL}, ${EXP_SWAP_LBL})"
                fi

                if grep -Fxq "vfs.root.mountfrom=\"zfs:${TGT_BOOTFS}\"" /tmp/bootfs_dr_verify/boot/loader.conf.local 2>/dev/null; then
                    pass "${TGT_BOOTFS}/boot/loader.conf.local sets vfs.root.mountfrom=\"zfs:${TGT_BOOTFS}\""
                else
                    fail "${TGT_BOOTFS}/boot/loader.conf.local missing vfs.root.mountfrom=\"zfs:${TGT_BOOTFS}\""
                fi

                if [ ! -e /tmp/bootfs_dr_verify/boot/zfs/zpool.cache ]; then
                    pass "Stale /boot/zfs/zpool.cache removed from ${TGT_BOOTFS}"
                else
                    fail "Stale /boot/zfs/zpool.cache still present in ${TGT_BOOTFS}"
                fi
                umount /tmp/bootfs_dr_verify >/dev/null 2>&1 || true
            else
                fail "Could not mount ${TGT_BOOTFS} read-only to verify boot files"
            fi
            rmdir /tmp/bootfs_dr_verify >/dev/null 2>&1 || true
            ;;
        *)
            fail "${TARGET_POOL} bootfs invalid (${TGT_BOOTFS})"
            ;;
    esac
    TGT_SNAP_CNT=$(zfs list -H -t snapshot -d 1 -o name "$TARGET_POOL" 2>/dev/null | grep -c '@dr_')
    if [ "$TGT_SNAP_CNT" -ge 1 ] && [ "$TGT_SNAP_CNT" -le 3 ]; then
        pass "${TARGET_POOL} has ${TGT_SNAP_CNT} @dr_ snapshot(s) (1..3)"
    elif [ "$TGT_SNAP_CNT" -gt 3 ]; then
        fail "${TARGET_POOL} has ${TGT_SNAP_CNT} @dr_ snapshots (expected <= 3)"
    else
        warn "${TARGET_POOL} has 0 @dr_ snapshots (normal if initialized but not yet cloned)"
    fi
fi

# 6. Check source pool snapshot pruning (max 3 @dr_ generations)
SRC_SNAP_CNT=$(zfs list -H -t snapshot -d 1 -o name "$BOOT_POOL" 2>/dev/null | grep -c '@dr_')
if [ "$SRC_SNAP_CNT" -le 3 ]; then
    pass "Source pool '${BOOT_POOL}' has ${SRC_SNAP_CNT} @dr_ snapshot(s) (<= 3)"
else
    fail "Source pool '${BOOT_POOL}' has ${SRC_SNAP_CNT} @dr_ snapshots (expected <= 3)"
fi

printf '\n=== Summary: %d PASS, %d FAIL, %d WARN ===\n' "$PASS_CNT" "$FAIL_CNT" "$WARN_CNT"
[ "$FAIL_CNT" -eq 0 ]
