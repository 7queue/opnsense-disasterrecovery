# os-disasterrecovery

**Disaster Recovery & Bootable ZFS Boot-Pool Cloning Utility for OPNsense**

`os-disasterrecovery` is a native OPNsense plugin (`sysutils/disasterrecovery`) that provisions external USB/NVMe drives (or secondary internal disks) as standalone, bootable ZFS clones of your active OPNsense installation—complete with bidirectional failover restoration and scheduled incremental snapshots.

---

## Key Features

* **Dual Legacy BIOS & UEFI Bootability:** Partitions target drives with GPT, a 512 KB `freebsd-boot` partition (`pmbr` + `gptzfsboot`), a 260 MB FAT32 `efi` partition (`BOOTX64.efi` + `loader.efi`), an optional `freebsd-swap` partition (`None`, `2G`, or `4G`), and a `freebsd-zfs` pool (`zroot_backup`).
* **Size-Independent Recursive ZFS Cloning:** Uses `zfs send -R` for initial provisioning and `zfs send -RI` for fast incremental updates, allowing target disaster recovery drives to be larger or smaller than the primary boot drive (provided used data fits).
* **Pre-Flight ZFS Health Checks:** Verifies `ONLINE` pool health on both source and target pools prior to snapshot creation and replication, aborting safely if either pool is degraded or faulted.
* **Automatic Snapshot Retention:** Automatically prunes local `@dr_*` snapshots beyond the most recent 3 generations to prevent pool bloat.
* **Bidirectional Failover Recovery:** Automatically detects when the firewall has booted from `zroot_backup` (`Failover Mode Active`), displays a dashboard alert badge, and switches the UI workflow to **`Clone zroot_backup to zroot Now`** so you can restore onto a fresh replacement drive without a Live USB.
* **Native Cron & Dashboard Integration:** Registers directly with **System > Settings > Cron** (`Run ZFS Disaster Recovery Boot Pool Clone`) and includes a **Lobby > Dashboard** status widget.

---

## Installation (Manual `.pkg`)

1. Copy the compiled package (`os-disasterrecovery-devel-0.1.pkg`) to `/tmp/` on your OPNsense firewall.
2. Install via `pkg` and reload `configd` and the Web GUI:
   ```sh
   sudo pkg add /tmp/os-disasterrecovery-devel-0.1.pkg
   sudo service configd restart
   sudo configctl webgui restart
   ```
3. Hard-refresh your browser (`Ctrl + Shift + R`).

---

## Usage Workflow

### 1. Initialize a Target Drive
1. Attach a spare USB NVMe enclosure or secondary disk.
2. Navigate to **System > Disaster Recovery**.
3. Select the non-boot target disk from **Target Non-Boot Disk** (the active boot disk is automatically excluded).
4. Choose your desired **Swap Partition Size** (`No Swap Partition`, `2 GB`, or `4 GB`).
5. Click **Format & Initialize Target Drive** and confirm the destructive wipe prompt.

### 2. Clone & Schedule Backups
* **Manual Clone:** Click **Clone zroot to zroot_backup Now**. The first run performs a full recursive `zfs send -R`; subsequent runs perform fast incremental `zfs send -RI` transfers and export `zroot_backup` cleanly upon completion.
* **Automated Schedule:** Click **Configure Cron Schedule** (or open **System > Settings > Cron**), add a new job selecting **Run ZFS Disaster Recovery Boot Pool Clone**, enable it, click **Save**, and click **Apply**.

### 3. Disaster Recovery Failover & Restoration
1. If your primary boot drive fails, power down the firewall, remove the failed drive, and boot from the `zroot_backup` drive (supported on both Legacy BIOS and UEFI systems).
2. The **Dashboard Widget** and **System > Disaster Recovery** page will display **Failover Mode Active**.
3. Install a new primary replacement drive, select it under **Target Non-Boot Disk**, click **Format & Initialize Target Drive** (which provisions it as `zroot`), and click the yellow **Clone zroot_backup to zroot Now** button.
4. Shut down, remove the backup drive, and boot normally from your restored `zroot` drive.

---

## Authors & License

* **Authors:** Steven Tiberius Queue & Gemini (`7queue@gmail.com`)
* **License:** BSD 2-Clause (OPNsense Standard)
