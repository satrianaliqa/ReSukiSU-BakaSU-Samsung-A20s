#!/system/bin/sh
# BakaSU / KernelSU Module service.sh
# Hanya dijalankan saat modul ENABLED di aplikasi manager.

MODDIR="${0%/*}"
UPDATER="$MODDIR/kernel-updater.sh"

if [ -x "$UPDATER" ]; then
    nohup /system/bin/sh "$UPDATER" daemon >/dev/null 2>&1 &
fi
