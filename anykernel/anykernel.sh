#!/sbin/sh
### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers
## Smart A20s installer with pure-POSIX Secure Check Fail (SignerVer02) fixer

### AnyKernel setup
# global properties
properties() { '
kernel.string=__KERNEL_STRING__
do.devicecheck=1
do.modules=0
do.systemless=1
do.cleanup=1
do.cleanuponabort=0
device.name1=a20s
device.name2=a20sxx
device.name3=a20sdd
device.name4=a20s_eur_open
device.name5=SM-A207F
device.name6=SM-A207M
device.name7=SM-A2070
device.name8=a20sub
device.name9=a20szc
device.name10=a20szh
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties

### AnyKernel install
## boot files attributes
boot_attributes() {
set_perm_recursive 0 0 755 644 "$RAMDISK"/*;
set_perm_recursive 0 0 750 750 "$RAMDISK"/init* "$RAMDISK"/sbin;
} # end attributes

# Auto-detect A20s boot partition path across recoveries (TWRP / OrangeFox / One UI)
BLOCK=
for candidate in \
  /dev/block/bootdevice/by-name/boot \
  /dev/block/by-name/boot \
  /dev/block/platform/soc/7824900.sdhci/by-name/boot; do
  if [ -e "$candidate" ]; then
    BLOCK="$candidate"
    break
  fi
done
[ -n "$BLOCK" ] || BLOCK=/dev/block/bootdevice/by-name/boot

IS_SLOT_DEVICE=0;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;
NO_BLOCK_DISPLAY=1;

# import functions/variables and setup patching - see for reference (DO NOT REMOVE)
. tools/ak3-core.sh;

# Pure-POSIX SignerVer02 / AVB footer fixer (replaces dynamic fixbootableimage ELF)
# Byte-for-byte compatible with GalaxyA20s/A20s-Fix-Bootable-Image/TWRP/fixbootableimage.c
_fb_read_hex_file() {
  dd if="$1" bs=1 skip="$2" count="$3" 2>/dev/null | od -An -tx1 | tr -d ' \n\r\t'
}

_fb_read_hex_part() {
  _fb_r_blk=$(( $2 / 4096 ))
  _fb_r_off=$(( $2 % 4096 ))
  dd if="$1" bs=4096 skip="$_fb_r_blk" count=2 2>/dev/null | \
    dd bs=1 skip="$_fb_r_off" count="$3" 2>/dev/null | \
    od -An -tx1 | tr -d ' \n\r\t'
}

_fb_emit_u32_be() {
  _fb_v="$1"
  printf "\\$(printf '%03o' $(( (_fb_v / 16777216) % 256 )))\\$(printf '%03o' $(( (_fb_v / 65536) % 256 )))\\$(printf '%03o' $(( (_fb_v / 256) % 256 )))\\$(printf '%03o' $(( _fb_v % 256 )))"
}

_fb_is_hex8() {
  case "$1" in
    [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])
      return 0 ;;
    *)
      return 1 ;;
  esac
}

_fb_u32_le_to_dec() {
  _fb_h="$1"
  _fb_is_hex8 "$_fb_h" || abort "FixBoot: invalid/empty LE hex value '$_fb_h'"
  _fb_b0="$(printf '%s' "$_fb_h" | cut -c1-2)"
  _fb_b1="$(printf '%s' "$_fb_h" | cut -c3-4)"
  _fb_b2="$(printf '%s' "$_fb_h" | cut -c5-6)"
  _fb_b3="$(printf '%s' "$_fb_h" | cut -c7-8)"
  echo $(( 0x${_fb_b3}${_fb_b2}${_fb_b1}${_fb_b0} ))
}

_fb_u32_be_to_dec() {
  _fb_is_hex8 "$1" || abort "FixBoot: invalid/empty BE hex value '$1'"
  echo $(( 0x$1 ))
}

_fb_page_align() {
  _fb_pa_sz="$1"
  _fb_pa_pg="$2"
  echo $(( ((_fb_pa_sz + _fb_pa_pg - 1) / _fb_pa_pg) * _fb_pa_pg ))
}

_fb_range_is_zero() {
  _fb_z_dev="$1"
  _fb_z_off="$2"
  _fb_z_len="$3"
  _fb_z_blk=$(( _fb_z_off / 4096 ))
  _fb_z_boff=$(( _fb_z_off % 4096 ))
  _fb_z_cnt=$(( (_fb_z_boff + _fb_z_len + 4095) / 4096 ))
  _fb_z_nz="$(dd if="$_fb_z_dev" bs=4096 skip="$_fb_z_blk" count="$_fb_z_cnt" 2>/dev/null | \
    dd bs=1 skip="$_fb_z_boff" count="$_fb_z_len" 2>/dev/null | \
    tr -d '\000' | wc -c | tr -d ' \n\r\t')"
  [ "${_fb_z_nz:-1}" -eq 0 ]
}

_fb_get_part_size() {
  _fb_ps_dev="$1"
  _fb_ps=""
  if [ -f "$_fb_ps_dev" ]; then
    _fb_ps="$(wc -c < "$_fb_ps_dev" | tr -d ' \n\r\t')"
  elif command -v blockdev >/dev/null 2>&1; then
    _fb_ps="$(blockdev --getsize64 "$_fb_ps_dev" 2>/dev/null || true)"
  fi
  if [ -z "$_fb_ps" ]; then
    _fb_real="$(readlink -f "$_fb_ps_dev" 2>/dev/null || echo "$_fb_ps_dev")"
    _fb_base="$(basename "$_fb_real")"
    if [ -r "/sys/class/block/$_fb_base/size" ]; then
      _fb_secs="$(tr -d ' \n\r\t' < "/sys/class/block/$_fb_base/size")"
      _fb_ps=$(( _fb_secs * 512 ))
    fi
  fi
  echo "$_fb_ps"
}

a20s_precheck_boot() {
  _fb_dev="$1"
  _fb_work="$2"
  _fb_part_expected=67108864
  _fb_android_magic="414e44524f494421"

  _fb_part_size="$(_fb_get_part_size "$_fb_dev")"
  [ -n "$_fb_part_size" ] || abort "FixBoot: failed to determine size of $_fb_dev"
  [ "$_fb_part_size" -eq "$_fb_part_expected" ] || \
    abort "FixBoot: unexpected boot partition size $_fb_part_size (expected $_fb_part_expected)"

  dd if="$_fb_dev" of="$_fb_work/pre_hdr.bin" bs=4096 count=1 2>/dev/null || \
    abort "FixBoot: failed reading current boot header"
  _fb_magic="$(_fb_read_hex_file "$_fb_work/pre_hdr.bin" 0 8)"
  [ "$_fb_magic" = "$_fb_android_magic" ] || abort "FixBoot: not a valid Android boot image"
  _fb_hdr_ver="$(_fb_u32_le_to_dec "$(_fb_read_hex_file "$_fb_work/pre_hdr.bin" 40 4)")"
  [ "$_fb_hdr_ver" -eq 1 ] || abort "FixBoot: unexpected boot header version $_fb_hdr_ver"
  rm -f "$_fb_work/pre_hdr.bin"
}

_fb_write_4k_block() {
  _fb_wb_dev="$1"
  _fb_wb_idx="$2"
  _fb_wb_file="$3"
  _fb_wb_sz="$(wc -c < "$_fb_wb_file" | tr -d ' \n\r\t')"
  [ "$_fb_wb_sz" -eq 4096 ] || abort "FixBoot internal error: block size $_fb_wb_sz != 4096"
  dd if="$_fb_wb_file" of="$_fb_wb_dev" bs=4096 seek="$_fb_wb_idx" count=1 conv=notrunc 2>/dev/null || \
    abort "FixBoot failed writing block $_fb_wb_idx to $_fb_wb_dev"
}

_fb_patch_range_aligned() {
  _fb_pr_dev="$1"
  _fb_pr_off="$2"
  _fb_pr_patch="$3"
  _fb_pr_len="$4"
  _fb_pr_work="$5"
  _fb_pr_blk=$(( _fb_pr_off / 4096 ))
  _fb_pr_boff=$(( _fb_pr_off % 4096 ))
  _fb_pr_end=$(( _fb_pr_boff + _fb_pr_len ))

  if [ "$_fb_pr_end" -le 4096 ]; then
    dd if="$_fb_pr_dev" of="$_fb_pr_work/blk.bin" bs=4096 skip="$_fb_pr_blk" count=1 2>/dev/null || \
      abort "FixBoot failed reading block $_fb_pr_blk"
    {
      dd if="$_fb_pr_work/blk.bin" bs=1 count="$_fb_pr_boff" 2>/dev/null
      dd if="$_fb_pr_patch" bs=1 count="$_fb_pr_len" 2>/dev/null
      dd if="$_fb_pr_work/blk.bin" bs=1 skip="$_fb_pr_end" count=$(( 4096 - _fb_pr_end )) 2>/dev/null
    } > "$_fb_pr_work/blk_new.bin"
    _fb_write_4k_block "$_fb_pr_dev" "$_fb_pr_blk" "$_fb_pr_work/blk_new.bin"
  else
    _fb_pr_len1=$(( 4096 - _fb_pr_boff ))
    _fb_pr_len2=$(( _fb_pr_len - _fb_pr_len1 ))

    dd if="$_fb_pr_dev" of="$_fb_pr_work/blk.bin" bs=4096 skip="$_fb_pr_blk" count=1 2>/dev/null || \
      abort "FixBoot failed reading block $_fb_pr_blk"
    {
      dd if="$_fb_pr_work/blk.bin" bs=1 count="$_fb_pr_boff" 2>/dev/null
      dd if="$_fb_pr_patch" bs=1 count="$_fb_pr_len1" 2>/dev/null
    } > "$_fb_pr_work/blk_new.bin"
    _fb_write_4k_block "$_fb_pr_dev" "$_fb_pr_blk" "$_fb_pr_work/blk_new.bin"

    _fb_pr_blk2=$(( _fb_pr_blk + 1 ))
    dd if="$_fb_pr_dev" of="$_fb_pr_work/blk.bin" bs=4096 skip="$_fb_pr_blk2" count=1 2>/dev/null || \
      abort "FixBoot failed reading block $_fb_pr_blk2"
    {
      dd if="$_fb_pr_patch" bs=1 skip="$_fb_pr_len1" count="$_fb_pr_len2" 2>/dev/null
      dd if="$_fb_pr_work/blk.bin" bs=1 skip="$_fb_pr_len2" count=$(( 4096 - _fb_pr_len2 )) 2>/dev/null
    } > "$_fb_pr_work/blk_new.bin"
    _fb_write_4k_block "$_fb_pr_dev" "$_fb_pr_blk2" "$_fb_pr_work/blk_new.bin"
  fi
}

a20s_fix_boot_image() {
  _fb_dev="$1"
  _fb_work="$2"
  _fb_part_expected=67108864
  _fb_avb_size=64
  _fb_sv2_size=512
  _fb_android_magic="414e44524f494421"
  _fb_avb_magic="41564266"
  _fb_sv2_magic="5369676e65725665723032"

  _fb_part_size="$(_fb_get_part_size "$_fb_dev")"
  [ -n "$_fb_part_size" ] || abort "FixBoot: failed to determine size of $_fb_dev"
  [ "$_fb_part_size" -eq "$_fb_part_expected" ] || \
    abort "FixBoot: unexpected boot partition size $_fb_part_size (expected $_fb_part_expected)"

  # Validate boot header magic, header_version == 1, and compute actual image size
  dd if="$_fb_dev" of="$_fb_work/hdr.bin" bs=4096 count=1 2>/dev/null || \
    abort "FixBoot: failed reading boot header"
  _fb_magic="$(_fb_read_hex_file "$_fb_work/hdr.bin" 0 8)"
  [ "$_fb_magic" = "$_fb_android_magic" ] || abort "FixBoot: not a valid Android boot image"
  _fb_hdr_ver="$(_fb_u32_le_to_dec "$(_fb_read_hex_file "$_fb_work/hdr.bin" 40 4)")"
  [ "$_fb_hdr_ver" -eq 1 ] || abort "FixBoot: unexpected boot header version $_fb_hdr_ver"

  _fb_k_sz="$(_fb_u32_le_to_dec "$(_fb_read_hex_file "$_fb_work/hdr.bin" 8 4)")"
  _fb_r_sz="$(_fb_u32_le_to_dec "$(_fb_read_hex_file "$_fb_work/hdr.bin" 16 4)")"
  _fb_s_sz="$(_fb_u32_le_to_dec "$(_fb_read_hex_file "$_fb_work/hdr.bin" 24 4)")"
  _fb_pg_sz="$(_fb_u32_le_to_dec "$(_fb_read_hex_file "$_fb_work/hdr.bin" 36 4)")"
  _fb_dtbo_sz="$(_fb_u32_le_to_dec "$(_fb_read_hex_file "$_fb_work/hdr.bin" 1632 4)")"
  [ "$_fb_pg_sz" -ge 2048 ] && [ "$_fb_pg_sz" -le 16384 ] || \
    abort "FixBoot: invalid boot page_size $_fb_pg_sz"
  _fb_actual_sz=$(( _fb_pg_sz + \
    $(_fb_page_align "$_fb_k_sz" "$_fb_pg_sz") + \
    $(_fb_page_align "$_fb_r_sz" "$_fb_pg_sz") + \
    $(_fb_page_align "$_fb_s_sz" "$_fb_pg_sz") + \
    $(_fb_page_align "$_fb_dtbo_sz" "$_fb_pg_sz") ))
  # Account for Samsung SEANDROIDENFORCE trailer (16 bytes) if present.
  # Never use padded boot-new.img size (magiskboot pads to full 64 MiB partition).
  _fb_se_magic="5345414e44524f4944454e464f524345"
  if [ "$(( _fb_actual_sz + 16 ))" -le "$_fb_part_size" ] && \
     [ "$(_fb_read_hex_part "$_fb_dev" "$_fb_actual_sz" 16)" = "$_fb_se_magic" ]; then
    _fb_actual_sz=$(( _fb_actual_sz + 16 ))
  fi

  # Read last 4096-byte block of the 64 MiB boot partition
  _fb_last_blk=$(( _fb_part_size / 4096 - 1 ))
  dd if="$_fb_dev" of="$_fb_work/tail.bin" bs=4096 skip="$_fb_last_blk" count=1 2>/dev/null || \
    abort "FixBoot: failed reading boot partition tail"

  # Prepare 512-byte SignerVer02 block
  {
    printf 'SignerVer02'
    dd if=/dev/zero bs=1 count=501 2>/dev/null
  } > "$_fb_work/sv2.bin"

  _fb_tail_magic="$(_fb_read_hex_file "$_fb_work/tail.bin" 4032 4)"
  if [ "$_fb_tail_magic" != "$_fb_avb_magic" ]; then
    ui_print "  [*] Adding SignerVer02 magic & AVB footer..."
    _fb_nz="$(dd if="$_fb_work/tail.bin" bs=1 skip=3520 count=576 2>/dev/null | tr -d '\000' | wc -c | tr -d ' \n\r\t')"
    [ "$_fb_nz" -eq 0 ] || abort "FixBoot: not enough zero padding at end of boot partition"

    _fb_orig_new=$(( _fb_part_size - _fb_avb_size ))
    {
      dd if="$_fb_work/tail.bin" bs=1 count=3520 2>/dev/null
      cat "$_fb_work/sv2.bin"
      printf 'AVBf'
      _fb_emit_u32_be 1
      _fb_emit_u32_be 0
      _fb_emit_u32_be 0
      _fb_emit_u32_be "$_fb_orig_new"
      dd if=/dev/zero bs=1 count=44 2>/dev/null
    } > "$_fb_work/tail_new.bin"
    _fb_write_4k_block "$_fb_dev" "$_fb_last_blk" "$_fb_work/tail_new.bin"
  else
    ui_print "  [*] Found AVB footer."
    _fb_vmaj="$(_fb_u32_be_to_dec "$(_fb_read_hex_file "$_fb_work/tail.bin" 4036 4)")"
    _fb_vmin="$(_fb_u32_be_to_dec "$(_fb_read_hex_file "$_fb_work/tail.bin" 4040 4)")"
    [ "$_fb_vmaj" -eq 1 ] && [ "$_fb_vmin" -eq 0 ] || \
      abort "FixBoot: unexpected AVB footer version $_fb_vmaj.$_fb_vmin"

    _fb_orig_hi="$(_fb_read_hex_file "$_fb_work/tail.bin" 4044 4)"
    [ "$_fb_orig_hi" = "00000000" ] || abort "FixBoot: AVB original_image_size out of range"
    _fb_orig_sz="$(_fb_u32_be_to_dec "$(_fb_read_hex_file "$_fb_work/tail.bin" 4048 4)")"
    _fb_max_orig=$(( _fb_part_size - _fb_avb_size ))
    [ "$_fb_orig_sz" -ge "$_fb_sv2_size" ] && [ "$_fb_orig_sz" -le "$_fb_max_orig" ] || \
      abort "FixBoot: invalid AVB original_image_size $_fb_orig_sz"

    _fb_chk_off=$(( _fb_orig_sz - _fb_sv2_size ))
    _fb_cur_sv2="$(_fb_read_hex_part "$_fb_dev" "$_fb_chk_off" 11)"
    if [ "$_fb_orig_sz" -ge "$(( _fb_actual_sz + _fb_sv2_size ))" ] && [ "$_fb_cur_sv2" = "$_fb_sv2_magic" ]; then
      ui_print "- SignerVer02 already present; no extra write needed."
      rm -f "$_fb_work/hdr.bin" "$_fb_work/tail.bin" "$_fb_work/tail_new.bin" \
        "$_fb_work/sv2.bin" "$_fb_work/blk.bin" "$_fb_work/blk_new.bin"
      return 0
    fi

    _fb_space=$(( _fb_max_orig - _fb_orig_sz ))
    if [ "$_fb_orig_sz" -ge "$_fb_actual_sz" ] && \
       [ "$_fb_space" -ge "$_fb_sv2_size" ] && \
       _fb_range_is_zero "$_fb_dev" "$_fb_orig_sz" "$_fb_sv2_size"; then
      ui_print "  [*] Adding SignerVer02 magic & updating AVB footer..."
      _fb_patch_range_aligned "$_fb_dev" "$_fb_orig_sz" "$_fb_work/sv2.bin" "$_fb_sv2_size" "$_fb_work"

      # Re-read last block in case SignerVer02 patch overlapped the final 4 KiB block
      dd if="$_fb_dev" of="$_fb_work/tail.bin" bs=4096 skip="$_fb_last_blk" count=1 2>/dev/null || \
        abort "FixBoot: failed re-reading boot partition tail"

      _fb_orig_new=$(( _fb_orig_sz + _fb_sv2_size ))
      {
        dd if="$_fb_work/tail.bin" bs=1 count=4044 2>/dev/null
        _fb_emit_u32_be 0
        _fb_emit_u32_be "$_fb_orig_new"
        dd if="$_fb_work/tail.bin" bs=1 skip=4052 count=44 2>/dev/null
      } > "$_fb_work/tail_new.bin"
      _fb_write_4k_block "$_fb_dev" "$_fb_last_blk" "$_fb_work/tail_new.bin"
    else
      # Stale/smaller AVB footer or non-zero target slot: place SignerVer02 safely at partition tail
      ui_print "  [*] Relocating SignerVer02 to partition tail (avoids overwriting new image)..."
      [ "$_fb_actual_sz" -le "$(( _fb_max_orig - _fb_sv2_size ))" ] || \
        abort "FixBoot: new boot image ($_fb_actual_sz bytes) leaves no space for SignerVer02"
      _fb_nz="$(dd if="$_fb_work/tail.bin" bs=1 skip=3520 count=512 2>/dev/null | tr -d '\000' | wc -c | tr -d ' \n\r\t')"
      [ "${_fb_nz:-1}" -eq 0 ] || abort "FixBoot: partition tail slot is not zero-padded"
      _fb_orig_new="$_fb_max_orig"
      {
        dd if="$_fb_work/tail.bin" bs=1 count=3520 2>/dev/null
        cat "$_fb_work/sv2.bin"
        dd if="$_fb_work/tail.bin" bs=1 skip=4032 count=12 2>/dev/null
        _fb_emit_u32_be 0
        _fb_emit_u32_be "$_fb_orig_new"
        dd if="$_fb_work/tail.bin" bs=1 skip=4052 count=44 2>/dev/null
      } > "$_fb_work/tail_new.bin"
      _fb_write_4k_block "$_fb_dev" "$_fb_last_blk" "$_fb_work/tail_new.bin"
    fi
  fi

  # Post-write verification
  dd if="$_fb_dev" of="$_fb_work/tail.bin" bs=4096 skip="$_fb_last_blk" count=1 2>/dev/null || \
    abort "FixBoot: failed verifying boot partition tail"
  [ "$(_fb_read_hex_file "$_fb_work/tail.bin" 4032 4)" = "$_fb_avb_magic" ] || \
    abort "FixBoot: AVB footer verification failed"
  _fb_ver_orig="$(_fb_u32_be_to_dec "$(_fb_read_hex_file "$_fb_work/tail.bin" 4048 4)")"
  _fb_ver_off=$(( _fb_ver_orig - _fb_sv2_size ))
  [ "$(_fb_read_hex_part "$_fb_dev" "$_fb_ver_off" 11)" = "$_fb_sv2_magic" ] || \
    abort "FixBoot: SignerVer02 verification failed"

  sync
  rm -f "$_fb_work/hdr.bin" "$_fb_work/tail.bin" "$_fb_work/tail_new.bin" \
    "$_fb_work/sv2.bin" "$_fb_work/blk.bin" "$_fb_work/blk_new.bin"
  ui_print "- FixBoot applied and verified automatically!"
}

# Install universal A20s boot helpers (FBE-disabled Keymaster HMAC + runtime tuning)
a20s_install_boot_helpers() {
  if [ ! -d /data/adb ] || [ ! -w /data/adb ]; then
    ui_print "- Skipping A20s boot helpers (/data/adb not writable in recovery)."
    return 0
  fi
  mkdir -p /data/adb/post-fs-data.d /data/adb/service.d
  cat << 'EOF' > /data/adb/post-fs-data.d/15-cnss-sepolicy.sh
#!/system/bin/sh
# Stock A20s vendor_sepolicy.cil omits wifi_vendor_wpa_socket rules for wcnss_service.
# Without them, cnss-daemon fails bind(/data/vendor/wifi/sockets/cnss_user_server),
# clobbers errno to 0 while storing a closed fd that liblog reuses for /dev/pmsg0,
# and spins poll() at ~42% CPU with millions of SELinux AVC denials.
KSUD=""
if [ -x /data/adb/ksud ]; then
  KSUD=/data/adb/ksud
elif command -v ksud >/dev/null 2>&1; then
  KSUD="$(command -v ksud)"
fi
[ -n "$KSUD" ] || exit 0
"$KSUD" sepolicy patch "allow wcnss_service wifi_vendor_wpa_socket dir { search write add_name remove_name getattr open read }" >/dev/null 2>&1 || true
"$KSUD" sepolicy patch "allow wcnss_service wifi_vendor_wpa_socket sock_file { create unlink getattr setattr read write }" >/dev/null 2>&1 || true
EOF
  chmod 0755 /data/adb/post-fs-data.d/15-cnss-sepolicy.sh
  chown 0:0 /data/adb/post-fs-data.d/15-cnss-sepolicy.sh 2>/dev/null || true
  chcon u:object_r:adb_data_file:s0 /data/adb/post-fs-data.d/15-cnss-sepolicy.sh 2>/dev/null || true
  cat << 'EOF' > /data/adb/service.d/10-keymaster-hmac.sh
#!/system/bin/sh
# Only needed when FBE encryption is disabled (ro.crypto.state != encrypted);
# otherwise vold performs Keymaster 4.0 HMAC key agreement during boot.
[ "$(getprop ro.crypto.state)" = "encrypted" ] && exit 0
_km_ready=0
i=0
while [ $i -lt 30 ]; do
  if pidof android.hardware.keymaster@4.0-service-qti >/dev/null 2>&1; then
    _km_ready=1
    break
  fi
  if ps -A 2>/dev/null | grep -q 'keymaster@'; then
    _km_ready=1
    break
  fi
  sleep 1
  i=$((i + 1))
done
[ "$_km_ready" -eq 1 ] || exit 0
if [ -x /system/bin/wait_for_keymaster ]; then
  if /system/bin/wait_for_keymaster >/dev/null 2>&1; then
    if [ -n "$(getprop init.svc.vendor.fps_hal)" ]; then
      stop vendor.fps_hal
      sleep 1
      start vendor.fps_hal
    fi
    if [ -n "$(getprop init.svc.vendor.faces_hal)" ]; then
      stop vendor.faces_hal
      sleep 1
      start vendor.faces_hal
    fi
  fi
fi
EOF
  chmod 0755 /data/adb/service.d/10-keymaster-hmac.sh
  chown 0:0 /data/adb/service.d/10-keymaster-hmac.sh 2>/dev/null || true
  chcon u:object_r:adb_data_file:s0 /data/adb/service.d/10-keymaster-hmac.sh 2>/dev/null || true
  cat << 'EOF' > /data/adb/service.d/99-a20s-tune.sh
#!/system/bin/sh
# Universal A20s runtime tuning (BBR + FQ, noop I/O, ZRAM-friendly VM)
i=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ $i -lt 90 ]; do
  sleep 1
  i=$((i + 1))
done
sleep 3
_avail_cc=""
[ -r /proc/sys/net/ipv4/tcp_available_congestion_control ] && \
  _avail_cc=" $(cat /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null) "
case "$_avail_cc" in
  *" bbr "*)
    [ -w /proc/sys/net/core/default_qdisc ] && echo fq > /proc/sys/net/core/default_qdisc 2>/dev/null
    [ -w /proc/sys/net/ipv4/tcp_congestion_control ] && echo bbr > /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null
    ;;
esac
if [ -w /sys/block/mmcblk0/queue/scheduler ]; then
  echo noop > /sys/block/mmcblk0/queue/scheduler 2>/dev/null
fi
if [ -w /sys/block/mmcblk0/queue/read_ahead_kb ]; then
  echo 128 > /sys/block/mmcblk0/queue/read_ahead_kb 2>/dev/null
fi
[ -w /sys/block/mmcblk0/queue/iostats ] && echo 0 > /sys/block/mmcblk0/queue/iostats 2>/dev/null
[ -w /sys/block/mmcblk0/queue/add_random ] && echo 0 > /sys/block/mmcblk0/queue/add_random 2>/dev/null
[ -w /proc/sys/vm/swappiness ] && echo 100 > /proc/sys/vm/swappiness 2>/dev/null
[ -w /proc/sys/vm/vfs_cache_pressure ] && echo 80 > /proc/sys/vm/vfs_cache_pressure 2>/dev/null
[ -w /proc/sys/vm/page-cluster ] && echo 0 > /proc/sys/vm/page-cluster 2>/dev/null
[ -w /proc/sys/vm/watermark_scale_factor ] && echo 50 > /proc/sys/vm/watermark_scale_factor 2>/dev/null
EOF
  chmod 0755 /data/adb/service.d/99-a20s-tune.sh
  chown 0:0 /data/adb/service.d/99-a20s-tune.sh 2>/dev/null || true
  chcon u:object_r:adb_data_file:s0 /data/adb/service.d/99-a20s-tune.sh 2>/dev/null || true
  ui_print "- Installed universal A20s boot helpers (Keymaster HMAC + CNSS sepolicy + tuning)."
}

_a20s_volkey_choice() {
  if ! command -v getevent >/dev/null 2>&1; then
    return 0
  fi
  _ev_tmp="$AKHOME/.volkey_ev"
  : > "$_ev_tmp"
  getevent -l > "$_ev_tmp" 2>/dev/null &
  _ev_pid=$!
  _ev_rc=0
  _ev_i=0
  while [ "$_ev_i" -lt 5 ]; do
    if grep -q "KEY_VOLUMEUP.*DOWN" "$_ev_tmp" 2>/dev/null; then
      _ev_rc=0
      break
    fi
    if grep -q "KEY_VOLUMEDOWN.*DOWN" "$_ev_tmp" 2>/dev/null; then
      _ev_rc=1
      break
    fi
    sleep 1
    _ev_i=$((_ev_i + 1))
  done
  kill "$_ev_pid" 2>/dev/null || true
  wait "$_ev_pid" 2>/dev/null || true
  rm -f "$_ev_tmp"
  return "$_ev_rc"
}

_a20s_strip_cmdline_param() {
  _scp_key="$1"
  if [ -f "$SPLITIMG/cmdline.txt" ]; then
    sed -i -e "s;${_scp_key}=[^ ]*;;g" -e 's;^[ \t]*;;' -e 's;  *; ;g' -e 's;[ \t]*$;;' "$SPLITIMG/cmdline.txt"
  elif [ -f "$SPLITIMG/header" ]; then
    _scp_line="$(grep "^cmdline=" "$SPLITIMG/header" | cut -d= -f2- | sed -e "s;${_scp_key}=[^ ]*;;g" -e 's;^[ \t]*;;' -e 's;  *; ;g' -e 's;[ \t]*$;;')"
    sed -i "s|^cmdline=.*|cmdline=${_scp_line}|" "$SPLITIMG/header"
  fi
}

a20s_check_emmc_health() {
  _lt_path="/sys/block/mmcblk0/device/life_time"
  _eol_path="/sys/block/mmcblk0/device/pre_eol_info"
  [ -r "$_lt_path" ] || [ -r "$_eol_path" ] || return 0

  _lt_raw="$(cat "$_lt_path" 2>/dev/null | tr -s ' \t' ' ' | sed 's/^ //; s/ $//')"
  _eol_raw="$(cat "$_eol_path" 2>/dev/null | tr -d ' \r\n\t')"

  _lt_a_hex=""; _lt_b_hex=""
  read -r _lt_a_hex _lt_b_hex _lt_rest << EOF
$_lt_raw
EOF
  _lt_a_hex="${_lt_a_hex#0x}"; _lt_a_hex="${_lt_a_hex#0X}"
  _lt_b_hex="${_lt_b_hex#0x}"; _lt_b_hex="${_lt_b_hex#0X}"
  _eol_hex="${_eol_raw#0x}"; _eol_hex="${_eol_hex#0X}"

  _lt_a=0; _lt_b=0; _eol=0
  case "$_lt_a_hex" in ""|*[!0-9a-fA-F]*) ;; *) _lt_a=$(( 0x$_lt_a_hex )) ;; esac
  case "$_lt_b_hex" in ""|*[!0-9a-fA-F]*) ;; *) _lt_b=$(( 0x$_lt_b_hex )) ;; esac
  case "$_eol_hex" in ""|*[!0-9a-fA-F]*) ;; *) _eol=$(( 0x$_eol_hex )) ;; esac

  ui_print " "
  if [ "$_lt_a" -ge 11 ] || [ "$_lt_b" -ge 11 ] || [ "$_eol" -ge 3 ]; then
    ui_print "=========================================="
    ui_print " [!] eMMC HEALTH WARNING (JEDEC >100%)"
    ui_print "     life_time: ${_lt_raw:-n/a} | pre_eol: ${_eol_raw:-n/a}"
    ui_print "     eMMC exceeded estimated lifetime."
    ui_print "     Recommended: disable CMDQ to prevent"
    ui_print "     page-cache corruption & bootloops."
    ui_print " "
    ui_print " [Vol UP]   = YES - Disable CMDQ (Default)"
    ui_print " [Vol DOWN] = NO  - Keep CMDQ enabled"
    ui_print " Auto-selecting YES in 5 seconds..."
    ui_print "=========================================="
    if _a20s_volkey_choice; then
      ui_print "-> Selected: YES (Auto-Protect active: CMDQ disabled)."
      _a20s_strip_cmdline_param "mmc_core.force_cmdq"
    else
      ui_print "-> Selected: NO (User override: keeping CMDQ enabled)."
      _a20s_strip_cmdline_param "sdhci_msm.nocmdq"
      patch_cmdline "mmc_core.force_cmdq" "mmc_core.force_cmdq=1"
    fi
  else
    ui_print "- eMMC health OK (life_time: ${_lt_raw:-n/a}, pre_eol: ${_eol_raw:-n/a}) - CMDQ active."
  fi
}

# boot install
# Use split_boot & flash_boot to skip ramdisk unpack/repack for SAR / non-ramdisk boot image
ui_print "- Target boot partition: $BLOCK";
a20s_precheck_boot "$BLOCK" "$AKHOME";
split_boot;
a20s_check_emmc_health;
flash_boot;

# Free AK3 temp files before running in-place SignerVer02 / AVB footer fix
rm -rf "$AKHOME/boot.img" "$AKHOME/boot-new.img" "$AKHOME/split_img" "$AKHOME/Image.gz-dtb";

ui_print " ";
ui_print "- Checking Samsung Secure Check Fail fix (SignerVer02)...";
a20s_fix_boot_image "$BLOCK" "$AKHOME";
a20s_install_boot_helpers;
## end boot install
