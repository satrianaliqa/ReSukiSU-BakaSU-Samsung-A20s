#!/system/bin/sh
# Set permission executable untuk script modul
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/action.sh" 0 0 0755
set_perm "$MODPATH/kernel-updater.sh" 0 0 0755
set_perm "$MODPATH/uninstall.sh" 0 0 0755
set_perm_recursive "$MODPATH/webroot" 0 0 0755 0644

STATE_DIR="/data/adb/kernel-updater"
mkdir -p "$STATE_DIR"

# Simpan versi modul yang baru terpasang (state kernel lama tetap dipertahankan)
_mver="$(grep -m1 '^version=' "$MODPATH/module.prop" 2>/dev/null | cut -d= -f2- | tr -d '\r\n')"
_mcode="$(grep -m1 '^versionCode=' "$MODPATH/module.prop" 2>/dev/null | cut -d= -f2- | tr -d '\r\n')"
[ -n "$_mver" ] && printf '%s\n' "$_mver" > "$STATE_DIR/installed_module_version"
[ -n "$_mcode" ] && printf '%s\n' "$_mcode" > "$STATE_DIR/installed_module_code"

ui_print "- A20s Smart Kernel Updater ${_mver:-v2.0.0} terpasang!"
ui_print "- Mode: Notify-Only (tidak akan auto-reboot/auto-flash)."
ui_print "- Ketuk notifikasi atau tombol Action di BakaSU Manager untuk membuka UI."
ui_print "- Data & state tersimpan di /data/adb/kernel-updater/"
