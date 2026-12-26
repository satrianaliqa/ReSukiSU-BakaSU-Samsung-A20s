#!/system/bin/sh
# Bersihkan daemon & state saat modul di-uninstall dari manager
STATE_DIR="/data/adb/kernel-updater"
if [ -f "$STATE_DIR/daemon.pid" ]; then
    _pid="$(cat "$STATE_DIR/daemon.pid" 2>/dev/null | tr -d '\r\n')"
    if [ -n "$_pid" ] && kill -0 "$_pid" 2>/dev/null; then
        kill "$_pid" 2>/dev/null
    fi
fi
rm -rf "$STATE_DIR"
