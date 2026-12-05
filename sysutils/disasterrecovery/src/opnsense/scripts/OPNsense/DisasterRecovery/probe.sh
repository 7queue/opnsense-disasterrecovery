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

ROOT_DATASET=$(df -P / | awk 'NR==2 {print $1}')
BOOT_POOL="${ROOT_DATASET%%/*}"
[ -z "$BOOT_POOL" ] && BOOT_POOL=$(zpool list -H -o name | head -n 1)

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
elif zpool import 2>/dev/null | grep -Eq "^[[:space:]]*pool: ${EXPECTED_TARGET}$"; then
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
    DESCR=$(echo "$INFO" | awk -F': ' '/descr:/ {print $2; exit}' | tr -d '"\\')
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
INIT_STATUS_FILE="/var/db/disasterrecovery_init_status.json"
INIT_PID_FILE="/var/run/disasterrecovery/init.pid"
if [ -s "$INIT_STATUS_FILE" ] && grep -q '"status":"running"' "$INIT_STATUS_FILE" 2>/dev/null; then
    INIT_PID=$(cat "$INIT_PID_FILE" 2>/dev/null)
    if [ -z "$INIT_PID" ] || ! kill -0 "$INIT_PID" 2>/dev/null; then
        rm -f "$INIT_PID_FILE"
        printf '{"last_run":"%s","status":"error","disk":"none","swap":"none","message":"Interrupted — Previous background initialization terminated unexpectedly (stale PID)"}\n' \
            "$(date '+%Y-%m-%d %H:%M:%S %Z')" > "${INIT_STATUS_FILE}.tmp"
        mv "${INIT_STATUS_FILE}.tmp" "$INIT_STATUS_FILE"
    fi
fi

DEFAULT_LAST_RUN='{"last_run":"Never","status":"none","mode":"none","snapshot":"none","message":"No clone run recorded yet"}'
LAST_RUN_JSON="$DEFAULT_LAST_RUN"

if [ -s "$STATUS_FILE" ]; then
    RAW_STATUS=$(tr -d '\n\r' < "$STATUS_FILE")
    case "$RAW_STATUS" in
        \{*\}) LAST_RUN_JSON="$RAW_STATUS" ;;
    esac
fi

PID_FILE="/var/run/disasterrecovery/sync.pid"
SYNC_ACTIVE="false"
if [ -f "$PID_FILE" ]; then
    ACTIVE_PID=$(cat "$PID_FILE" 2>/dev/null)
    if [ -n "$ACTIVE_PID" ] && kill -0 "$ACTIVE_PID" 2>/dev/null; then
        SYNC_ACTIVE="true"
    fi
fi

if echo "$LAST_RUN_JSON" | grep -q '"status":"running"' && [ "$SYNC_ACTIVE" = "false" ]; then
    LAST_RUN_JSON='{"last_run":"Interrupted","status":"error","mode":"none","snapshot":"none","message":"Previous background sync terminated unexpectedly (stale PID)"}'
fi

printf '{"boot_pool":"%s","failover_active":%s,"boot_health":"%s","boot_partition":"%s","boot_disk":"%s","backup_pool_detected":%s,"backup_pool_state":"%s","last_run":%s,"candidate_disks":%s}\n' \
    "$BOOT_POOL" "$FAILOVER_ACTIVE" "$BOOT_HEALTH" "$BOOT_PART" "$BOOT_DISK" "$BACKUP_PRESENT" "$BACKUP_STATE" "$LAST_RUN_JSON" "$DISKS_JSON"
