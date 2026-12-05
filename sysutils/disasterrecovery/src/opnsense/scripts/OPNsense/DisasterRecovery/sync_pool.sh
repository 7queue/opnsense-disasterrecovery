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
PID_FILE="${STATE_DIR}/sync.pid"
LOG_FILE="${STATE_DIR}/sync.log"
mkdir -p "${STATE_DIR}"
exec > "${LOG_FILE}" 2>&1

if [ -f "${PID_FILE}" ]; then
    OLD_PID=$(cat "${PID_FILE}" 2>/dev/null)
    if [ -n "${OLD_PID}" ] && [ "${OLD_PID}" != "$$" ] && kill -0 "${OLD_PID}" 2>/dev/null; then
        echo "Sync already running under PID ${OLD_PID}" >&2
        exit 1
    fi
fi
echo "$$" > "${PID_FILE}"

ROOT_DATASET=$(df -P / | awk 'NR==2 {print $1}')
SOURCE_POOL="${ROOT_DATASET%%/*}"
[ -z "$SOURCE_POOL" ] && SOURCE_POOL=$(zpool list -H -o name | head -n 1)

SNAP_TAG="dr_$(date +%Y%m%d_%H%M%S)"
STATUS_FILE="/var/db/disasterrecovery_status.json"

if [ "$SOURCE_POOL" = "zroot_backup" ]; then
    TARGET_POOL="zroot"
    ALT_ROOT="/mnt/zroot_restore"
else
    TARGET_POOL="zroot_backup"
    ALT_ROOT="/mnt/zroot_backup"
fi

record_status() {
    printf '{"last_run":"%s","status":"%s","mode":"%s","snapshot":"%s","message":"%s"}\n' \
        "$(date '+%Y-%m-%d %H:%M:%S %Z')" "$1" "$2" "$3" "$4" > "${STATUS_FILE}.tmp"
    mv "${STATUS_FILE}.tmp" "${STATUS_FILE}"
}

cleanup_pid() {
    rm -f "${PID_FILE}"
}
trap cleanup_pid EXIT

# Mark job as running immediately so CLI/GUI pollers see active state
record_status "running" "starting" "$SNAP_TAG" "Preparing ZFS pools and snapshot ${SNAP_TAG}..."

# 1. Pre-flight health check on active source pool
SRC_HEALTH=$(zpool list -H -o health "$SOURCE_POOL")
if [ "$SRC_HEALTH" != "ONLINE" ]; then
    MSG="PRE-FLIGHT ABORT: Source pool ${SOURCE_POOL} health is ${SRC_HEALTH}"
    logger -t disasterrecovery "$MSG"
    record_status "error" "aborted" "none" "$MSG"
    exit 1
fi

# 2. Ensure target pool is imported WITH altroot set and cachefile=none
if zpool list -H -o name 2>/dev/null | grep -qx "$TARGET_POOL"; then
    CUR_ALTROOT=$(zpool get -H -o value altroot "$TARGET_POOL" 2>/dev/null)
    if [ "$CUR_ALTROOT" != "$ALT_ROOT" ]; then
        for DS in $(zfs list -H -o name -r "$TARGET_POOL" 2>/dev/null | sort -r); do
            zfs unmount -f "$DS" >/dev/null 2>&1 || true
        done
        zpool export -f "$TARGET_POOL" >/dev/null 2>&1 || true
    fi
fi

if ! zpool list -H -o name 2>/dev/null | grep -qx "$TARGET_POOL"; then
    if ! zpool import -f -o cachefile=none -o altroot="$ALT_ROOT" "$TARGET_POOL" >/dev/null 2>&1; then
        MSG="Target pool ${TARGET_POOL} not found. Initialize a target drive first."
        record_status "error" "aborted" "none" "$MSG"
        exit 1
    fi
fi

# 3. Pre-flight health check on target pool
TGT_HEALTH=$(zpool list -H -o health "$TARGET_POOL")
if [ "$TGT_HEALTH" != "ONLINE" ]; then
    MSG="PRE-FLIGHT ABORT: Target pool ${TARGET_POOL} health is ${TGT_HEALTH}"
    zpool set cachefile=none "$TARGET_POOL" >/dev/null 2>&1 || true
    zpool export "$TARGET_POOL" >/dev/null 2>&1 || true
    logger -t disasterrecovery "$MSG"
    record_status "error" "aborted" "none" "$MSG"
    exit 1
fi

# 4. Find latest common dr_ snapshot for incremental send
LAST_SNAP=""
for CANDIDATE in $(zfs list -H -t snapshot -o name -S creation -d 1 "$SOURCE_POOL" | grep "@dr_" | cut -d'@' -f2); do
    if zfs list -H -t snapshot "${TARGET_POOL}@${CANDIDATE}" >/dev/null 2>&1; then
        LAST_SNAP="$CANDIDATE"
        break
    fi
done

if ! zfs snapshot -r "${SOURCE_POOL}@${SNAP_TAG}"; then
    MSG="Failed to create recursive snapshot ${SOURCE_POOL}@${SNAP_TAG}"
    zpool set cachefile=none "$TARGET_POOL" >/dev/null 2>&1 || true
    zpool export "$TARGET_POOL" >/dev/null 2>&1 || true
    record_status "error" "aborted" "$SNAP_TAG" "$MSG"
    exit 1
fi

set -o pipefail
if [ -n "$LAST_SNAP" ] && zfs list -H -t snapshot "${TARGET_POOL}@${LAST_SNAP}" >/dev/null 2>&1; then
    MODE="incremental"
    SEND_DESC="${LAST_SNAP} to ${SNAP_TAG}"
    record_status "running" "$MODE" "$SNAP_TAG" "Streaming incremental ZFS send (${SEND_DESC})..."
    if ! nice -n 15 zfs send -R -v -I "${SOURCE_POOL}@${LAST_SNAP}" "${SOURCE_POOL}@${SNAP_TAG}" | nice -n 15 zfs receive -Fdu "$TARGET_POOL"; then
        MSG="ZFS incremental send/receive failed (${SEND_DESC})"
        zfs destroy -r "${SOURCE_POOL}@${SNAP_TAG}" >/dev/null 2>&1 || true
        zpool set cachefile=none "$TARGET_POOL" >/dev/null 2>&1 || true
        zpool export "$TARGET_POOL" >/dev/null 2>&1 || true
        logger -t disasterrecovery "$MSG"
        record_status "error" "$MODE" "$SNAP_TAG" "$MSG"
        exit 1
    fi
else
    MODE="full"
    SEND_DESC="${SNAP_TAG}"
    record_status "running" "$MODE" "$SNAP_TAG" "Streaming full recursive ZFS send (${SEND_DESC})..."
    if ! nice -n 15 zfs send -R -v "${SOURCE_POOL}@${SNAP_TAG}" | nice -n 15 zfs receive -Fdu "$TARGET_POOL"; then
        MSG="ZFS full recursive send/receive failed (${SEND_DESC})"
        zfs destroy -r "${SOURCE_POOL}@${SNAP_TAG}" >/dev/null 2>&1 || true
        zpool set cachefile=none "$TARGET_POOL" >/dev/null 2>&1 || true
        zpool export "$TARGET_POOL" >/dev/null 2>&1 || true
        logger -t disasterrecovery "$MSG"
        record_status "error" "$MODE" "$SNAP_TAG" "$MSG"
        exit 1
    fi
fi

# Prevent received datasets on target pool from auto-mounting over live root on reboot
for DS in $(zfs list -H -o name,canmount -r "$TARGET_POOL" 2>/dev/null | awk '$2 == "on" {print $1}'); do
    zfs set canmount=noauto "$DS" >/dev/null 2>&1 || true
done

# 5. Locate received boot environment dataset, set mountpoint=/ and bootfs
record_status "running" "$MODE" "$SNAP_TAG" "Configuring bootfs and fstab on ${TARGET_POOL}..."
SRC_BOOTFS=$(zpool get -H -o value bootfs "$SOURCE_POOL" 2>/dev/null)
TARGET_BOOTFS=""
if [ -n "$SRC_BOOTFS" ] && [ "$SRC_BOOTFS" != "-" ]; then
    CANDIDATE_BOOTFS="${TARGET_POOL}/${SRC_BOOTFS#*/}"
    if zfs list -H -o name "$CANDIDATE_BOOTFS" >/dev/null 2>&1; then
        TARGET_BOOTFS="$CANDIDATE_BOOTFS"
    fi
fi
[ -z "$TARGET_BOOTFS" ] && TARGET_BOOTFS=$(zfs list -H -o name -r "$TARGET_POOL" | grep '/ROOT/' | head -n 1)

if [ -n "$TARGET_BOOTFS" ]; then
    zfs set mountpoint=/ "$TARGET_BOOTFS"
    zfs set canmount=noauto "$TARGET_BOOTFS"
    zpool set bootfs="$TARGET_BOOTFS" "$TARGET_POOL"

    if [ "$TARGET_POOL" = "zroot" ]; then
        EFI_LABEL="efiboot0"
        SWAP_LABEL="swap0"
    else
        EFI_LABEL="efibackup"
        SWAP_LABEL="swapbackup"
    fi

    zfs mount "$TARGET_BOOTFS"
    mkdir -p "${ALT_ROOT}/var/db"
    printf '{"last_run":"%s","status":"ok","mode":"%s","snapshot":"%s","message":"Cloned from %s (%s) — ready for failover"}\n' \
        "$(date '+%Y-%m-%d %H:%M:%S %Z')" "$MODE" "$SNAP_TAG" "$SOURCE_POOL" "$SEND_DESC" > "${ALT_ROOT}/var/db/disasterrecovery_status.json"
    rm -f "${ALT_ROOT}/boot/zfs/zpool.cache"
    cat << FSTAB > "${ALT_ROOT}/etc/fstab"
# Device                Mountpoint      FStype  Options         Dump    Pass#
/dev/gpt/${EFI_LABEL}   /boot/efi       msdosfs rw,late         2       2
/dev/gpt/${SWAP_LABEL}  none            swap    sw,late         0       0
FSTAB
    mkdir -p "${ALT_ROOT}/usr/local/etc/rc.syshook.d/early"
    cat << 'HOOK' > "${ALT_ROOT}/usr/local/etc/rc.syshook.d/early/10-disasterrecovery"
#!/bin/sh
ROOT_DS=$(df -P / | awk 'NR==2 {print $1}')
ROOT_POOL="${ROOT_DS%%/*}"
if [ "$ROOT_POOL" = "zroot_backup" ]; then
    for DS in $(zfs list -H -o name,mountpoint -r zroot_backup 2>/dev/null | awk '$2 != "none" && $2 != "-" && $2 != "/" {print $1}'); do
        zfs mount "$DS" 2>/dev/null || true
    done
elif [ "$ROOT_POOL" = "zroot" ]; then
    if zpool list -H -o name 2>/dev/null | grep -qx "zroot_backup"; then
        for DS in $(zfs list -H -o name -r zroot_backup 2>/dev/null | sort -r); do
            zfs unmount -f "$DS" 2>/dev/null || true
        done
        zpool export -f zroot_backup 2>/dev/null || true
    fi
fi
HOOK
    chmod 0755 "${ALT_ROOT}/usr/local/etc/rc.syshook.d/early/10-disasterrecovery"
    for LCONF in "${ALT_ROOT}/boot/loader.conf" "${ALT_ROOT}/boot/loader.conf.local"; do
        if [ -f "$LCONF" ]; then
            sed -i '' '/^vfs.root.mountfrom=/d' "$LCONF"
        fi
    done
    printf 'vfs.root.mountfrom="zfs:%s"\n' "$TARGET_BOOTFS" >> "${ALT_ROOT}/boot/loader.conf.local"
    zfs unmount "$TARGET_BOOTFS"
fi

# 6. Prune older dr_ snapshots beyond the last 3 on both source and target pools
for POOL in "$SOURCE_POOL" "$TARGET_POOL"; do
    OLD_SNAPS=$(zfs list -H -t snapshot -o name -s creation -d 1 "$POOL" 2>/dev/null | grep "@dr_" | sed -e :a -e '$d;N;2,3ba' -e 'P;D')
    for OLD in $OLD_SNAPS; do
        zfs destroy -r "$OLD" >/dev/null 2>&1 || true
    done
done

# 7. Keep cachefile=none and cleanly export target pool
zpool set cachefile=none "$TARGET_POOL" >/dev/null 2>&1 || true
if ! zpool export "$TARGET_POOL" >/dev/null 2>&1; then
    MSG="Completed ${MODE} clone (${SEND_DESC}), but failed to cleanly export ${TARGET_POOL} (dataset busy)"
    logger -t disasterrecovery "$MSG"
    record_status "error" "$MODE" "$SNAP_TAG" "$MSG"
    exit 1
fi

MSG="Completed ${MODE} clone (${SOURCE_POOL} to ${TARGET_POOL}: ${SEND_DESC}) [source=${SRC_HEALTH}, target=${TGT_HEALTH}]"
logger -t disasterrecovery "$MSG"
record_status "ok" "$MODE" "$SNAP_TAG" "$MSG"
