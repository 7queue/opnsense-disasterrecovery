#!/bin/sh

SOURCE_POOL=$(zpool list -H -o name | head -n 1)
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
        "$(date '+%Y-%m-%d %H:%M:%S %Z')" "$1" "$2" "$3" "$4" > "$STATUS_FILE"
}

# 1. Pre-flight health check on active source pool
SRC_HEALTH=$(zpool list -H -o health "$SOURCE_POOL")
if [ "$SRC_HEALTH" != "ONLINE" ]; then
    MSG="PRE-FLIGHT ABORT: Source pool ${SOURCE_POOL} health is ${SRC_HEALTH}"
    logger -t disasterrecovery "$MSG"
    record_status "error" "aborted" "none" "$MSG"
    printf '{"status":"error","message":"%s"}\n' "$MSG"
    exit 1
fi

# 2. Import target pool with altroot if not already imported
if ! zpool list -H -o name 2>/dev/null | grep -qx "$TARGET_POOL"; then
    if ! zpool import -f -o altroot="$ALT_ROOT" "$TARGET_POOL" >/dev/null 2>&1; then
        MSG="Target pool ${TARGET_POOL} not found. Initialize a target drive first."
        record_status "error" "aborted" "none" "$MSG"
        printf '{"status":"error","message":"%s"}\n' "$MSG"
        exit 1
    fi
fi

# 3. Pre-flight health check on target pool
TGT_HEALTH=$(zpool list -H -o health "$TARGET_POOL")
if [ "$TGT_HEALTH" != "ONLINE" ]; then
    MSG="PRE-FLIGHT ABORT: Target pool ${TARGET_POOL} health is ${TGT_HEALTH}"
    zpool export "$TARGET_POOL" >/dev/null 2>&1 || true
    logger -t disasterrecovery "$MSG"
    record_status "error" "aborted" "none" "$MSG"
    printf '{"status":"error","message":"%s"}\n' "$MSG"
    exit 1
fi

# 4. Find latest common dr_ snapshot for incremental send
LAST_SNAP=$(zfs list -H -t snapshot -o name -s creation -r "$SOURCE_POOL" | grep "@dr_" | tail -n 1 | cut -d'@' -f2)

if ! zfs snapshot -r "${SOURCE_POOL}@${SNAP_TAG}"; then
    MSG="Failed to create recursive snapshot ${SOURCE_POOL}@${SNAP_TAG}"
    zpool export "$TARGET_POOL" >/dev/null 2>&1 || true
    record_status "error" "aborted" "$SNAP_TAG" "$MSG"
    printf '{"status":"error","message":"%s"}\n' "$MSG"
    exit 1
fi

if [ -n "$LAST_SNAP" ] && zfs list -H -t snapshot "${TARGET_POOL}@${LAST_SNAP}" >/dev/null 2>&1; then
    MODE="incremental"
    SEND_DESC="${LAST_SNAP} to ${SNAP_TAG}"
    zfs send -RI "${SOURCE_POOL}@${LAST_SNAP}" "${SOURCE_POOL}@${SNAP_TAG}" | zfs receive -Fdu "$TARGET_POOL" >/dev/null
else
    MODE="full"
    SEND_DESC="${SNAP_TAG}"
    zfs send -R "${SOURCE_POOL}@${SNAP_TAG}" | zfs receive -Fdu "$TARGET_POOL" >/dev/null
fi

# 5. Locate received boot environment dataset, set mountpoint=/ and bootfs
TARGET_BOOTFS=$(zfs list -H -o name -r "$TARGET_POOL" | grep '/ROOT/' | head -n 1)
if [ -n "$TARGET_BOOTFS" ]; then
    zfs set mountpoint=/ "$TARGET_BOOTFS"
    zfs set canmount=noauto "$TARGET_BOOTFS"
    zpool set bootfs="$TARGET_BOOTFS" "$TARGET_POOL"

    zfs mount "$TARGET_BOOTFS"
    cat << 'FSTAB' > "${ALT_ROOT}/etc/fstab"
# Device                Mountpoint      FStype  Options         Dump    Pass#
/dev/gpt/efibackup      /boot/efi       msdosfs rw,nofail       2       2
/dev/gpt/swapbackup     none            swap    sw,nofail       0       0
FSTAB
    if [ -f "${ALT_ROOT}/boot/loader.conf.local" ]; then
        sed -i '' '/^vfs.root.mountfrom=/d' "${ALT_ROOT}/boot/loader.conf.local"
    fi
    printf 'vfs.root.mountfrom="zfs:%s"\n' "$TARGET_BOOTFS" >> "${ALT_ROOT}/boot/loader.conf.local"
    zfs unmount "$TARGET_BOOTFS"
fi

# 6. Prune older local dr_ snapshots beyond the last 3
OLD_SNAPS=$(zfs list -H -t snapshot -o name -s creation -d 1 "$SOURCE_POOL" | grep "@dr_" | sed -e :a -e '$d;N;2,3ba' -e 'P;D')
for OLD in $OLD_SNAPS; do
    zfs destroy -r "$OLD" >/dev/null 2>&1 || true
done

zpool export "$TARGET_POOL" >/dev/null

MSG="Completed ${MODE} clone (${SOURCE_POOL} to ${TARGET_POOL}: ${SEND_DESC}) [source=${SRC_HEALTH}, target=${TGT_HEALTH}]"
logger -t disasterrecovery "$MSG"
record_status "ok" "$MODE" "$SNAP_TAG" "$MSG"
printf '{"status":"ok","mode":"%s","source":"%s","target":"%s","snapshot":"%s","bootfs":"%s"}\n' \
    "$MODE" "$SOURCE_POOL" "$TARGET_POOL" "$SNAP_TAG" "$TARGET_BOOTFS"
