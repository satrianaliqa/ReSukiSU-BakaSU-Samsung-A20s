# A20s Smart Kernel Updater v2.0.1 (BakaSU / KernelSU Module)

Modul opsional **Notify-Only** pure `/system/bin/sh` + **WebUI** terintegrasi di BakaSU / KernelSU Manager untuk mengecek dan memperbarui kernel Samsung Galaxy A20s (`SM-A207F/M/0`) **serta modul updater itu sendiri** dari GitHub Releases (`satrianaliqa/ReSukiSU-BakaSU-Samsung-A20s`).

- **Tidak pernah auto-flash atau auto-reboot.** Hanya mengirim notifikasi saat ada update kernel atau modul baru.
- **WebUI terintegrasi (`ksu://webui/a20s-kernel-updater`):** Ketuk notifikasi atau tombol **Action** di BakaSU Manager untuk membuka halaman **Whats New?**, tombol **Update Kernel**, **Self-Update Updater Module**, **Remind Later (24h)**, dan **No / Skip**.
- **Verifikasi ketat:** Cek byte `size`, `unzip -tq`, dan **`sha256sum`** (dari field `digest` GitHub Releases API).
- **100% di `/data/adb/`** — tidak menyentuh `/sdcard`, tanpa Termux, Python, atau `jq`.

## Perintah Manual (Root Shell)

```sh
sh /data/adb/modules/a20s-kernel-updater/kernel-updater.sh status
sh /data/adb/modules/a20s-kernel-updater/kernel-updater.sh check
sh /data/adb/modules/a20s-kernel-updater/kernel-updater.sh whats-new
sh /data/adb/modules/a20s-kernel-updater/kernel-updater.sh notify-test
sh /data/adb/modules/a20s-kernel-updater/kernel-updater.sh snooze 86400
sh /data/adb/modules/a20s-kernel-updater/kernel-updater.sh skip
sh /data/adb/modules/a20s-kernel-updater/kernel-updater.sh unskip
sh /data/adb/modules/a20s-kernel-updater/kernel-updater.sh update-kernel
sh /data/adb/modules/a20s-kernel-updater/kernel-updater.sh update-module
```
