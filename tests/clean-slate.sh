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
# Clean slate for regression testing os-disasterrecovery
# Usage: sudo sh tests/clean-slate.sh
#

sudo rm -f /var/db/disasterrecovery_status.json \
           /var/db/disasterrecovery_init_status.json \
           /var/run/disasterrecovery/*

sudo truncate -s 0 /tmp/PHP_errors.log \
                   /var/log/lighttpd/latest.log \
                   /var/log/configd/latest.log 2>/dev/null || true

if zpool list zroot_backup >/dev/null 2>&1; then
    sudo zpool export -f zroot_backup
fi

for snap in $(zfs list -H -o name -t snapshot -d 1 zroot 2>/dev/null | grep '@dr_'); do
    sudo zfs destroy -r "$snap"
done

if mount | grep -q '^zroot/.* on / ' \
   && zpool status zroot | grep -q 'vtbd0' \
   && geom disk list vtbd1 >/dev/null 2>&1; then

    for swapdev in $(swapinfo -k | awk '$1 ~ /^\/dev\/(vtbd1|gpt\/swapbackup)/ {print $1}'); do
        sudo swapoff "$swapdev"
    done

    for part in /dev/vtbd1p*; do
        [ -e "$part" ] && sudo zpool labelclear -f "$part" 2>/dev/null || true
    done

    sudo zpool labelclear -f /dev/vtbd1 2>/dev/null || true
    sudo gpart destroy -F vtbd1 2>/dev/null || true
    sudo gpart create -s gpt vtbd1
    gpart show vtbd1
else
    echo "Safety check failed: verify zroot is on vtbd0 and vtbd1 exists."
    exit 1
fi

sudo service configd restart
sudo configctl webgui restart
