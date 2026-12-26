# Root for Samsung Galaxy A20s

Custom kernel for the **Samsung Galaxy A20s** with built-in **BakaSU (formerly known as ReSukiSU)** root kernelsu support, full compatibility, and many bug fixes.

---

## 📱 Supported Devices

| Device Model | Codename | Platform | Android Version |
| :--- | :--- | :--- | :--- |
| **Samsung Galaxy A20s** (`SM-A207F`) | `a20s` / `a20sxx` | Qualcomm Snapdragon 450 (`msm8953`) | Android 11 (One UI 3.1) |
| **Samsung Galaxy A20s** (`SM-A207M`) | `a20s` | Qualcomm Snapdragon 450 (`msm8953`) | Android 11 (One UI 3.1) |
| **Samsung Galaxy A20s** (`SM-A2070`) | `a20s` | Qualcomm Snapdragon 450 (`msm8953`) | Android 11 (One UI 3.1) |

---

## ✨ Features

- **OverlayFS Default Enabled (`CONFIG_OVERLAY_FS=y`)**: Full support for systemless root modules (ZygiskNext, ZygiskKSU, etc.).
- **Samsung SAR Compatible Installer**: Custom AnyKernel3 configuration configured for System-as-Root boot partitions without ramdisk unpack errors.

---

## 📦 Downloads & Releases

- **Kernel Package**: Download flashable zip from the [Releases](https://github.com/satrianaliqa/ReSukiSU-BakaSU-Samsung-A20s/releases) section.
- **Manager App**: Download the latest **BakaSU Manager APK** from the [BakaSU Releases](https://github.com/Baka-SU/BakaSU/releases).

---

## 🚀 Installation Guide

> [!WARNING]
> Unlocking your bootloader will wipe your device data and trip Samsung Knox (`0x1`). Always backup your critical files before flashing custom kernels.

### Prerequisites:
1. Bootloader unlocked on your Samsung Galaxy A20s.
2. Custom Recovery already available (**TWRP** or **OrangeFox**).
3. Downloaded flashable zip onto an SD Card/Internal storage/OTG flash drive.

### Step-by-Step Flashing:

1. **Boot into Recovery**:
   - Power off your phone.
   - Hold `Volume Up + Power` until the TWRP / OrangeFox splash screen appears.
2. **Backup (Recommended)**:
   - Go to **Backup** and create a backup of your `Boot` and `DTBO` partitions.
3. **Flash Kernel**:
   - Tap **Install** and select zip file.
   - Swipe to confirm flash.
4. **Reboot**:
   - Wipe `Dalvik / ART Cache` (optional but recommended).
   - Tap **Reboot System**.
5. **Install Manager**:
   - Once booted into Android, install the **BakaSU Manager APK**.

---

## 🛠️ Building from Source

Builds are automated via **GitHub Actions** (`.github/workflows/kernel-build.yml`). Push to `dev` or trigger a manual dispatch to compile the kernel and package the AnyKernel3 zip.

---

## 📜 Credits & Acknowledgements

- [BakaSU](https://github.com/Baka-SU/BakaSU) by many contributors.
- [KernelSU-Next](https://github.com/KernelSU-Next/KernelSU-Next) by **rifsxd** and contributors.
- [KernelSU](https://github.com/tiann/KernelSU) by **tiann**.
- [AnyKernel3](https://github.com/osm0sis/AnyKernel3) by **osm0sis**.
- **Samsung Open Source Release Center (OSRC)** for the base kernel source.
