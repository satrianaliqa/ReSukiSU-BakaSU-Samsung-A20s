# AGENTS.md — ReSukiSU-BakaSU-Samsung-A20s

Comprehensive guide for AI coding agents working on **`satrianaliqa/ReSukiSU-BakaSU-Samsung-A20s`**. Read this before making any edits, opening PRs, or merging between branches.

---

## 1. Project Identity & Target Hardware
- **Repository**: `https://github.com/satrianaliqa/ReSukiSU-BakaSU-Samsung-A20s`
- **Device**: Samsung Galaxy A20s (`SM-A207F`, codename `a20s`)
- **SoC / Platform**: Qualcomm Snapdragon 450 (`sdm450` / `msm8953`, ARM64, non-GKI)
- **Stock Firmware Target**: Android 11, One UI 3.1 (`A207FXXS5CWF1`)
- **Kernel Version**: Linux **4.9.227** (do **not** bump version string; preserves `vermagic` for stock vendor modules like `wlan.ko`)
- **Root Stack**: **BakaSU (ReSukiSU)** (`Baka-SU/BakaSU`, pinned commit in `.github/workflows/kernel-build.yml`) + **SUSFS v2.3.0** (`wxx9248/susfs4ksu`, branch `kernel-4.9-v2.1`)
- **Reference Upstream Kernel**: `satrianaliqa/android_kernel_samsung_a20s`
- **Toolchain**: Pinned LLVM/Clang 10.0.6 + GCC 4.9 (`GoRhanHee/aarch64-android-4.9_llvm-10.0`, commit `bcb3006aae23242802deb6b7410c00a8f78f64f1`)

---

## 2. Branch Strategy & Release Pipeline

| Branch | Role | Required Config Flags |
| --- | --- | --- |
| `dev` | Active development, debugging, hardware testing | `CONFIG_KSU_DEBUG=y`<br>`CONFIG_KSU_SUSFS_ENABLE_LOG=y`<br>`# CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS is not set` |
| `main` | Production builds & autonomous GitHub Releases | `# CONFIG_KSU_DEBUG is not set`<br>`# CONFIG_KSU_SUSFS_ENABLE_LOG is not set`<br>`CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y` |

### Rules for Syncing & Releases
1. Always implement fixes and features on **`dev`** first, verify CI is green, and test on real hardware when possible.
2. Never merge `dev`'s debug config flags into `main`.
3. Use `.github/workflows/sync-dev-to-main.yml` (manual `workflow_dispatch`, button **`Sync dev → main & Release`**) to merge `dev` → `main` while automatically preserving `main`'s non-debug config.
4. Pushing to `main` triggers `.github/workflows/kernel-build.yml`, which:
   - Compiles the kernel (`JOBS=4`) and verifies `out/Image.gz-dtb` + built-in modules.
   - Packages the **AnyKernel3** flashable `.zip` (`Samsung-A20s-BakaSU-<ver>-<sha>-flash.zip`).
   - Fetches the latest official **`Baka-SU/BakaSU`** ARM64 release APK (`*-arm64-v8a-release.apk`).
   - Generates a SLSA build provenance attestation (`actions/attest-build-provenance@v2` → `release-attestation.json`).
   - Publishes a clean GitHub Release with `RELEASE_NOTES.md` (no clutter files).

---

## 3. Repository Layout & Key Files

| Path | Purpose |
| --- | --- |
| `arch/arm64/configs/a20s_eur_open_defconfig` | Kernel defconfig (source of truth for `dev` vs `main` debug flags and defaults) |
| `build_kernel.sh` | Top-level kernel build script |
| `patches/bakasu-susfs-v2.3.0-compat.patch` | Compatibility patch applied to `Baka-SU/BakaSU` at CI build time for SUSFS v2.3.0 on 4.9 |
| `ci/check-kernel-source.sh` | Pre-build source & KSU/SUSFS symlink guard |
| `ci/check-kernel-config.sh` | Enforces required defconfig flags (`CONFIG_DEFAULT_BBR=y`, `CONFIG_DEFAULT_NOOP=y`, etc.) |
| `ci/check-kernel-image.sh` | Verifies compiled `out/Image.gz-dtb` |
| `ci/build-anykernel.sh` | Packages AnyKernel3 flashable zip |
| `anykernel/anykernel.sh` | Flasher script; includes `a20s_install_boot_helpers()` for optional `/data/adb/service.d` helpers |
| `updater-module/` | Optional notify-only BakaSU/KernelSU updater module (`v2.0.0`, WebUI, `Whats New?`, Remind Later/Skip, kernel & module self-update) |
| `ci/build-updater-module.sh` | Validates and packages `out/A20s-Smart-Kernel-Updater-module.zip` + `updater-module.meta` for CI releases |
| `.github/workflows/kernel-build.yml` | Main CI build, attestation, and autonomous release workflow |
| `.github/workflows/sync-dev-to-main.yml` | Manual autonomous `dev` → `main` merge & release trigger |
| `.github/workflows/daily-upstream-check.yml` | Daily cron (09:00 WIB) checking `Baka-SU/BakaSU`, `susfs4ksu`, and Samsung kernel upstreams |
| `.github/dependabot.yml` | Daily automated PRs for `github-actions` updates |
| `.github/copilot-instructions.md` | Concise rules for GitHub Copilot Coding Agent & Code Review |

---

## 4. Critical Engineering History & Fixes (Do Not Regress!)

These bugs were discovered through deep static audits and live hardware debugging on `SM-A207F` (`R9CMB051Z4J`). **Do not revert or re-introduce them.**

### 4.1 Binder `sync_file` FD Leak → `reboot,rescueparty`
- **File**: `drivers/android/binder.c` (`binder_transaction_buffer_release()`, `case BINDER_TYPE_FDA:`)
- **History**: An earlier Wave 2 patch added `if (!is_failure) break;`, which skipped `task_close_fd(proc, fd)` on normal `BC_FREE_BUFFER`. `surfaceflinger` leaked `anon_inode:sync_file` FDs up to the 32,768 limit → `kgsl_add_fence_event: -24 (-EMFILE)` → `com.android.systemui` crash loop → `reboot,rescueparty`.
- **Rule**: Keep CVE-2020-0041 bounds & alignment checks (`parent->buffer < buffer->user_data`, `IS_ALIGNED`), **never** skip FD release when `!is_failure`.
- **Verified live**: `surfaceflinger` (~85 FDs) and `graphics.composer` (~50 FDs) stay completely flat over time.

### 4.2 Egis `et523` Fingerprint Driver & Keymaster HMAC (FBE Disabled)
- **File**: `drivers/input/fingerprint/egis/et523.c`
- **Kernel fixes**:
  - Removed duplicate `enable_irq_wake` / `enable_irq` in `Interrupt_Init()` (fixed `WARNING: Unbalanced enable for IRQ 61`).
  - Guarded `if (desc)` in `egis_irq_enable()`.
  - Checked `err` and invalid `int_mode`, added `gpio_free()` cleanup.
  - Fixed `etspi_enable_set()` to guard `!count` and return `count`.
  - Guarded `FP_FREE_GPIO` with `if (request_irq_done)` → `free_irq(gpio_irq, etspi)` and reset `request_irq_done = 0` & `etspi->irq_enable_flag = 0`.
- **Userspace root cause on FBE-disabled devices (`ro.crypto.state=unsupported`)**:
  - `vold` skips `Keymaster::performHmacKeyAgreement()`, causing `keymaster64` TA to fail with `HMAC Key sharing parameters are not yet done` (`km_get_auth_token_key:624:-24`).
  - `anykernel/anykernel.sh` installs `10-keymaster-hmac.sh` in `/data/adb/service.d/` (runs only when `ro.crypto.state != encrypted`), which invokes `/system/bin/wait_for_keymaster` and restarts `vendor.fps_hal` & `vendor.faces_hal`.
- **Rule**: Keep this conditional helper; do not hardcode it to run on encrypted ROMs.

### 4.3 Log Spam, `TAINT_WARN`, and Camera Leaks (Wave 4)
- `net/netfilter/xt_connmark.c`: `knoxvpn_uidpid()` changed `pr_err` → `pr_debug(...\n)` (eliminated 7,495x/3min softirq log spam).
- `drivers/input/misc/qpnp-power-on.c`: wrapped `sec_powerkey` creation in `if (sys_reset)` (eliminated duplicate sysfs `WARNING:` and `TAINT_WARN`).
- `drivers/media/platform/msm/camera_v2/sensor/msm_sensor_driver.c`: `dcam_cal` mode `0664` → `0444`, removed leaked `kzalloc(sizeof(struct device))`, added `IS_ERR()` and `device_destroy()`/`class_destroy()`.
- `drivers/media/platform/msm/camera_v2/sensor/flash/msm_flash.c`: same `struct device` leak & cleanup fix.

### 4.4 Waves 1–3 Low-Level Fixes
Hardened WireGuard NEON, SUSFS/VFS hooks, OverlayFS, SELinux, BakaSU compat patch, Binder, KGSL, FastRPC (`adsprpc`), `msm_ion`, SDCardFS, `sch_fq`, `tcp_bbr`, touchscreen drivers, Samsung BSP/debug, Wingtech monitor, and ARM64 perf.

### 4.5 Universal Network & I/O Defaults
- Enforced in `arch/arm64/configs/a20s_eur_open_defconfig` and `ci/check-kernel-config.sh`:
  - `CONFIG_DEFAULT_BBR=y` (TCP congestion control defaults to `bbr`)
  - `CONFIG_DEFAULT_NOOP=y` (I/O scheduler defaults to `noop`)
- Note: `99-a20s-tune.sh` is safe for all users, while per-device spoofing scripts (`98-susfs-spoof.sh`, `susfs_fake_cmdline.txt`) are **intentionally excluded** from the repo and AnyKernel3 zip.

### 4.6 Wave 6 Full Audit Remediation
- **KGSL & FastRPC**: Fixed uninitialized `sg_table` cleanup crash and sparse unbind ordering/split/search bugs in `drivers/gpu/msm/kgsl.c`; removed unsafe `refs == 1` unmap branch, bounded `init->filelen`, and fixed `GETPERF` `hn` heap pointer leak + unlocked UAF in `drivers/char/adsprpc.c`.
- **SUSFS v2.3.0 & VFS**: Fixed `susfs_add_open_redirect()` post-unlock UAF, `vfs_statfs()` `f_flags == 0`, `lookup_open()` FUSE `atomic_open` & `d_alloc_parallel` bypasses, `readdir`/`compat` `d_hash_and_lookup()` resolution, `open_redirect` fail-open & `uid_scheme` consistency, `SUS_MAP` coverage (`map_files`, `smaps_rollup`, `process_vm_access`), `lock_mount_hash()` -> `read_seqlock_excl()`, and expanded `/proc/kallsyms` hiding + `susfs_` prefixing.
- **BakaSU 4.9 Compat**: Patched `add_filename_trans()` (`< 5.7`), `selinux_hide_auto.c` lockless `&policydb` reads, `add_type()` OOM rollback, `ksu_selinux_init()` NULL checks, `escape_with_root_profile()` `-EPERM`, `ksu_handle_execve_fail()` cleanup, and silenced `kernel_umount.c` `pr_info` logs.
- **Drivers & Security**: Fixed QSEECOM ION lifetime / 64-bit SG OOB / DMA double-free / listener loop; `f_hid` unplug panic; `qcedev` bounds/SHA256-HMAC/leak; Knox `xt_domainfilter` & `ncm`; `sch_fq` boot default under `CONFIG_DEFAULT_BBR`; ZRAM races/leaks; Egis `et523`, Ilitek `ili9882n`, `touch-info`, `msm_flash`, `sensors_ssc`, `abov_sar` spam, and minor drivers; backported `CVE-2021-22555` & `CVE-2021-33909`, and enabled `SLAB_FREELIST_RANDOM`, `SYN_COOKIES`, `BPF_JIT`, and `FORTIFY_SOURCE`. (**Note**: Keep `sysctl_unprivileged_bpf_disabled = 0` — Android 11 `netd` drops `CAP_SYS_ADMIN`, so setting it to `1` causes `EPERM` on `/sys/fs/bpf/map_netd_*` → `system_server` crash loop / `reboot,rescueparty`.)
- **AnyKernel3 & CI**: Hardened FixBoot against overwriting larger boot images and hardened boot helpers; fixed `daily-upstream-check.yml` BakaSU SHA parsing; restored `dev` triggers, split `kernel-build` / `release` jobs, gated no-op sync releases, verified `4.9.227-perf+` release string, and fixed `weekly-audit.mjs` windowing/grounding/backoff. (**Note**: Keep `CONFIG_IKCONFIG=y` and `CONFIG_IKCONFIG_PROC=y` enabled on `main` too — Android 11 `compatibility_matrix.3.xml` requires `/proc/config.gz`; disabling it causes `VintfObject.verifyWithoutAvb() returns 1` → `Sistem Android` warning dialog on boot.)

### 4.7 Wave 6.5 CNSS/WCNSS & `cnss-daemon` Remediation
- **WCNSS Core & Vreg (`drivers/soc/qcom/wcnss/`)**: Fixed `extract_cal_data()` / `wcnss_wlan_read()` heap OOB & negative `size_t` underflow, `wcnss_caldata_dnld()` format-string swap panic, `wcnss_notif_cb()` dead bounds check, `wcnssctrl_rx_handler()` negative `len` infinite loop & SMD drain, `/dev/wcnss_ctrl` stack info leak / `0`-return spin trap / missing `.release`, 11 `devm_ioremap_resource()` + `class_create`/`device_create` `IS_ERR()` checks, `wcnss_wlan_write()` locking & fault checks, `wcnss_nvbin_dnld()` `<= 4` underflow, `wcnss_thermal_mitigation_store()` `kstrtoint() != 0`, `GDSCR` clobber, `clk_put()` leak, GPIO unwind index, `wcnss_vreg.c` `ERR_PTR` `clk_put()`, regulator state mask clearing, `is_power_on` guard, `wcnss_free_power_on_lock()` semaphore corruption, and 50 ms IRIS register poll timeouts.
- **CNSS Utils / GENL / Prealloc**: Fixed `cnss_utils_mac_write()` `len / 2` loop bug & stack OOB read + mutex/cleanup; synchronized `cnss_nl.c` `register_cld_cmd_cb()` / `deregister_cld_cmd_cb()` with `cld80211_cb_sem` rwsem against `wlan.ko` unload UAF + ratelimited errors; fixed `cnss_prealloc.c` partial init leak, NULL slot handling, locking, and `0444` debugfs mode.
- **IPC Router / QMI / ICNSS**: Hardened `ipc_router_socket.c` `bind`/`connect` `uaddr_len`, NUL-terminated `subsys_req.name`, fixed `poll()` `POLLERR | POLLNVAL`, locked `unregister_ipcrtr_af_init_notifier()`; fixed `qmi_interface.c` `enc_data` timeout leak / NULL-after-free; fixed `icnss.c` athdiag OOB `memcpy`, `qmi_recv_msg_work` cancel-before-destroy, `event_work` `default:` spinlock, `reg_read`/`reg_write` `.release = single_release`, `ce_id < 0`, and `IS_ERR_OR_NULL` notifier unwind.
- **Live `cnss-daemon` 41.8% CPU Spinloop**: Stock `vendor_sepolicy.cil` omits `allow wcnss_service wifi_vendor_wpa_socket` rules, causing `cnss_user_socket_init()` to fail `bind()`, clobber `errno` to `0`, store a closed fd later reused by `liblog` for `/dev/pmsg0` (`DEFAULT_POLLMASK`), and spin `ENOTSOCK` + SELinux AVC denials 300x/sec. `anykernel/anykernel.sh` now installs `/data/adb/post-fs-data.d/15-cnss-sepolicy.sh` using `ksud sepolicy patch` before `cnss-daemon` starts.

### 4.8 Wave 6.6 SPF, MMC CMDQ & MM Remediation
- **3-Day Uptime Page-Cache Corruption & `SEGV_ACCERR` Root Cause (`v1.0.102`)**: Live forensics caught `services.odex + 0x9ec000` (read-only ext4) holding bit-for-bit `libvixl.so + 0x11000` in page cache while `O_DIRECT` remained clean, preceded by `SEGV_ACCERR` crashes in `[anon:linker_alloc]` (`mediaserver`) and `boot-framework.art` (`system_server`), with `tainted=4608` (`TAINT_OOT_MODULE | TAINT_WARN`, no `TAINT_BAD_PAGE`). Auditing `mm/` uncovered 6 unpatched bugs in the 4.9 `CONFIG_SPECULATIVE_PAGE_FAULT` backport (`do_anonymous_page()` `pte_alloc` PMD UAF, `do_swap_page()` `migration_entry_wait` UAF, non-atomic `vm_write_begin()` parity inversion under shared `mmap_sem` in `MADV_DONTNEED`/`MADV_FREE`, `out_segv` lacking seqcount retry / ARM64 `FAULT_FLAG_INSTRUCTION`, detached `anon_vma_prepare()` UAF & unsnapshotted `vm_start`/`vm_pgoff`, and `fault != VM_FAULT_RETRY` bitmask checks), while `# CONFIG_DEBUG_VM is not set` lets prematurely freed pages recycle silently through the hot PCP list without `TAINT_BAD_PAGE`.
- **ABI-Safe SPF Disable**: Keep `CONFIG_SPECULATIVE_PAGE_FAULT=y` in `arch/arm64/configs/a20s_eur_open_defconfig` so `struct mm_struct` / `struct vm_area_struct` layouts and stock vendor module `MODVERSIONS` CRCs (`pronto_wlan.ko`, `audio_*_dlkm.ko`) stay unchanged. Short-circuit `__handle_speculative_fault()` in `mm/memory.c` to always return `VM_FAULT_RETRY` (`*vma = NULL`), and fix `!(fault & VM_FAULT_RETRY)` in `arch/arm64/mm/fault.c`.
- **MMC CMDQ Hardening**: Keep `CQ_ENABLE` set before programming `CQTDLBA`/`CQTDLBAU`/`CQISTE`/`CQISGE` in `cmdq_enable()` (Qualcomm SDHC v5.10 hardware ignores those writes while `CQ_ENABLE == 0`; clear `CQ_ENABLE` only if `cmdq_host_alloc_tdl()` fails); added `wmb()` + readback after clearing `CQTCN` in `cmdq_irq()`, added `reinit_completion(&cq_host->halt_comp)` and `wmb()` in `cmdq_halt()`, cleared `CMDQ_STATE_HALT` before unhalting in `mmc_cmdq_halt()`, drained other active tags before retuning in `mmc_cmdq_check_retune()`, moved `active_reqs`/`data_active_reqs` clearing after `mmc_cmdq_post_req()` (`dma_unmap_sg`) and before `blk_end_request()`, and fixed flush/rw error cleanup in `drivers/mmc/card/block.c`.
- **`process_reclaim` & `page_boost` (`io_record`)**: Guarded `rwc->target_vma` against `vma_address() == -EFAULT` in `mm/rmap.c`; fixed swapped `split_huge_pmd()` args, `RECLAIM_RANGE` hugetlb infinite loop, and `pid_filemap_list_open()` `seq_release_private()` leak in `fs/proc/task_mmu.c`; fixed `u64` range-merge overflow, `start_record()` ordering, `result_buf` trailing-magic bounds check, and bounded `msleep(1)` retry in `mm/io_record.c`.

### 4.9 Wave 6.7 PCP Guard, KGSL/ION, ZRAM & CMDQ Remediation
- **Follow-up Bootloop (`v1.0.103`, 4.5h uptime, launching Roblox)**: Caught a single 4KB page-cache corruption in `/system/framework/services.jar + 0xda2000` (while `O_DIRECT` remained clean, `speculative_pgfault=0`, and all 13 `mmc0/err_stats` counters were `0`).
- **PCP Page-State Guard (`mm/page_alloc.c`)**: With `# CONFIG_DEBUG_VM is not set` (kept off to preserve `MODVERSIONS` ABI), `free_pcp_prepare()` and `check_new_pcp()` skipped `free_pages_check()` / `check_new_page()`, allowing prematurely freed file-cache pages to recycle silently through the hot PCP list with zero `TAINT_BAD_PAGE`. Enabled `free_pages_prepare(page, 0, true)` in `free_pcp_prepare()`, `bulkfree_pcp_prepare() -> false`, `check_pcp_refill() -> false`, and `check_new_pcp() -> check_new_page(page)` so any extra `put_page()` logs its exact stack trace via `bad_page()` and quarantines the page instead of aliasing it. Also protected `drain_all_pages()`'s `static cpumask_t cpus_with_pcps` with `static DEFINE_MUTEX(pcpu_drain_mutex)`.
- **KGSL & ION**: Fixed `_map_to_one_page()` (`drivers/gpu/msm/kgsl_iommu.c`) where `tmp_page += PAGE_SIZE` (16 MB stride) + double `i++` mapped arbitrary physical RAM writable into the GPU IOMMU during 64KB sparse binds (replaced with `nth_page(page, j)` and bounded `i < count`); guarded `kgsl_pool_free_page()` (`drivers/gpu/msm/kgsl_pool.c`) with `page_count(page) == 1`; unmapped GPU addr and dropped `get_user_pages()` refs via `put_page()` in `kgsl_mem_entry_destroy()` and returned early when `kgsl_mem_entry_get() == 0` in `kgsl_gpumem_vm_open()` (`drivers/gpu/msm/kgsl.c`); added `vmf->pgoff` bounds check in `ion_vm_fault()` (`drivers/staging/android/ion/ion.c`) and checked `ion_cma_get_sgtable()` return value in `ion_cma_allocate()` (`drivers/staging/android/ion/ion_cma_heap.c`).
- **ZRAM (`drivers/block/zram/zram_drv.c`)**: Tracked `alloc_len` across the slow-path `goto compress_again` retry in `__zram_bvec_write()` so a larger second-pass `comp_len` reallocates instead of overflowing the zsmalloc slot, and read `zram_get_element()` before `zram_slot_unlock()` on `ZRAM_WB` reads in `__zram_bvec_read()`.
- **MMC CMDQ**: Moved `CQCFG` (`CQ_ENABLE`) restoration before `CQTDLBA`/`CQTDLBAU`/IRQ/`CQSSC2` writes in `cmdq_reset()` (`drivers/mmc/host/cmdq_hci.c`) for Qualcomm SDHC v5.10, and handled `ret == -EINVAL` in `mmc_blk_cmdq_issue_rq()` (`drivers/mmc/card/block.c`) without double-ending already invalidated/requeued requests.
- **Universal JEDEC eMMC Wear Auto-Protect**: In `mmc_decode_ext_csd()` (`drivers/mmc/core/mmc.c`), keep CMDQ fully enabled on healthy eMMC cards and automatically disable CMDQ (`cmdq_support = 0`, `cmdq_depth = 0`, with `pr_warn`) only when JEDEC `life_time >= 0x0b` or `pre_eol_info >= 0x03`, preventing multi-slot page-cache corruption on critically worn eMMC chips. `anykernel/anykernel.sh` displays the eMMC health status and Auto-Protect warning banner in TWRP via `a20s_check_emmc_health()` (5s Vol UP/DOWN prompt, `mmc_core.force_cmdq=1` override).

### 4.10 Wave 7 Public Stability, Efficiency & UX Improvements
- **Ilitek `ili9881h` & Regulator Log Cleanup**: In `drivers/input/touchscreen/ili9881h/ilitek_fw.c`, skip `request_firmware()` during IRAM resume or when `usermodehelper_read_trylock()` fails so it falls straight back to built-in `.ili` firmware (eliminates `_request_firmware` `WARNING:` / `TAINT_WARN`). In `drivers/regulator/core.c`, downgraded `pr_info("%s: %duV, 0x%x mode%s\n")` / `enabled` to `pr_debug()` to stop `pm8953_l5` dmesg flooding.
- **`buffer_migrate_page_norefs` Backport (ABI-Safe)**: Refactored `mm/migrate.c` with internal `__migrate_page_move_mapping()` / `__buffer_migrate_page()` (keeping `migrate_page_move_mapping()` and `buffer_migrate_page()` signatures & exports unchanged), exported `buffer_migrate_page_norefs()` in `include/linux/fs.h`, and switched `ext4_aops` / `ext4_da_aops` in `fs/ext4/inode.c` to abort migration if any `buffer_head` holds an external reference (`b_count > 1`).
- **Power & Universal Tuning (ZRAM kept on `lz4`)**: Enabled `CONFIG_WQ_POWER_EFFICIENT_DEFAULT=y` in `arch/arm64/configs/a20s_eur_open_defconfig`; added `iostats=0`, `add_random=0` on `mmcblk0`, and `vm.watermark_scale_factor=50` in `99-a20s-tune.sh` (`anykernel/anykernel.sh`).
- **Updater Module `v2.1.0` eMMC Health Card**: Added `get_emmc_info()` in `updater-module/kernel-updater.sh` and a **Storage / eMMC Health** card (`eMMC Chip`, `JEDEC Life Time`, `Pre-EOL Status`, `CMDQ Mode`) in `updater-module/webroot/index.html` (`version=v2.1.0`, `versionCode=210`).
- **CI Node 24-Native Actions**: Upgraded workflow actions across `.github/workflows/` to `checkout@v7`, `cache@v6`, `upload-artifact@v7`, `download-artifact@v8`, `setup-node@v7`, and `attest-build-provenance@v4`.

---

## 5. Verification Checklist for Agents

Before committing or opening a PR:
```bash
# Validate shell scripts (matches CI)
sh -n anykernel/anykernel.sh
bash -n build_kernel.sh ci/check-kernel-config.sh \
  ci/check-kernel-source.sh ci/check-kernel-image.sh \
  ci/build-anykernel.sh
shellcheck build_kernel.sh ci/check-kernel-config.sh \
  ci/check-kernel-source.sh ci/check-kernel-image.sh \
  ci/build-anykernel.sh
```

When verifying on live hardware (`SM-A207F` via ADB):
- Check `surfaceflinger` / `graphics.composer` FD counts stay stable over 5+ seconds (no `sync_file` leak).
- Check `dmesg` for `WARNING:` count (`0`), `knoxvpn` spam (`0`), and `tainted` (`4096` = only `wlan.ko`).
- Verify `tcp_congestion_control=bbr`, `default_qdisc=fq`, I/O scheduler `[noop]`.
- Verify fingerprint HAL health (`HAL deaths since last reboot: 0`).

---

## 6. Hard Prohibitions
- **Never** change the Linux `4.9.227` version string / `vermagic`.
- **Never** commit per-device identifiers (serial numbers, panel IDs, fake cmdlines, keyboxes).
- **Never** re-introduce `if (!is_failure) break;` in `drivers/android/binder.c`.
- **Never** push `dev` debug flags directly onto `main`.
- **Never** remove checks from `ci/check-kernel-config.sh`, `ci/check-kernel-source.sh`, or `ci/check-kernel-image.sh` just to make CI pass.
- **Never** re-enable speculative page fault execution in `__handle_speculative_fault()` (`mm/memory.c`), and never toggle `CONFIG_SPECULATIVE_PAGE_FAULT` in `arch/arm64/configs/a20s_eur_open_defconfig` without verifying stock vendor module `MODVERSIONS` CRCs.
