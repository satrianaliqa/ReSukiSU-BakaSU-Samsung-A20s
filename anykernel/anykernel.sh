#!/bin/bash
### AnyKernel3 Ramdisk Mod Script
## osm0sis @ xda-developers
## Smart A20s installer with automatic Secure Check Fail (SignerVer02) fixer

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
supported.versions=
supported.patchlevels=
supported.vendorpatchlevels=
'; } # end properties

### AnyKernel install
## boot files attributes
boot_attributes() {
set_perm_recursive 0 0 755 644 $RAMDISK/*;
set_perm_recursive 0 0 750 750 $RAMDISK/init* $RAMDISK/sbin;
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

block="$BLOCK";
is_slot_device=0;
ramdisk_compression=auto;
patch_vbmeta_flag=auto;
no_block_display=0;

IS_SLOT_DEVICE=0;
RAMDISK_COMPRESSION=auto;
PATCH_VBMETA_FLAG=auto;
NO_BLOCK_DISPLAY=0;

# import functions/variables and setup patching - see for reference (DO NOT REMOVE)
. tools/ak3-core.sh;

# boot install
# Use split_boot & flash_boot to skip ramdisk unpack/repack for SAR / non-ramdisk boot image
ui_print "- Target boot partition: $BLOCK";
split_boot;
flash_boot;

# Smart SignerVer02 / AVB footer fixer (replaces separate FixBootImage.zip)
FIXBOOT="$BIN/fixbootableimage";
if [ -f "$FIXBOOT" ]; then
  chmod 755 "$FIXBOOT";
  ui_print " ";
  ui_print "- Checking Samsung Secure Check Fail fix (SignerVer02)...";

  # Free split_boot copy before dumping the flashed partition for verification
  rm -f "$AKHOME/boot.img" "$AKHOME/new-boot.img";

  TMP_BOOT="$AKHOME/a20s_boot_fix.img";
  FIXBOOT_LOG="$AKHOME/fixboot.log";

  dd if="$BLOCK" of="$TMP_BOOT" bs=512K || abort "Failed to dump $BLOCK for fixboot check";

  "$FIXBOOT" "$TMP_BOOT" > "$FIXBOOT_LOG" 2>&1;
  fb_rc=$?;
  while IFS= read -r line || [ -n "$line" ]; do
    [ -n "$line" ] && ui_print "  [*] $line";
  done < "$FIXBOOT_LOG";

  if [ "$fb_rc" -ne 0 ]; then
    rm -f "$TMP_BOOT" "$FIXBOOT_LOG";
    abort "fixbootableimage failed (exit $fb_rc)";
  fi

  if grep -qi "already present" "$FIXBOOT_LOG"; then
    ui_print "- SignerVer02 already present; no extra write needed.";
  else
    ui_print "- Writing SignerVer02-fixed boot image to $BLOCK...";
    dd if="$TMP_BOOT" of="$BLOCK" bs=512K || {
      rm -f "$TMP_BOOT" "$FIXBOOT_LOG";
      abort "Failed to flash fixed boot image to $BLOCK";
    };
    sync;
    ui_print "- FixBoot applied automatically!";
  fi

  rm -f "$TMP_BOOT" "$FIXBOOT_LOG";
else
  ui_print "[!] WARNING: tools/fixbootableimage missing; flash FixBootImage.zip manually if needed.";
fi
## end boot install
