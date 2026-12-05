#!/usr/bin/env bash
# ============================================================================
#  firepwn/setup.sh — Root + Debloat + Projectivy in one command
#
#  Usage:
#    ./setup.sh 192.168.0.40            # full: root + debloat + launcher
#    ./setup.sh 192.168.0.40 --root     # root only
#    ./setup.sh 192.168.0.40 --debloat  # debloat only (root must be active)
#    ./setup.sh 192.168.0.40 --launcher # install Projectivy only
#    ./setup.sh 192.168.0.40 --restore  # restore everything to stock
#
#  Requirements: adb in PATH
#  Supported devices: Fire TV Stick 3rd Gen / Lite (sheldon/sheldonp)
# ============================================================================
set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
cd "$SCRIPT_DIR"

# ---- Colors ----
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info()  { echo -e "${CYAN}[i]${NC} $*"; }
ok()    { echo -e "${GREEN}[✓]${NC} $*"; }
warn()  { echo -e "${YELLOW}[!]${NC} $*"; }
fail()  { echo -e "${RED}[✗]${NC} $*"; }

# ---- Arguments ----
IP="${1:-}"
MODE="${2:-full}"

if [ -z "$IP" ]; then
    echo "Usage: $0 <FIRESTICK_IP> [--root|--debloat|--launcher|--restore]"
    echo ""
    echo "  No flag:     root + debloat + Projectivy (full setup)"
    echo "  --root       Get temporary root only"
    echo "  --debloat    Debloat only (root must be active)"
    echo "  --launcher   Install Projectivy as default launcher"
    echo "  --restore    Restore Amazon launcher and re-enable everything"
    exit 1
fi

case "$MODE" in
    --root)    MODE="root" ;;
    --debloat) MODE="debloat" ;;
    --launcher) MODE="launcher" ;;
    --restore) MODE="restore" ;;
    *)         MODE="full" ;;
esac

TARGET="$IP:5555"
DEBLOAT_PROFILE="$SCRIPT_DIR/debloat-sheldon.txt"
APK="$SCRIPT_DIR/ProjectivyLauncher-4.74.apk"

# Whitelist: packages that must NEVER be disabled
WHITELIST="com.amazon.tv.settings.v2 com.amazon.tv.ime"

# ---- Helpers ----
su_exec() {
    timeout 15s adb -s "$TARGET" shell "su -c '$*'" < /dev/null 2>&1
}

check_root() {
    local status
    status=$(adb -s "$TARGET" shell "su -c id" 2>&1 || true)
    echo "$status" | grep -q "uid=0(root)"
}

# ============================================================================
#  STEP 1: Connection
# ============================================================================
connect_device() {
    info "Connecting to $TARGET..."
    local n=0
    while [ "$n" -lt 15 ]; do
        adb connect "$TARGET" >/dev/null 2>&1 || true
        if adb -s "$TARGET" get-state 2>/dev/null | grep -q "device"; then
            break
        fi
        n=$((n + 1))
        sleep 2
    done

    if ! adb -s "$TARGET" get-state 2>/dev/null | grep -q "device"; then
        fail "Could not connect to $TARGET"
        echo "    Check: Fire TV is on, same Wi-Fi, ADB debugging enabled"
        exit 1
    fi

    local model board fireos
    model=$(adb -s "$TARGET" shell getprop ro.product.model 2>/dev/null | tr -d '\r')
    board=$(adb -s "$TARGET" shell getprop ro.product.name 2>/dev/null | tr -d '\r')
    fireos=$(adb -s "$TARGET" shell getprop ro.build.version.name 2>/dev/null | tr -d '\r')
    ok "Connected: $model ($board) — $fireos"
}

# ============================================================================
#  COMPATIBILITY CHECK
# ============================================================================
check_device() {
    local board build_id incremental
    board=$(adb -s "$TARGET" shell getprop ro.product.name 2>/dev/null | tr -d '\r')
    build_id=$(adb -s "$TARGET" shell getprop ro.build.display.id 2>/dev/null | tr -d '\r')
    incremental=$(adb -s "$TARGET" shell getprop ro.build.version.incremental 2>/dev/null | tr -d '\r')

    info "Checking compatibility..."
    info "  Board: $board | Build: $build_id | Incremental: $incremental"

    case "$board" in
        sheldon|sheldonp) ;;
        *)
            fail "Incompatible device: '$board'"
            echo "    This script only supports Fire TV Stick 3rd Gen / Lite (sheldon/sheldonp)"
            echo "    Your device is not compatible and running the exploit may cause a brick."
            exit 1
            ;;
    esac

    # Firmwares supported by GhostLock (extracted from the binary)
    local SUPPORTED_FW="PS7234.2042 PS7242.2896 PS7242.2907 PS7249.2719 \
PS7273.2622 PS7273.2625 PS7285.2877 PS7285.2880 PS7292.2982 \
PS7608.3614 PS7614.3227 PS7624.3337 PS7633.3445 PS7646.3550 \
PS7646.3560 PS7652.3556 PS7652.3564 PS7664.3772 PS7669.4007 \
PS7671.4097 PS7697.4800 PS7699.4896 PS7704.5024 PS7704.5029 \
PS7706.5106 PS7708.5501 PS7711.5273 PS7712.5370 PS7713.5443 \
PS7714.5504 PS7714.5506 PS7714.5507 PS7715.5585 PS7715.5586 \
PS7716.5666 PS7717.5741 PS7717.5746"

    local fw_tag
    fw_tag=$(echo "$build_id" | grep -oE 'PS[0-9]+\.[0-9]+' || true)

    if [ -z "$fw_tag" ]; then
        fail "Could not identify firmware: '$build_id'"
        echo "    Expected format: PSxxxx.xxxx"
        echo "    Aborting for safety — running on unknown firmware may cause a brick."
        exit 1
    fi

    local found=0
    for supported in $SUPPORTED_FW; do
        if [ "$fw_tag" = "$supported" ]; then
            found=1
            break
        fi
    done

    if [ "$found" = 0 ]; then
        fail "Firmware NOT supported: $fw_tag"
        echo "    Firmwares supported by GhostLock for $board:"
        echo "    $SUPPORTED_FW" | tr ' ' '\n' | grep -v '^$' | sed 's/^/      /'
        echo ""
        echo "    ⚠  Running the exploit on this firmware may cause a brick!"
        echo "    Update or downgrade to a supported firmware before continuing."
        exit 1
    fi

    ok "Compatible firmware: $fw_tag ($board)"
}

# ============================================================================
#  STEP 2: Root via GhostLock
# ============================================================================
do_root() {
    echo ""
    echo -e "${CYAN}═══════════════════════════════════════════${NC}"
    echo -e "${CYAN}  STEP: ROOT (GhostLock)${NC}"
    echo -e "${CYAN}═══════════════════════════════════════════${NC}"

    if check_root; then
        ok "Root is already active — skipping GhostLock"
        return 0
    fi

    if [ ! -f "$SCRIPT_DIR/ghostlock_root" ] || [ ! -f "$SCRIPT_DIR/root.sh" ]; then
        fail "ghostlock_root and/or root.sh not found in $SCRIPT_DIR"
        exit 1
    fi

    info "Running GhostLock (the device will reboot)..."
    info "The exploit is probabilistic — may take several attempts."
    echo ""

    export ANDROID_SERIAL="$TARGET"
    export EXPLOIT="$SCRIPT_DIR/ghostlock_root"
    "$SCRIPT_DIR/root.sh" 2>&1 || true
    unset ANDROID_SERIAL EXPLOIT

    sleep 2
    adb connect "$TARGET" >/dev/null 2>&1 || true
    sleep 2

    if check_root; then
        ok "Root obtained successfully!"
    else
        fail "Root failed. Try running again."
        exit 1
    fi
}

# ============================================================================
#  STEP 3: Debloat
# ============================================================================
do_debloat() {
    echo ""
    echo -e "${CYAN}═══════════════════════════════════════════${NC}"
    echo -e "${CYAN}  STEP: DEBLOAT${NC}"
    echo -e "${CYAN}═══════════════════════════════════════════${NC}"

    if ! check_root; then
        fail "Root is not active. Run with --root first or without flags."
        exit 1
    fi

    if [ ! -f "$DEBLOAT_PROFILE" ]; then
        fail "Debloat profile not found: $DEBLOAT_PROFILE"
        exit 1
    fi

    local count=0
    while IFS= read -r line || [ -n "$line" ]; do
        local pkg
        pkg=$(echo "$line" | sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
        [ -z "$pkg" ] && continue

        local skip=0
        for safe in $WHITELIST; do
            if [ "$pkg" = "$safe" ]; then skip=1; break; fi
        done
        [ "$skip" = 1 ] && continue

        local result
        result=$(su_exec "pm disable-user --user 0 $pkg 2>/dev/null || pm disable $pkg 2>/dev/null || echo SKIP")
        if echo "$result" | grep -qi "disabled\|new state"; then
            ok "$pkg"
            count=$((count + 1))
        fi
    done < "$DEBLOAT_PROFILE"

    info "Setting up AdGuard DNS (ad blocking)..."
    su_exec "settings put global private_dns_specifier dns.adguard-dns.com"
    su_exec "settings put global private_dns_mode hostname"

    info "Blocking OTA updates..."
    for ota in com.amazon.device.software.ota com.amazon.device.software.ota.override com.amazon.tv.forcedotaupdater.v2; do
        su_exec "pm disable-user --user 0 $ota 2>/dev/null || pm disable $ota 2>/dev/null || true"
        su_exec "pm clear $ota 2>/dev/null || true"
    done

    info "Blocking OTA domains via /etc/hosts..."
    su_exec '
OTA_DOMAINS="softwareupdates.amazon.com deviceoftasoftwareupdates.amazon.com firs-ta-g7g.amazon.com fireos-ota-catalog-eu.amazon.com fireos-ota-catalog-na.amazon.com fireos-ota-catalog-fe.amazon.com"
blockdev --setrw /dev/block/dm-0 2>/dev/null
mount -o remount,rw / 2>/dev/null || mount -o remount,rw /system 2>/dev/null
for d in $OTA_DOMAINS; do
    grep -q "$d" /system/etc/hosts 2>/dev/null || echo "0.0.0.0 $d" >> /system/etc/hosts
done
mount -o remount,ro / 2>/dev/null; mount -o remount,ro /system 2>/dev/null
'
    ok "OTA domains blocked in /etc/hosts"

    info "Disabling Amazon app verifier (allows third-party APKs)..."
    su_exec "settings put global package_verifier_enable 0"
    su_exec "settings put global verifier_verify_adb_installs 0"
    su_exec "pm disable-user --user 0 com.amazon.adep 2>/dev/null || true"
    ok "ADEP verifier disabled"

    info "Installing Settings redirector..."
    local REDIR_APK="$SCRIPT_DIR/settings-redirector.apk"
    if [ -f "$REDIR_APK" ]; then
        adb -s "$TARGET" push "$REDIR_APK" /data/local/tmp/settings-redir.apk >/dev/null 2>&1
        su_exec "pm install -r /data/local/tmp/settings-redir.apk" >/dev/null 2>&1 && \
            ok "Settings redirector installed" || \
            warn "Failed to install redirector (Settings via long-press Home still works)"
        su_exec "rm -f /data/local/tmp/settings-redir.apk"
        info "Disabling CTS dummy Settings handler..."
        su_exec "pm disable com.amazon.tv.settings.v2/.compliance.CTSDummySettingsHandler" >/dev/null 2>&1 && \
            ok "CTS dummy disabled — Settings accessible via Projectivy" || \
            warn "Failed to disable CTS dummy (Settings may show a chooser)"
    fi

    info "Fixing timezone and NTP..."
    adb -s "$TARGET" shell "service call alarm 3 s16 America/Sao_Paulo" >/dev/null 2>&1
    adb -s "$TARGET" shell "settings put global auto_time_zone 0" >/dev/null 2>&1
    adb -s "$TARGET" shell "settings put global ntp_server pool.ntp.org" >/dev/null 2>&1
    ok "Timezone: America/Sao_Paulo, NTP: pool.ntp.org"

    echo ""
    ok "Debloat complete: $count packages disabled, OTA blocked, AdGuard DNS active, APK verifier disabled"
}

# ============================================================================
#  STEP 4: Install Projectivy Launcher
# ============================================================================
do_launcher() {
    echo ""
    echo -e "${CYAN}═══════════════════════════════════════════${NC}"
    echo -e "${CYAN}  STEP: PROJECTIVY LAUNCHER${NC}"
    echo -e "${CYAN}═══════════════════════════════════════════${NC}"

    if ! check_root; then
        fail "Root is not active. Run with --root first or without flags."
        exit 1
    fi

    if [ ! -f "$APK" ]; then
        fail "APK not found: $APK"
        echo "    Download from: https://github.com/spocky/miproja1/releases"
        exit 1
    fi

    info "Installing Projectivy Launcher..."
    local install_out
    install_out=$(adb -s "$TARGET" install -r "$APK" 2>&1)
    if ! echo "$install_out" | grep -qi "success"; then
        fail "Installation failed: $install_out"
        exit 1
    fi

    info "Optimizing bytecode..."
    su_exec "cmd package compile -m speed -f com.spocky.projengmenu" >/dev/null 2>&1 || true

    info "Testing launcher..."
    local activity
    activity=$(adb -s "$TARGET" shell "cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LEANBACK_LAUNCHER" 2>&1 \
        | grep "spocky" | tr -d '\r' | head -1 || true)

    if [ -z "$activity" ]; then
        activity=$(adb -s "$TARGET" shell "pm dump com.spocky.projengmenu" 2>&1 \
            | grep -A2 "LEANBACK_LAUNCHER" | grep "com.spocky" | sed 's/.*\(com\.spocky[^ ]*\).*/\1/' | head -1 | tr -d '\r' || true)
    fi

    if [ -z "$activity" ]; then
        activity="com.spocky.projengmenu/.ui.home.MainActivity"
    fi

    adb -s "$TARGET" shell "am start -n $activity" >/dev/null 2>&1 || true
    sleep 2

    info "Disabling Amazon launcher..."
    su_exec "pm disable-user --user 0 com.amazon.tv.launcher" >/dev/null 2>&1 || true
    su_exec "pm disable-user --user 0 com.amazon.tv.oobe" >/dev/null 2>&1 || true
    su_exec "pm disable-user --user 0 com.amazon.firehomestarter" >/dev/null 2>&1 || true

    info "Setting Projectivy as default Home..."
    su_exec "cmd package set-home-activity --user 0 $activity" >/dev/null 2>&1 || true

    local home_now
    home_now=$(adb -s "$TARGET" shell "cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.HOME" 2>&1 | tail -1 | tr -d '\r')

    if echo "$home_now" | grep -q "spocky"; then
        ok "Projectivy is the default launcher: $home_now"
    else
        warn "Home resolved to: $home_now (may need manual adjustment)"
    fi

    adb -s "$TARGET" shell "input keyevent 3" >/dev/null 2>&1 || true
}

# ============================================================================
#  STEP 5: Unlock sideloaded apps (removes Amazon's blocking flag)
# ============================================================================
do_fix_sideload_flags() {
    echo ""
    echo -e "${CYAN}═══════════════════════════════════════════${NC}"
    echo -e "${CYAN}  STEP: UNLOCK SIDELOADED APPS${NC}"
    echo -e "${CYAN}═══════════════════════════════════════════${NC}"

    if ! check_root; then
        fail "Root is not active. Run with --root first."
        exit 1
    fi

    info "Removing sideload flag from installed apps..."
    local before after
    before=$(su_exec 'grep -c "amazonflagsattr=\"128\"" /data/system/amazon_package_flags.xml 2>/dev/null || echo 0' | tr -d '\r')

    su_exec '
if [ -f /data/system/amazon_package_flags.xml ]; then
    sed "s/amazonflagsattr=\"128\"/amazonflagsattr=\"0\"/g" \
        /data/system/amazon_package_flags.xml \
        > /data/local/tmp/amz_flags_fixed.xml && \
    cp /data/local/tmp/amz_flags_fixed.xml /data/system/amazon_package_flags.xml && \
    chmod 600 /data/system/amazon_package_flags.xml && \
    chown system:system /data/system/amazon_package_flags.xml && \
    rm -f /data/local/tmp/amz_flags_fixed.xml
fi
'
    after=$(su_exec 'grep -c "amazonflagsattr=\"128\"" /data/system/amazon_package_flags.xml 2>/dev/null || echo 0' | tr -d '\r')

    if [ "$before" != "0" ] && [ "$after" = "0" ]; then
        ok "$before app(s) unlocked — will not be blocked by Amazon"
    else
        ok "No apps with pending sideload flag"
    fi
    warn "Apps installed AFTER this script need a new --debloat run to be unlocked"
}

# ============================================================================
#  RESTORE
# ============================================================================
do_restore() {
    echo ""
    echo -e "${CYAN}═══════════════════════════════════════════${NC}"
    echo -e "${CYAN}  RESTORING TO STOCK${NC}"
    echo -e "${CYAN}═══════════════════════════════════════════${NC}"

    info "Re-enabling Amazon launcher..."
    adb -s "$TARGET" shell "pm enable --user 0 com.amazon.tv.launcher" 2>&1 || true
    adb -s "$TARGET" shell "pm enable --user 0 com.amazon.tv.oobe" 2>&1 || true
    adb -s "$TARGET" shell "pm enable --user 0 com.amazon.firehomestarter" 2>&1 || true

    info "Re-enabling OTA..."
    adb -s "$TARGET" shell "pm enable --user 0 com.amazon.device.software.ota" 2>&1 || true
    adb -s "$TARGET" shell "pm enable --user 0 com.amazon.device.software.ota.override" 2>&1 || true
    adb -s "$TARGET" shell "pm enable --user 0 com.amazon.tv.forcedotaupdater.v2" 2>&1 || true

    info "Removing OTA domain blocks from /etc/hosts..."
    adb -s "$TARGET" shell "su -c '
blockdev --setrw /dev/block/dm-0 2>/dev/null
mount -o remount,rw / 2>/dev/null || mount -o remount,rw /system 2>/dev/null
sed -i "/softwareupdates\.amazon\.com/d;/deviceoftasoftwareupdates\.amazon\.com/d;/firs-ta-g7g\.amazon\.com/d;/fireos-ota-catalog/d" /system/etc/hosts 2>/dev/null
mount -o remount,ro / 2>/dev/null; mount -o remount,ro /system 2>/dev/null
'" 2>&1 || true

    if [ -f "$DEBLOAT_PROFILE" ]; then
        info "Re-enabling debloated packages..."
        while IFS= read -r line || [ -n "$line" ]; do
            local pkg
            pkg=$(echo "$line" | sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')
            [ -z "$pkg" ] && continue
            adb -s "$TARGET" shell "pm enable --user 0 $pkg" >/dev/null 2>&1 || true
        done < "$DEBLOAT_PROFILE"
    fi

    info "Re-enabling Amazon app verifier..."
    adb -s "$TARGET" shell "pm enable --user 0 com.amazon.adep" 2>&1 || true
    adb -s "$TARGET" shell "settings put global package_verifier_enable 1" 2>&1 || true
    adb -s "$TARGET" shell "settings put global verifier_verify_adb_installs 1" 2>&1 || true
    adb -s "$TARGET" shell "settings delete global harm_app_validation_enabled" 2>&1 || true
    adb -s "$TARGET" shell "settings delete global ftv_harm_app_validation_enabled" 2>&1 || true
    adb -s "$TARGET" shell "settings delete secure harm_app_validation_enabled" 2>&1 || true

    info "Removing AdGuard DNS..."
    adb -s "$TARGET" shell "settings put global private_dns_mode off" 2>&1 || true

    info "Restoring automatic timezone..."
    adb -s "$TARGET" shell "settings put global auto_time_zone 1" 2>&1 || true
    adb -s "$TARGET" shell "settings delete global ntp_server" 2>&1 || true

    info "Re-enabling Settings handler (CTS dummy)..."
    adb -s "$TARGET" shell "pm enable com.amazon.tv.settings.v2/.compliance.CTSDummySettingsHandler" 2>&1 || true

    info "Uninstalling Settings redirector..."
    adb -s "$TARGET" shell "pm uninstall com.firepwn.settings" 2>&1 || true

    info "Uninstalling Projectivy..."
    adb -s "$TARGET" shell "pm uninstall com.spocky.projengmenu" 2>&1 || true

    echo ""
    ok "Restore complete. Reboot recommended:"
    echo "    adb -s $TARGET reboot"
}

# ============================================================================
#  EXECUTION
# ============================================================================
echo ""
echo -e "${CYAN}╔═══════════════════════════════════════════╗${NC}"
echo -e "${CYAN}║         firepwn — Fire TV Setup           ║${NC}"
echo -e "${CYAN}║  Root + Debloat + Projectivy Launcher     ║${NC}"
echo -e "${CYAN}╚═══════════════════════════════════════════╝${NC}"
echo ""
info "Target: $IP   Mode: $MODE"
echo ""

connect_device

case "$MODE" in
    full)
        check_device
        do_root
        do_debloat
        do_launcher
        do_fix_sideload_flags
        ;;
    root)
        check_device
        do_root
        ;;
    debloat)
        do_debloat
        do_fix_sideload_flags
        ;;
    launcher)
        do_launcher
        ;;
    restore)
        do_restore
        ;;
esac

echo ""
echo -e "${GREEN}╔═══════════════════════════════════════════╗${NC}"
echo -e "${GREEN}║              DONE! ✓                     ║${NC}"
echo -e "${GREEN}╚═══════════════════════════════════════════╝${NC}"
echo ""
if [ "$MODE" != "restore" ]; then
    info "Settings: long-press the Home button on the remote"
    info "Re-root after reboot: $0 $IP --root"
    info "Restore to stock:     $0 $IP --restore"
fi
