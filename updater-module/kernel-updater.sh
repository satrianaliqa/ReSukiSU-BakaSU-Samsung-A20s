#!/system/bin/sh
# ==============================================================================
# A20s Smart Kernel Updater v2.1.0 (Notify-Only + WebUI + Self-Update)
# Pure /system/bin/sh — NO Termux, Python, or jq required.
# Repo: satrianaliqa/ReSukiSU-BakaSU-Samsung-A20s
# ==============================================================================

REPO="satrianaliqa/ReSukiSU-BakaSU-Samsung-A20s"
API_URL="https://api.github.com/repos/$REPO/releases/latest"
UA="A20s-Kernel-Updater/2.1"
MODID="a20s-kernel-updater"
MODDIR="${0%/*}"
MODULE_PROP="$MODDIR/module.prop"
KERNEL_ASSET_REGEX='^Samsung-A20s-.*-flash[.]zip$'
MODULE_ASSET_NAME="A20s-Smart-Kernel-Updater-module.zip"
KSUD_BIN="/data/adb/ksud"

# Paths (100% di /data/adb, tidak menyentuh /sdcard)
STATE_DIR="/data/adb/kernel-updater"
KERNEL_ZIP="$STATE_DIR/kernel-update.zip"
KERNEL_PART="$STATE_DIR/kernel-update.zip.part"
KERNEL_DONE="$STATE_DIR/kernel-update.zip.done"
MODULE_ZIP="$STATE_DIR/module-update.zip"
MODULE_PART="$STATE_DIR/module-update.zip.part"
ORS="/cache/recovery/openrecoveryscript"

LOG_FILE="$STATE_DIR/updater.log"
PID_FILE="$STATE_DIR/daemon.pid"
INSTALLED_FILE="$STATE_DIR/installed_version"
VERIFY_FILE="$STATE_DIR/verifying_version"
SKIPPED_FILE="$STATE_DIR/skipped_versions"
SNOOZE_FILE="$STATE_DIR/snooze_until"
LAST_CHECK_FILE="$STATE_DIR/last_check"
LAST_NOTIFIED_FILE="$STATE_DIR/last_notified"
JSON_CACHE="$STATE_DIR/latest_release.json"
WHATS_NEW_FILE="$STATE_DIR/latest_whats_new.txt"
MOD_VER_FILE="$STATE_DIR/installed_module_version"
MOD_CODE_FILE="$STATE_DIR/installed_module_code"

# Timing
CHECK_INTERVAL=86400   # Cek GitHub API setiap 24 jam
SNOOZE_SECONDS=86400   # Remind Later = tunda notifikasi 24 jam
LOG_MAX_BYTES=262144   # Rotasi log (~256 KB)

# ==============================================================================
# Helper Functions
# ==============================================================================

init_dirs() {
    mkdir -p "$STATE_DIR"
}

log() {
    local ts msg sz
    ts="$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || echo 'unknown')"
    msg="[$ts] $1"
    echo "$msg"
    mkdir -p "$STATE_DIR"
    echo "$msg" >> "$LOG_FILE"
    if [ -f "$LOG_FILE" ]; then
        sz="$(wc -c < "$LOG_FILE" 2>/dev/null || echo 0)"
        if [ "$sz" -gt "$LOG_MAX_BYTES" ]; then
            tail -n 300 "$LOG_FILE" > "${LOG_FILE}.tmp" && mv "${LOG_FILE}.tmp" "$LOG_FILE"
        fi
    fi
}

read_file() {
    [ -f "$1" ] && tr -d '\r\n' < "$1" 2>/dev/null
}

write_file() {
    mkdir -p "$STATE_DIR"
    printf '%s\n' "$2" > "$1"
}

get_prop_val() {
    local file="$1" key="$2"
    [ -f "$file" ] || return 0
    grep -m1 "^${key}=" "$file" 2>/dev/null | cut -d= -f2- | tr -d '\r\n'
}

get_installed_module_ver() {
    local v
    v="$(get_prop_val "$MODULE_PROP" "version")"
    [ -z "$v" ] && v="$(read_file "$MOD_VER_FILE")"
    [ -z "$v" ] && v="v0.0.0"
    echo "$v"
}

get_installed_module_code() {
    local c
    c="$(get_prop_val "$MODULE_PROP" "versionCode")"
    [ -z "$c" ] && c="$(read_file "$MOD_CODE_FILE")"
    case "$c" in
        ''|*[!0-9]*) c=0 ;;
    esac
    echo "$c"
}

is_skipped() {
    local id="$1"
    [ -n "$id" ] && [ -f "$SKIPPED_FILE" ] && grep -Fxq "$id" "$SKIPPED_FILE" 2>/dev/null
}

mark_skipped() {
    local id="$1"
    [ -z "$id" ] && return 1
    if ! is_skipped "$id"; then
        mkdir -p "$STATE_DIR"
        printf '%s\n' "$id" >> "$SKIPPED_FILE"
    fi
}

clear_skipped() {
    rm -f "$SKIPPED_FILE"
}

is_snoozed() {
    local now until
    now="$(date +%s 2>/dev/null || echo 0)"
    until="$(read_file "$SNOOZE_FILE")"
    case "$until" in
        ''|*[!0-9]*) return 1 ;;
    esac
    [ "$now" -lt "$until" ]
}

set_snooze() {
    local secs="${1:-$SNOOZE_SECONDS}" now until
    case "$secs" in
        ''|*[!0-9]*) secs="$SNOOZE_SECONDS" ;;
    esac
    now="$(date +%s 2>/dev/null || echo 0)"
    until=$((now + secs))
    write_file "$SNOOZE_FILE" "$until"
    rm -f "$LAST_NOTIFIED_FILE"
    log "[SNOOZE] Notifikasi ditunda selama ${secs}s (sampai epoch $until)."
}

clear_snooze() {
    rm -f "$SNOOZE_FILE"
}

json_escape() {
    awk '{
        gsub(/\\/, "\\\\");
        gsub(/"/, "\\\"");
        gsub(/\t/, "\\t");
        gsub(/\r/, "");
        if (NR > 1) printf "\\n";
        printf "%s", $0;
    }'
}

# ==============================================================================
# GitHub Release Fetcher & Parser (Pure awk/sed — works on compact/pretty JSON)
# ==============================================================================

fetch_latest_release() {
    init_dirs
    local tmp="${JSON_CACHE}.tmp"
    rm -f "$tmp"
    if ! curl -fsSL --connect-timeout 15 --max-time 45 \
        -H "User-Agent: $UA" \
        -H "Accept: application/vnd.github+json" \
        "$API_URL" -o "$tmp" 2>/dev/null; then
        rm -f "$tmp"
        return 1
    fi
    if [ ! -s "$tmp" ]; then
        rm -f "$tmp"
        return 1
    fi
    mv -f "$tmp" "$JSON_CACHE"
    write_file "$LAST_CHECK_FILE" "$(date +%s 2>/dev/null || echo 0)"
    return 0
}

parse_tag_name() {
    [ -f "$JSON_CACHE" ] || return 0
    awk '
    match($0, /"tag_name"[[:space:]]*:[[:space:]]*"[^"]*"/) {
        s = substr($0, RSTART, RLENGTH)
        sub(/^"tag_name"[[:space:]]*:[[:space:]]*"/, "", s)
        sub(/"$/, "", s)
        print s
        exit
    }' "$JSON_CACHE"
}

parse_published_at() {
    [ -f "$JSON_CACHE" ] || return 0
    awk '
    match($0, /"published_at"[[:space:]]*:[[:space:]]*"[^"]*"/) {
        s = substr($0, RSTART, RLENGTH)
        sub(/^"published_at"[[:space:]]*:[[:space:]]*"/, "", s)
        sub(/"$/, "", s)
        print s
        exit
    }' "$JSON_CACHE"
}

# Parse release body (decodes JSON escapes \r\n, \n, \", \\)
parse_release_body() {
    [ -f "$JSON_CACHE" ] || return 0
    awk '
    {
        if (in_body == 0) {
            if (match($0, /"body"[[:space:]]*:[[:space:]]*"/)) {
                rest = substr($0, RSTART + RLENGTH)
                in_body = 1
            } else {
                next
            }
        } else {
            rest = $0
        }
        out = ""
        n = length(rest)
        for (i = 1; i <= n; i++) {
            c = substr(rest, i, 1)
            if (c == "\\") {
                i++
                if (i > n) break
                e = substr(rest, i, 1)
                if (e == "n") out = out "\n"
                else if (e == "r") continue
                else if (e == "t") out = out "\t"
                else if (e == "\"") out = out "\""
                else if (e == "\\") out = out "\\"
                else if (e == "/") out = out "/"
                else out = out e
            } else if (c == "\"") {
                printf "%s", out
                exit
            } else {
                out = out c
            }
        }
        printf "%s", out
    }' "$JSON_CACHE"
}

# Extract only "## Whats New?" section from release body
parse_whats_new() {
    local body
    body="$(parse_release_body)"
    [ -z "$body" ] && return 0
    printf '%s\n' "$body" | awk '
    BEGIN { found = 0 }
    /^##[[:space:]]+Whats[[:space:]]+New\??[[:space:]]*$/ { found = 1; next }
    /^##[[:space:]]+/ && found { exit }
    /^---[[:space:]]*$/ && found { exit }
    found { print }
    ' | sed '/./,$!d'
}

# Parse release asset by regex on name.
# Works reliably on both pretty-printed and compact single-line GitHub JSON.
# Prints: "<name>|<size>|<sha256_or_empty>|<browser_download_url>"
parse_asset() {
    local pattern="$1"
    [ -f "$JSON_CACHE" ] || return 0
    tr -d '\r\n' < "$JSON_CACHE" | \
        sed -E 's/\}[[:space:]]*,[[:space:]]*\{/}\n{/g; s/"assets"[[:space:]]*:[[:space:]]*\[/\n"assets":[\n/g; s/\][[:space:]]*,/\n],\n/g' | \
        awk -v pat="$pattern" '
        /^[[:space:]]*\{/ && /"browser_download_url"[[:space:]]*:/ {
            name = ""; size = ""; digest = ""; url = ""
            if (match($0, /"name"[[:space:]]*:[[:space:]]*"[^"]*"/)) {
                s = substr($0, RSTART, RLENGTH)
                sub(/^"name"[[:space:]]*:[[:space:]]*"/, "", s)
                sub(/"$/, "", s)
                name = s
            }
            if (name == "" || name !~ pat) next
            if (match($0, /"size"[[:space:]]*:[[:space:]]*[0-9]+/)) {
                s = substr($0, RSTART, RLENGTH)
                sub(/^"size"[[:space:]]*:[[:space:]]*/, "", s)
                size = s
            }
            if (match($0, /"digest"[[:space:]]*:[[:space:]]*"[^"]*"/)) {
                s = substr($0, RSTART, RLENGTH)
                sub(/^"digest"[[:space:]]*:[[:space:]]*"/, "", s)
                sub(/"$/, "", s)
                sub(/^sha256:/, "", s)
                digest = s
            }
            if (match($0, /"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*"/)) {
                s = substr($0, RSTART, RLENGTH)
                sub(/^"browser_download_url"[[:space:]]*:[[:space:]]*"/, "", s)
                sub(/"$/, "", s)
                url = s
            }
            if (url != "") {
                print name "|" size "|" digest "|" url
                exit
            }
        }'
}

# Extract latest updater module version & versionCode from release body line:
#   - **`A20s-Smart-Kernel-Updater-module.zip`** ... (`v2.0.0`, code `200`) ...
parse_latest_module_meta() {
    LATEST_MOD_VER=""
    LATEST_MOD_CODE="0"
    local line
    line="$(parse_release_body | grep -m1 "$MODULE_ASSET_NAME" 2>/dev/null)"
    [ -z "$line" ] && return 0
    LATEST_MOD_VER="$(printf '%s\n' "$line" | sed -nE 's/.*`(v[0-9]+\.[0-9]+\.[0-9]+)`.*/\1/p' | head -n 1)"
    LATEST_MOD_CODE="$(printf '%s\n' "$line" | sed -nE 's/.*code[[:space:]]+`([0-9]+)`.*/\1/p' | head -n 1)"
    [ -z "$LATEST_MOD_CODE" ] && LATEST_MOD_CODE="0"
}

# Read embedded kernel version & short SHA from /proc/version
# Example: (builder@a20s-1.0.101-g94d888e3) -> RUNNING_VER="1.0.101" RUNNING_SHA="94d888e3"
get_running_kernel_id() {
    RUNNING_VER=""
    RUNNING_SHA=""
    local parsed
    parsed="$(sed -nE 's/.*a20s-([0-9]+\.[0-9]+\.[0-9]+)-g([0-9a-f]{7,}).*/\1 \2/p' /proc/version 2>/dev/null | head -n 1)"
    if [ -n "$parsed" ]; then
        RUNNING_VER="$(echo "$parsed" | awk '{print $1}')"
        RUNNING_SHA="$(echo "$parsed" | awk '{print $2}')"
    fi
}

get_battery_info() {
    local dump ac usb wl
    dump="$(dumpsys battery 2>/dev/null)"
    BAT_LEVEL="$(printf '%s\n' "$dump" | awk '/^[[:space:]]*level:/ { print $2; exit }')"
    BAT_TEMP="$(printf '%s\n' "$dump" | awk '/^[[:space:]]*temperature:/ { print $2; exit }')"
    ac="$(printf '%s\n' "$dump" | awk '/AC powered:/ { print $3; exit }')"
    usb="$(printf '%s\n' "$dump" | awk '/USB powered:/ { print $3; exit }')"
    wl="$(printf '%s\n' "$dump" | awk '/Wireless powered:/ { print $3; exit }')"
    if [ "$ac" = "true" ] || [ "$usb" = "true" ] || [ "$wl" = "true" ]; then
        BAT_CHARGING=1
    else
        BAT_CHARGING=0
    fi
    [ -z "$BAT_LEVEL" ] && BAT_LEVEL=0
    [ -z "$BAT_TEMP" ] && BAT_TEMP=0
}

# Evaluate cached release metadata against current kernel & module.
# Sets globals:
#   LATEST_TAG, PUBLISHED_AT, KERNEL_ASSET_NAME/SIZE/SHA/URL, KERNEL_VERSION_ID, KERNEL_UPDATE_AVAIL
#   MOD_ASSET_NAME/SIZE/SHA/URL, LATEST_MOD_VER, LATEST_MOD_CODE, INSTALLED_MOD_VER, INSTALLED_MOD_CODE, MODULE_UPDATE_AVAIL
evaluate_updates() {
    LATEST_TAG="$(parse_tag_name)"
    PUBLISHED_AT="$(parse_published_at)"
    INSTALLED_MOD_VER="$(get_installed_module_ver)"
    INSTALLED_MOD_CODE="$(get_installed_module_code)"
    get_running_kernel_id

    local kinfo minfo
    kinfo="$(parse_asset "$KERNEL_ASSET_REGEX")"
    KERNEL_ASSET_NAME="$(echo "$kinfo" | cut -d'|' -f1)"
    KERNEL_ASSET_SIZE="$(echo "$kinfo" | cut -d'|' -f2)"
    KERNEL_ASSET_SHA="$(echo "$kinfo" | cut -d'|' -f3)"
    KERNEL_ASSET_URL="$(echo "$kinfo" | cut -d'|' -f4)"
    if [ -n "$LATEST_TAG" ] && [ -n "$KERNEL_ASSET_NAME" ]; then
        KERNEL_VERSION_ID="${LATEST_TAG}:${KERNEL_ASSET_NAME}"
    else
        KERNEL_VERSION_ID=""
    fi

    KERNEL_UPDATE_AVAIL=0
    if [ -n "$KERNEL_VERSION_ID" ] && [ -n "$KERNEL_ASSET_URL" ]; then
        local tag_ver="${LATEST_TAG#v}"
        if [ -n "$RUNNING_VER" ] && [ -n "$RUNNING_SHA" ] && \
           [ "$RUNNING_VER" = "$tag_ver" ] && \
           printf '%s' "$KERNEL_ASSET_NAME" | grep -q "$RUNNING_SHA"; then
            KERNEL_UPDATE_AVAIL=0
            write_file "$INSTALLED_FILE" "$KERNEL_VERSION_ID"
        elif [ "$KERNEL_VERSION_ID" = "$(read_file "$INSTALLED_FILE")" ]; then
            KERNEL_UPDATE_AVAIL=0
        else
            KERNEL_UPDATE_AVAIL=1
        fi
    fi

    minfo="$(parse_asset '^A20s-Smart-Kernel-Updater-module[.]zip$')"
    MOD_ASSET_NAME="$(echo "$minfo" | cut -d'|' -f1)"
    MOD_ASSET_SIZE="$(echo "$minfo" | cut -d'|' -f2)"
    MOD_ASSET_SHA="$(echo "$minfo" | cut -d'|' -f3)"
    MOD_ASSET_URL="$(echo "$minfo" | cut -d'|' -f4)"
    parse_latest_module_meta

    MODULE_UPDATE_AVAIL=0
    if [ -n "$MOD_ASSET_URL" ]; then
        if [ "$LATEST_MOD_CODE" -gt "$INSTALLED_MOD_CODE" ] 2>/dev/null; then
            MODULE_UPDATE_AVAIL=1
        fi
    fi
}

# ==============================================================================
# Notifications (Android 11 native cmd notification)
# ==============================================================================

send_notification() {
    local title="$1" body="$2" tag="${3:-$MODID}"
    command -v cmd >/dev/null 2>&1 || return 1
    cmd notification post \
        -t "$title" \
        -S bigtext \
        -c "activity -a android.intent.action.VIEW -d ksu://webui/$MODID" \
        "$tag" \
        "$body" >/dev/null 2>&1
}

notify_if_needed() {
    local force="${1:-0}"
    evaluate_updates

    if [ "$KERNEL_UPDATE_AVAIL" -eq 0 ] && [ "$MODULE_UPDATE_AVAIL" -eq 0 ]; then
        log "[CHECK] Kernel & updater module sudah terbaru."
        return 0
    fi

    local notify_id="" title="" msg=""
    if [ "$KERNEL_UPDATE_AVAIL" -eq 1 ] && [ "$MODULE_UPDATE_AVAIL" -eq 1 ]; then
        notify_id="${KERNEL_VERSION_ID}|mod:${LATEST_MOD_CODE}"
        title="Update Kernel ${LATEST_TAG} & Updater ${LATEST_MOD_VER}"
        msg="Tersedia kernel baru ${LATEST_TAG} dan updater ${LATEST_MOD_VER}. Ketuk untuk lihat Whats New & pilih Update / Remind Later / Skip."
    elif [ "$KERNEL_UPDATE_AVAIL" -eq 1 ]; then
        notify_id="${KERNEL_VERSION_ID}"
        title="Update Kernel A20s ${LATEST_TAG} Tersedia"
        msg="Versi aktif: ${RUNNING_VER:-legacy}. Ketuk untuk lihat Whats New & pilih Update, Remind Later, atau Skip."
    else
        notify_id="mod:${LATEST_MOD_CODE}:${LATEST_TAG}"
        title="Update A20s Kernel Updater ${LATEST_MOD_VER}"
        msg="Tersedia versi modul updater terbaru (${LATEST_MOD_VER}). Ketuk untuk membuka manager & self-update."
    fi

    if [ "$force" -ne 1 ]; then
        if is_skipped "$notify_id"; then
            log "[NOTIFY] Dilewati (user memilih Skip untuk $notify_id)."
            return 0
        fi
        if is_snoozed; then
            log "[NOTIFY] Ditunda (Remind Later aktif)."
            return 0
        fi
        if [ "$notify_id" = "$(read_file "$LAST_NOTIFIED_FILE")" ]; then
            log "[NOTIFY] Notifikasi untuk $notify_id sudah dikirim sebelumnya."
            return 0
        fi
    fi

    if send_notification "$title" "$msg" "$MODID"; then
        write_file "$LAST_NOTIFIED_FILE" "$notify_id"
        log "[NOTIFY] Terkirim: $title"
    else
        log "[NOTIFY] Gagal mengirim notifikasi Android."
        return 1
    fi
}

# ==============================================================================
# Verification Helper & Downloads
# ==============================================================================

verify_zip_integrity() {
    local path="$1" bb=""
    # Prefer busybox unzip -tq (full CRC check; Android toybox unzip lacks -t)
    for bb in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
        if [ -x "$bb" ]; then
            "$bb" unzip -tq "$path" >/dev/null 2>&1
            return $?
        fi
    done
    if unzip -tq "$path" >/dev/null 2>&1; then
        return 0
    fi
    if unzip -h 2>&1 | grep -q -- '-t'; then
        return 1
    fi
    unzip -lq "$path" >/dev/null 2>&1
}

verify_downloaded_zip() {
    local path="$1" expected_size="$2" expected_sha="$3"
    local local_size local_sha
    [ -f "$path" ] || return 1

    local_size="$(wc -c < "$path" 2>/dev/null | tr -d '[:space:]')"
    [ -z "$local_size" ] && local_size=0
    if [ -n "$expected_size" ] && [ "$expected_size" -gt 0 ] 2>/dev/null; then
        if [ "$local_size" -ne "$expected_size" ]; then
            log "[VERIFY] Ukuran tidak cocok! Expected=$expected_size Got=$local_size"
            return 1
        fi
    fi

    if ! verify_zip_integrity "$path"; then
        log "[VERIFY] File zip korup (verifikasi integritas zip gagal)."
        return 1
    fi

    if [ -n "$expected_sha" ] && command -v sha256sum >/dev/null 2>&1; then
        local_sha="$(sha256sum "$path" 2>/dev/null | awk '{print $1}')"
        if [ "$local_sha" != "$expected_sha" ]; then
            log "[VERIFY] SHA256 tidak cocok! Expected=$expected_sha Got=$local_sha"
            return 1
        fi
    fi
    return 0
}

verify_after_boot() {
    local ver expected_tag expected_ver
    ver="$(read_file "$VERIFY_FILE")"
    [ -z "$ver" ] && return 0

    expected_tag="$(echo "$ver" | cut -d: -f1)"
    expected_ver="${expected_tag#v}"
    get_running_kernel_id

    if [ -n "$RUNNING_VER" ] && [ "$RUNNING_VER" = "$expected_ver" ]; then
        log "[VERIFY] Flash sukses! Kernel aktif cocok: $RUNNING_VER ($RUNNING_SHA)"
        write_file "$INSTALLED_FILE" "$ver"
        rm -f "$VERIFY_FILE" "$LAST_NOTIFIED_FILE" "$SNOOZE_FILE"
        send_notification "Kernel ${expected_tag} Terpasang" "Boot berhasil dengan kernel ${RUNNING_VER} (${RUNNING_SHA})." "${MODID}-ok"
    else
        log "[VERIFY] Kernel aktif (${RUNNING_VER:-unknown}) tidak cocok dengan target ($expected_ver). Hapus flag verify."
        rm -f "$VERIFY_FILE"
        send_notification "Verifikasi Update Gagal" "Kernel aktif (${RUNNING_VER:-unknown}) tidak berubah ke ${expected_tag}." "${MODID}-err"
    fi
}

update_kernel() {
    init_dirs
    log "[KERNEL] Memulai pengecekan & download kernel terbaru..."
    if ! fetch_latest_release; then
        log "[KERNEL] Gagal menghubungi GitHub API."
        return 1
    fi
    evaluate_updates
    if [ -z "$KERNEL_ASSET_URL" ]; then
        log "[KERNEL] Asset *-flash.zip tidak ditemukan pada release ${LATEST_TAG:-?}."
        return 1
    fi

    local part="${KERNEL_PART}.$$"
    log "[KERNEL] Mengunduh $KERNEL_ASSET_NAME (${KERNEL_ASSET_SIZE} bytes)..."
    rm -f "$part"
    if ! curl -fsSL --connect-timeout 20 --max-time 300 \
        -H "User-Agent: $UA" \
        "$KERNEL_ASSET_URL" -o "$part"; then
        log "[KERNEL] Gagal mengunduh kernel zip."
        rm -f "$part"
        return 1
    fi

    if ! verify_downloaded_zip "$part" "$KERNEL_ASSET_SIZE" "$KERNEL_ASSET_SHA"; then
        rm -f "$part"
        return 1
    fi

    mv -f "$part" "$KERNEL_ZIP"
    chmod 644 "$KERNEL_ZIP" 2>/dev/null || true
    write_file "$VERIFY_FILE" "$KERNEL_VERSION_ID"
    clear_snooze
    log "[KERNEL] Verifikasi OK! Menulis OpenRecoveryScript ke $ORS..."

    mkdir -p /cache/recovery
    if ! cat << EOF > "$ORS"
install $KERNEL_ZIP
cmd mv $KERNEL_ZIP $KERNEL_DONE
cmd sync
cmd sleep 3
reboot system
EOF
    then
        log "[KERNEL] Gagal menulis $ORS."
        rm -f "$VERIFY_FILE"
        return 1
    fi

    if ! chmod 644 "$ORS"; then
        log "[KERNEL] Gagal chmod $ORS."
        rm -f "$VERIFY_FILE"
        return 1
    fi

    sync
    log "[KERNEL] Siap! Reboot ke TWRP untuk flash ${KERNEL_VERSION_ID}..."
    sleep 1
    reboot recovery
}

update_module() {
    init_dirs
    if [ ! -x "$KSUD_BIN" ]; then
        log "[MODULE] ksud tidak ditemukan di $KSUD_BIN."
        return 1
    fi
    log "[MODULE] Memulai pengecekan & download updater module terbaru..."
    if ! fetch_latest_release; then
        log "[MODULE] Gagal menghubungi GitHub API."
        return 1
    fi
    evaluate_updates
    if [ -z "$MOD_ASSET_URL" ]; then
        log "[MODULE] Asset $MODULE_ASSET_NAME tidak ditemukan di release ${LATEST_TAG:-?}."
        return 1
    fi

    local part="${MODULE_PART}.$$"
    log "[MODULE] Mengunduh $MOD_ASSET_NAME (${MOD_ASSET_SIZE} bytes)..."
    rm -f "$part"
    if ! curl -fsSL --connect-timeout 20 --max-time 180 \
        -H "User-Agent: $UA" \
        "$MOD_ASSET_URL" -o "$part"; then
        log "[MODULE] Gagal mengunduh modul zip."
        rm -f "$part"
        return 1
    fi

    if ! verify_downloaded_zip "$part" "$MOD_ASSET_SIZE" "$MOD_ASSET_SHA"; then
        rm -f "$part"
        return 1
    fi

    mv -f "$part" "$MODULE_ZIP"
    chmod 644 "$MODULE_ZIP" 2>/dev/null || true
    log "[MODULE] Verifikasi OK! Memasang lewat ksud module install..."
    if ! "$KSUD_BIN" module install "$MODULE_ZIP"; then
        log "[MODULE] ksud module install gagal."
        return 1
    fi

    clear_snooze
    rm -f "$LAST_NOTIFIED_FILE"
    log "[MODULE] Self-update sukses! Restart perangkat untuk mengaktifkan versi baru (${LATEST_MOD_VER:-latest})."
    return 0
}

# ==============================================================================
# Commands & WebUI JSON API
# ==============================================================================

do_check() {
    local notify="${1:-1}"
    init_dirs
    log "[CHECK] Mengecek release terbaru dari $REPO ..."
    if ! fetch_latest_release; then
        log "[CHECK] Gagal menghubungi GitHub API (offline/rate limit)."
        return 1
    fi
    parse_whats_new > "$WHATS_NEW_FILE"
    evaluate_updates
    if [ "$notify" -eq 1 ]; then
        notify_if_needed 0
    fi
    return 0
}

get_emmc_info() {
    local lt_a_hex lt_b_hex lt_rest eol_hex lt_a lt_b eol force_p nocmdq_p cmdqd_up
    EMMC_NAME="$(read_file /sys/block/mmcblk0/device/name)"
    EMMC_LIFE_TIME="$(read_file /sys/block/mmcblk0/device/life_time | tr -s ' \t' ' ' | sed 's/^ //; s/ $//')"
    EMMC_PRE_EOL="$(read_file /sys/block/mmcblk0/device/pre_eol_info | tr -d ' \t')"
    [ -z "$EMMC_NAME" ] && EMMC_NAME="unknown"
    [ -z "$EMMC_LIFE_TIME" ] && EMMC_LIFE_TIME=""
    [ -z "$EMMC_PRE_EOL" ] && EMMC_PRE_EOL=""

    lt_a_hex=""; lt_b_hex=""
    read -r lt_a_hex lt_b_hex lt_rest <<EOF
$EMMC_LIFE_TIME
EOF
    lt_a_hex="${lt_a_hex#0x}"; lt_a_hex="${lt_a_hex#0X}"
    lt_b_hex="${lt_b_hex#0x}"; lt_b_hex="${lt_b_hex#0X}"
    eol_hex="${EMMC_PRE_EOL#0x}"; eol_hex="${eol_hex#0X}"

    lt_a=0; lt_b=0; eol=0
    case "$lt_a_hex" in ""|*[!0-9a-fA-F]*) ;; *) lt_a=$(( 0x$lt_a_hex )) ;; esac
    case "$lt_b_hex" in ""|*[!0-9a-fA-F]*) ;; *) lt_b=$(( 0x$lt_b_hex )) ;; esac
    case "$eol_hex" in ""|*[!0-9a-fA-F]*) ;; *) eol=$(( 0x$eol_hex )) ;; esac

    if [ "$lt_a" -ge 11 ] || [ "$lt_b" -ge 11 ] || [ "$eol" -ge 3 ]; then
        EMMC_WEAR_CRITICAL=1
    else
        EMMC_WEAR_CRITICAL=0
    fi

    force_p="$(read_file /sys/module/mmc_core/parameters/force_cmdq)"
    nocmdq_p="$(read_file /sys/module/sdhci_msm/parameters/nocmdq)"
    cmdqd_up=0
    if ps -A 2>/dev/null | grep -q "mmc-cmdqd"; then
        cmdqd_up=1
    fi

    if [ "$cmdqd_up" -eq 1 ] && [ "$EMMC_WEAR_CRITICAL" -eq 1 ] && [ "$force_p" = "Y" ]; then
        EMMC_CMDQ_STATE="forced"
    elif [ "$cmdqd_up" -eq 1 ]; then
        EMMC_CMDQ_STATE="active"
    elif [ "$EMMC_WEAR_CRITICAL" -eq 1 ] && [ "$nocmdq_p" != "Y" ]; then
        EMMC_CMDQ_STATE="auto-protect"
    else
        EMMC_CMDQ_STATE="disabled"
    fi
}

status_json() {
    init_dirs
    if [ "${1:-}" = "--refresh" ]; then
        fetch_latest_release >/dev/null 2>&1 || true
        parse_whats_new > "$WHATS_NEW_FILE"
    fi
    evaluate_updates
    get_battery_info
    get_emmc_info

    local whats_new snooze_until last_check notify_id skipped_flag snoozed_flag
    whats_new="$( [ -f "$WHATS_NEW_FILE" ] && cat "$WHATS_NEW_FILE" || parse_whats_new )"
    snooze_until="$(read_file "$SNOOZE_FILE")"
    last_check="$(read_file "$LAST_CHECK_FILE")"
    [ -z "$snooze_until" ] && snooze_until=0
    [ -z "$last_check" ] && last_check=0

    notify_id=""
    if [ "$KERNEL_UPDATE_AVAIL" -eq 1 ] && [ "$MODULE_UPDATE_AVAIL" -eq 1 ]; then
        notify_id="${KERNEL_VERSION_ID}|mod:${LATEST_MOD_CODE}"
    elif [ "$KERNEL_UPDATE_AVAIL" -eq 1 ]; then
        notify_id="${KERNEL_VERSION_ID}"
    elif [ "$MODULE_UPDATE_AVAIL" -eq 1 ]; then
        notify_id="mod:${LATEST_MOD_CODE}:${LATEST_TAG}"
    fi
    is_skipped "$notify_id" && skipped_flag=1 || skipped_flag=0
    is_snoozed && snoozed_flag=1 || snoozed_flag=0

    printf '{\n'
    printf '  "repo": "%s",\n' "$(printf '%s' "$REPO" | json_escape)"
    printf '  "kernelRelease": "%s",\n' "$(uname -r | json_escape)"
    printf '  "runningVer": "%s",\n' "$(printf '%s' "$RUNNING_VER" | json_escape)"
    printf '  "runningSha": "%s",\n' "$(printf '%s' "$RUNNING_SHA" | json_escape)"
    printf '  "latestTag": "%s",\n' "$(printf '%s' "$LATEST_TAG" | json_escape)"
    printf '  "publishedAt": "%s",\n' "$(printf '%s' "$PUBLISHED_AT" | json_escape)"
    printf '  "kernelAssetName": "%s",\n' "$(printf '%s' "$KERNEL_ASSET_NAME" | json_escape)"
    printf '  "kernelAssetSize": "%s",\n' "$(printf '%s' "$KERNEL_ASSET_SIZE" | json_escape)"
    printf '  "kernelAssetSha": "%s",\n' "$(printf '%s' "$KERNEL_ASSET_SHA" | json_escape)"
    printf '  "kernelUpdateAvail": %s,\n' "$KERNEL_UPDATE_AVAIL"
    printf '  "installedModVer": "%s",\n' "$(printf '%s' "$INSTALLED_MOD_VER" | json_escape)"
    printf '  "installedModCode": %s,\n' "$INSTALLED_MOD_CODE"
    printf '  "latestModVer": "%s",\n' "$(printf '%s' "$LATEST_MOD_VER" | json_escape)"
    printf '  "latestModCode": %s,\n' "$LATEST_MOD_CODE"
    printf '  "moduleAssetName": "%s",\n' "$(printf '%s' "$MOD_ASSET_NAME" | json_escape)"
    printf '  "moduleAssetSize": "%s",\n' "$(printf '%s' "$MOD_ASSET_SIZE" | json_escape)"
    printf '  "moduleUpdateAvail": %s,\n' "$MODULE_UPDATE_AVAIL"
    printf '  "notifyId": "%s",\n' "$(printf '%s' "$notify_id" | json_escape)"
    printf '  "isSkipped": %s,\n' "$skipped_flag"
    printf '  "isSnoozed": %s,\n' "$snoozed_flag"
    printf '  "snoozeUntil": %s,\n' "$snooze_until"
    printf '  "lastCheck": %s,\n' "$last_check"
    printf '  "batteryLevel": %s,\n' "$BAT_LEVEL"
    printf '  "batteryCharging": %s,\n' "$BAT_CHARGING"
    printf '  "batteryTemp": %s,\n' "$BAT_TEMP"
    printf '  "emmcName": "%s",\n' "$(printf '%s' "$EMMC_NAME" | json_escape)"
    printf '  "emmcLifeTime": "%s",\n' "$(printf '%s' "$EMMC_LIFE_TIME" | json_escape)"
    printf '  "emmcPreEol": "%s",\n' "$(printf '%s' "$EMMC_PRE_EOL" | json_escape)"
    printf '  "emmcWearCritical": %s,\n' "$EMMC_WEAR_CRITICAL"
    printf '  "emmcCmdqState": "%s",\n' "$(printf '%s' "$EMMC_CMDQ_STATE" | json_escape)"
    printf '  "whatsNew": "%s"\n' "$(printf '%s' "$whats_new" | json_escape)"
    printf '}\n'
}

show_status() {
    init_dirs
    evaluate_updates
    get_battery_info
    get_emmc_info
    local pid
    pid="$(read_file "$PID_FILE")"
    echo "=== A20s Smart Kernel Updater (Notify-Only $(get_installed_module_ver)) ==="
    echo "Repo             : $REPO"
    echo "Kernel aktif     : $(uname -r) (${RUNNING_VER:-legacy} / ${RUNNING_SHA:-?})"
    echo "Kernel terbaru   : ${LATEST_TAG:-<belum dicek>} (${KERNEL_ASSET_NAME:-?})"
    echo "Kernel update    : $([ "$KERNEL_UPDATE_AVAIL" -eq 1 ] && echo 'TERSEDIA' || echo 'Up to date')"
    echo "Module aktif     : $INSTALLED_MOD_VER (code $INSTALLED_MOD_CODE)"
    echo "Module terbaru   : ${LATEST_MOD_VER:-<tidak ada info>} (code $LATEST_MOD_CODE)"
    echo "Module update    : $([ "$MODULE_UPDATE_AVAIL" -eq 1 ] && echo 'TERSEDIA' || echo 'Up to date')"
    echo "eMMC             : $EMMC_NAME (life_time=${EMMC_LIFE_TIME:-n/a}, pre_eol=${EMMC_PRE_EOL:-n/a}, cmdq=$EMMC_CMDQ_STATE)"
    echo "Battery          : ${BAT_LEVEL}% (charging=$BAT_CHARGING, temp=${BAT_TEMP}/10 C)"
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
        echo "Daemon           : RUNNING (PID $pid)"
    else
        echo "Daemon           : STOPPED"
    fi
    echo "Snoozed          : $(is_snoozed && echo 'YES' || echo 'NO')"
    echo "=== 10 Log Terakhir ==="
    [ -f "$LOG_FILE" ] && tail -n 10 "$LOG_FILE" || echo "(belum ada log)"
}

do_skip_current() {
    evaluate_updates
    local id=""
    if [ "$KERNEL_UPDATE_AVAIL" -eq 1 ] && [ "$MODULE_UPDATE_AVAIL" -eq 1 ]; then
        id="${KERNEL_VERSION_ID}|mod:${LATEST_MOD_CODE}"
    elif [ "$KERNEL_UPDATE_AVAIL" -eq 1 ]; then
        id="${KERNEL_VERSION_ID}"
    elif [ "$MODULE_UPDATE_AVAIL" -eq 1 ]; then
        id="mod:${LATEST_MOD_CODE}:${LATEST_TAG}"
    fi
    if [ -n "$id" ]; then
        mark_skipped "$id"
        rm -f "$SNOOZE_FILE"
        log "[SKIP] Versi $id tidak akan dinotifikasi lagi."
    fi
}

run_daemon() {
    init_dirs
    local old_pid
    old_pid="$(read_file "$PID_FILE")"
    if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
        exit 0
    fi
    write_file "$PID_FILE" "$$"
    trap 'rm -f "$PID_FILE"' EXIT INT TERM

    log "[DAEMON] Notify-only daemon dimulai (PID $$)"
    while [ "$(getprop sys.boot_completed)" != "1" ]; do
        sleep 10
    done
    sleep 25
    verify_after_boot

    while true; do
        if [ -f "/data/adb/modules/$MODID/disable" ]; then
            log "[DAEMON] Modul dinonaktifkan dari manager. Berhenti."
            exit 0
        fi
        local now last_check elapsed
        now="$(date +%s 2>/dev/null || echo 0)"
        last_check="$(read_file "$LAST_CHECK_FILE")"
        case "$last_check" in ''|*[!0-9]*) last_check=0 ;; esac
        elapsed=$((now - last_check))

        if [ "$elapsed" -ge "$CHECK_INTERVAL" ]; then
            do_check 1
        elif [ -f "$JSON_CACHE" ] && ! is_snoozed; then
            notify_if_needed 0
        fi
        sleep 1800
    done
}

# ==============================================================================
# Entry Point
# ==============================================================================

case "${1:-daemon}" in
    daemon)         run_daemon ;;
    check)          do_check 1 ;;
    check-quiet)    do_check 0 ;;
    status)         show_status ;;
    status-json)    status_json "${2:-}" ;;
    whats-new)      parse_whats_new ;;
    logs)           [ -f "$LOG_FILE" ] && tail -n "${2:-60}" "$LOG_FILE" || echo "(belum ada log)" ;;
    notify-test)    notify_if_needed 1 ;;
    snooze)         set_snooze "${2:-$SNOOZE_SECONDS}" ;;
    skip)           do_skip_current ;;
    unskip)         clear_skipped; clear_snooze; rm -f "$LAST_NOTIFIED_FILE"; log "[RESET] Daftar skip & snooze dibersihkan." ;;
    update-kernel|flash-now) update_kernel ;;
    update-module)  update_module ;;
    mark-installed)
        fetch_latest_release && evaluate_updates && [ -n "$KERNEL_VERSION_ID" ] && \
            write_file "$INSTALLED_FILE" "$KERNEL_VERSION_ID" && \
            log "[MARK] Ditandai terpasang: $KERNEL_VERSION_ID"
        ;;
    *)
        echo "Penggunaan: $0 {daemon|check|check-quiet|status|status-json [--refresh]|whats-new|logs|notify-test|snooze [detik]|skip|unskip|update-kernel|update-module|mark-installed}"
        exit 1
        ;;
esac
