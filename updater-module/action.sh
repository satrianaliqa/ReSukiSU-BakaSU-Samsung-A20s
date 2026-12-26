#!/system/bin/sh
# BakaSU / KernelSU Module action.sh
# Membuka Manager WebUI di dalam BakaSU Manager.

MODID="a20s-kernel-updater"
if command -v am >/dev/null 2>&1; then
    if am start -a android.intent.action.VIEW -d "ksu://webui/$MODID" >/dev/null 2>&1; then
        echo "Membuka A20s Smart Kernel Updater WebUI..."
        exit 0
    fi
fi

# Fallback ringkas jika dijalankan tanpa GUI
MODDIR="${0%/*}"
if [ -x "$MODDIR/kernel-updater.sh" ]; then
    /system/bin/sh "$MODDIR/kernel-updater.sh" status
fi
