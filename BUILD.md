# Building `os-disasterrecovery`

This document covers how to prepare an OPNsense build/test host, build the `os-disasterrecovery-devel` `.pkg` archive, and deploy live changes during development.

---

## Prerequisites

* **Workstation (e.g., CachyOS with VSCodium):** `rsync` and SSH key access to your OPNsense build/test hosts. Pre-configured VSCodium/VS Code tasks are included in `.vscode/tasks.json` with a `targetDevelHost` selector (`opnsense-bios.k405.club` or `opnsense-uefi.k405.club`).
* **OPNsense Build/Test Host (`opnsense-bios` / `opnsense-uefi`):**
  * Passwordless `sudo` (`NOPASSWD`) configured for your SSH user (`sysadmin`) in **System > Settings > Administration > Sudo**.
  * Required packages installed (`git`, `nano`, `rsync`):
    ```sh
    sudo pkg install -y git nano rsync
    ```
  * Minimal sparse checkout of the `opnsense/plugins` build framework (`Mk/`, `Scripts/`, and `Templates/`) in `/usr/plugins`:
    ```sh
    sudo rm -rf /usr/plugins
    sudo git clone --depth 1 --filter=blob:none --sparse https://github.com/opnsense/plugins /usr/plugins
    cd /usr/plugins && sudo git sparse-checkout set Mk Scripts Templates
    sudo mkdir -p /usr/plugins/sysutils/disasterrecovery
    sudo chown -R sysadmin:wheel /usr/plugins
    ```
* **Target OPNsense Firewall (Production):** No additional runtime packages are required (`zfs`, `gpart`, `bsddialog`, `daemon`, and `php` are included in base OPNsense).

---

## 1. Sync Plugin Source to `/usr/plugins`

Copy the `sysutils/disasterrecovery` directory from this repository into `/usr/plugins/sysutils/disasterrecovery` on your OPNsense build host (or run **Deploy DisasterRecovery Plugin** from VSCodium):

```sh
rsync -avz --delete --exclude='work/' --exclude='dist/' \
    sysutils/disasterrecovery/ opnsense-bios.k405.club:/usr/plugins/sysutils/disasterrecovery/
```

---

## 2. Build the `.pkg` Package

On the build host, clean any previous build artifacts and run `make package` (or run **Build DisasterRecovery Package (.pkg)** from VSCodium):

```sh
cd /usr/plugins/sysutils/disasterrecovery
sudo rm -rf work
sudo make package
```

The compiled package is written to:

```text
/usr/plugins/sysutils/disasterrecovery/work/pkg/os-disasterrecovery-devel-0.3.pkg
```

---

## 3. Install & Reload Services

Copy the `.pkg` to your target test firewall and install it:

```sh
sudo pkg add -f /tmp/os-disasterrecovery-devel-0.3.pkg
sudo service configd restart
sudo configctl webgui restart
```

Hard-refresh your browser (`Ctrl + Shift + R`) after restarting the Web GUI.

---

## 4. Fast Live Iteration (`make upgrade`)

When testing script, PHP controller, or Volt UI edits directly on a development firewall without cutting a new `.pkg`:

```sh
cd /usr/plugins/sysutils/disasterrecovery
sudo make upgrade
sudo service configd restart
sudo configctl webgui restart
```

---

## 5. Clean Slate Reset & Hardware Verification Suite

To reset logs, status files, `@dr_*` snapshots, and `vtbd1` between regression runs:

```sh
sudo sh tests/clean-slate.sh
```

After initializing or cloning a drive, run the non-destructive verification script from the repository root:

```sh
sudo sh tests/verify_dr.sh <target_disk>
```

Replace `<target_disk>` with `vtbd1` (in VM regression tests), `da0` (for USB backup drives in Normal Mode), or `nda0` (for restored internal NVMe drives in Failover Mode).
