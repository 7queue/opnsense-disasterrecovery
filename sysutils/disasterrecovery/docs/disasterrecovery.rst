=========================
ZFS Disaster Recovery
=========================

Overview
--------

The **os-disasterrecovery** plugin provides an integrated interface for provisioning and maintaining a standalone, bootable ZFS clone of your OPNsense installation on an external USB drive or secondary internal disk.

Unlike configuration-only backups, **os-disasterrecovery** replicates the entire ZFS boot environment recursively (``zfs send -R`` / ``zfs send -RI``) onto a dual-bootable GPT layout supporting both **Legacy BIOS** (``gptzfsboot``) and **UEFI** (``loader.efi``). Because replication operates at the ZFS dataset level rather than block-level ``dd``, the target recovery drive does not need to match the exact capacity of the primary boot disk.

.. warning::

   Initializing a target drive permanently destroys all existing partitions and data on the selected disk. The plugin automatically excludes the active boot disk from the target list, but always verify the device identifier (e.g., ``da0``, ``nda1``) before confirming.

Installation
------------

Install **os-disasterrecovery** from **System --> Firmware --> Plugins** (or via ``pkg`` when testing pre-release builds), then reload your browser page. Once installed, the control panel is available under **System --> Disaster Recovery**, and a status widget can be added under **Lobby --> Dashboard**.

Target Drive Provisioning
-------------------------

Before running your first clone, prepare a blank external or secondary drive:

1. Connect the target drive to the firewall and open **System --> Disaster Recovery**.
2. Select the drive from **Target Non-Boot Disk** (use the refresh icon if the drive was connected after opening the page).
3. Select a **Swap Partition Size** (**No Swap Partition**, **2 GB**, or **4 GB**).
4. Click **Format & Initialize Target Drive** and confirm the prompt.

The provisioning utility creates the following GPT partition layout and exports the pool cleanly:

* **Partition 1 (``freebsd-boot``, 512 KB):** Flashed with ``/boot/pmbr`` and ``/boot/gptzfsboot`` for Legacy BIOS boot support.
* **Partition 2 (``efi``, 260 MB):** Formatted as FAT32 with ``/EFI/BOOT/BOOTX64.efi`` and ``/EFI/freebsd/loader.efi`` for UEFI boot support.
* **Partition 3 (``freebsd-swap``, optional):** 2 GB or 4 GB swap partition labeled ``swapbackup``.
* **Partition 4 (``freebsd-zfs``):** Remaining capacity formatted as the ``zroot_backup`` ZFS pool (``ashift=12``, ``compression=lz4``).

Cloning & Scheduling
--------------------

Manual Replication
~~~~~~~~~~~~~~~~~~

Click **Clone zroot to zroot_backup Now** to create a timestamped recursive snapshot (``zroot@dr_YYYYMMDD_HHMMSS``) and replicate it to ``zroot_backup``.

* **Initial Run:** Performs a full recursive stream (``zfs send -R``).
* **Subsequent Runs:** Detects the latest common ``@dr_*`` snapshot and performs an incremental stream (``zfs send -RI``).
* **Safety & Cleanup:** Verifies ``ONLINE`` health on both pools before transferring data, updates ``bootfs``, ``/etc/fstab``, and ``vfs.root.mountfrom`` on the target root dataset, prunes ``@dr_*`` snapshots older than the last three generations on both source and target pools, and exports ``zroot_backup`` cleanly so the drive can be safely disconnected.

Scheduled Backups (Cron)
~~~~~~~~~~~~~~~~~~~~~~~~

1. Click **Configure Cron Schedule** (or navigate to **System --> Settings --> Cron**).
2. Click **+** to add a new schedule and select **Run ZFS Disaster Recovery Boot Pool Clone** from the **Command** dropdown.
3. Set your desired schedule (for example, weekly or monthly), ensure **Enabled** is checked, click **Save**, and click **Apply**.

Failover & Restoration Workflow
-------------------------------

In the event of primary boot drive failure:

1. Power off the system, disconnect the failed primary drive, and boot from the ``zroot_backup`` recovery drive.
2. Upon login, the **Disaster Recovery** dashboard widget and **System --> Disaster Recovery** page display a **Failover Mode Active** warning banner.
3. Connect a new replacement primary disk, select it under **Target Non-Boot Disk**, and click **Format & Initialize Target Drive** (when booted in Failover Mode, the plugin automatically initializes the replacement disk as ``zroot``).
4. Click **Clone zroot_backup to zroot Now** to replicate the running recovery system back onto the new ``zroot`` pool.
5. Shut down the system, remove the ``zroot_backup`` drive for safekeeping, and boot normally from the restored ``zroot`` drive.

Command-Line Interface (CLI)
----------------------------

For headless serial console recovery (``ttyu0``), SSH administration, or scenarios where the Web GUI is unavailable, **os-disasterrecovery** includes an interactive ``bsddialog`` console utility installed at ``/usr/local/sbin/opnsense-disasterrecovery``.

Run the utility as ``root``:

.. code-block:: sh

   sudo opnsense-disasterrecovery

The console menu wraps the same ``configd`` backend actions used by the Web GUI and supports:

* **View Pool Health & Backup Status:** Displays active boot pool health, ``Failover Mode Active`` status, target pool state, and the most recent clone timestamp and mode.
* **Initialize / Format Target Drive:** Lists eligible non-boot disks, prompts for a swap partition size (``None``, ``2G``, or ``4G``), and requires typing ``YES`` in all caps before partitioning.
* **Clone / Failover Restore Now:** Executes a recursive ``zroot`` to ``zroot_backup`` sync—or automatically switches to restoring ``zroot_backup`` to ``zroot`` when booted in Failover Mode.

