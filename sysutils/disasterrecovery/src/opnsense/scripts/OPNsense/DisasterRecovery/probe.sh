#!/bin/sh

BOOT_POOL=$(zpool list -H -o name | head -n 1)
BOOT_HEALTH=$(zpool list -H -o health "$BOOT_POOL")
BOOT_PART=$(zpool status -P "$BOOT_POOL" 2>/dev/null | awk '/\/dev\// {sub("/dev/", "", $1); print $1; exit}')
BOOT_DISK=$(echo "$BOOT_PART" | sed -E 's/(p[0-9]+|s[0-9]+[a-z]*)$//')

if [ "$BOOT_POOL" = "zroot_backup" ]; then
    FAILOVER_ACTIVE="true"
    EXPECTED_TARGET="zroot"
else
    FAILOVER_ACTIVE="false"
    EXPECTED_TARGET="zroot_backup"
fi

BACKUP_PRESENT="false"
BACKUP_STATE="not_imported"
if zpool list -H -o name 2>/dev/null | grep -qx "$EXPECTED_TARGET"; then
    BACKUP_PRESENT="true"
    BACKUP_STATE=$(zpool list -H -o health "$EXPECTED_TARGET")
elif zpool import 2>/dev/null | grep -q "pool: ${EXPECTED_TARGET}"; then
    BACKUP_PRESENT="true"
    BACKUP_STATE="available_to_import (${EXPECTED_TARGET})"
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

STATUS_FILE="/var/db/disasterrecovery_status.json"
if [ -f "$STATUS_FILE" ]; then
    LAST_RUN_JSON=$(cat "$STATUS_FILE")
else
    LAST_RUN_JSON='{"last_run":"Never","status":"none","mode":"none","snapshot":"none","message":"No clone run recorded yet"}'
fi

printf '{"boot_pool":"%s","failover_active":%s,"boot_health":"%s","boot_partition":"%s","boot_disk":"%s","backup_pool_detected":%s,"backup_pool_state":"%s","last_run":%s,"candidate_disks":%s}\n' \
    "$BOOT_POOL" "$FAILOVER_ACTIVE" "$BOOT_HEALTH" "$BOOT_PART" "$BOOT_DISK" "$BACKUP_PRESENT" "$BACKUP_STATE" "$LAST_RUN_JSON" "$DISKS_JSON"
