#!/bin/sh
BOOT_POOL=$(zpool list -H -o name | head -n 1)
BOOT_DEV=$(zpool status "$BOOT_POOL" | awk '/ONLINE/ && !/state:/ && !/NAME/ && !/mirror/ && !/raidz/ {print $1; exit}')
printf '{"boot_pool":"%s","boot_device":"%s"}\n' "$BOOT_POOL" "$BOOT_DEV"
