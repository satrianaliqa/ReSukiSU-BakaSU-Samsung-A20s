# GitHub Copilot Instructions — ReSukiSU-BakaSU-Samsung-A20s

This repository maintains a custom Linux **4.9.227** (non-GKI, ARM64, `sdm450`/`msm8953`) kernel for the **Samsung Galaxy A20s (`SM-A207F`)** with **BakaSU (ReSukiSU)** and **SUSFS v2.3.0**.

## Branch Strategy
- **`dev`**: active development branch with debug enabled (`CONFIG_KSU_DEBUG=y`, `CONFIG_KSU_SUSFS_ENABLE_LOG=y`, `# CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS is not set`).
- **`main`**: production release branch with debug disabled (`# CONFIG_KSU_DEBUG is not set`, `# CONFIG_KSU_SUSFS_ENABLE_LOG is not set`, `CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y`).
- Never merge `dev` debug config options directly into `main`. Use `.github/workflows/sync-dev-to-main.yml` for syncing `dev` → `main`.

## Key Files
- Kernel defconfig: `arch/arm64/configs/a20s_eur_open_defconfig`
- CI build & release: `.github/workflows/kernel-build.yml` (pins `Baka-SU/BakaSU` commit & toolchain)
- Config & source guards: `ci/check-kernel-config.sh`, `ci/check-kernel-source.sh`, `ci/check-kernel-image.sh`
- AnyKernel3 installer: `anykernel/anykernel.sh`

## Safety & Conventions
- Keep all shell scripts POSIX-compliant (`sh -n`) or Bash-compliant (`bash -n` + `shellcheck`).
- Preserve `CONFIG_DEFAULT_BBR=y`, `CONFIG_DEFAULT_NOOP=y`, and CVE-2020-0041 bounds checks in `drivers/android/binder.c`.
- Never re-introduce `if (!is_failure) break;` inside `case BINDER_TYPE_FDA:` in `drivers/android/binder.c` (causes `anon_inode:sync_file` FD leak and `reboot,rescueparty`).
- Do not change the Linux `4.9.227` kernel version string / vermagic, so stock One UI 3.1 vendor modules (e.g. `wlan.ko`) continue to load cleanly.
- Do not commit per-device identifiers (serial numbers, panel IDs, fake cmdline files).
- Open pull requests targeting **`dev`** unless fixing a critical CI/release issue on `main`.
