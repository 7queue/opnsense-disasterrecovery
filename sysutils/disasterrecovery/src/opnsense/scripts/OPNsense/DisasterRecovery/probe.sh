#!/bin/sh

BOOT_POOL=$(zpool list -H -o name | head -n 1)
BOOT_PART=$(zpool status -P "$BOOT_POOL" 2>/dev/null | awk '/\/dev\// {sub("/dev/", "", $1); print $1; exit}')
BOOT_DISK=$(echo "$BOOT_PART" | sed -E 's/(p[0-9]+|s[0-9]+[a-z]*)$//')

BACKUP_PRESENT="false"
BACKUP_STATE="not_imported"
if zpool list -H -o name 2>/dev/null | grep -qx "zroot_backup"; then
    BACKUP_PRESENT="true"
    BACKUP_STATE=$(zpool list -H -o health zroot_backup)
elif zpool import 2>/dev/null | grep -q "pool: zroot_backup"; then
    BACKUP_PRESENT="true"
    BACKUP_STATE="available_to_import"
fi

DISKS_JSON="["
FIRST=1
for DISK in $(sysctl -n kern.disks); do
    [ "$DISK" = "$BOOT_DISK" ] && continue
    case "$DISK" in
        cd*|md*|pass*) continue ;;
    esac
    INFO=$(geom disk list "$DISK" 2>/dev/null)
    MEDIASIZE=$(echo "$INFO" | awk '/Mediasize:/ {print $3; exit}' | tr -d '()')
    DESCR=$(echo "$INFO" | awk -F': ' '/descr:/ {print $2; exit}' | tr -d '"')
    [ -z "$MEDIASIZE" ] && MEDIASIZE="unknown"
    [ -z "$DESCR" ] && DESCR="Block Device"

    if [ "$FIRST" -eq 0 ]; then
        DISKS_JSON="${DISKS_JSON},"
    fi
    DISKS_JSON="${DISKS_JSON}{\"device\":\"${DISK}\",\"size\":\"${MEDIASIZE}\",\"description\":\"${DESCR}\"}"
    FIRST=0
done
DISKS_JSON="${DISKS_JSON}]"

printf '{"boot_pool":"%s","boot_partition":"%s","boot_disk":"%s","backup_pool_detected":%s,"backup_pool_state":"%s","candidate_disks":%s}\n' \
    "$BOOT_POOL" "$BOOT_PART" "$BOOT_DISK" "$BACKUP_PRESENT" "$BACKUP_STATE" "$DISKS_JSON"