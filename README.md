# firepwn — Automated Fire TV Stick Setup

Root + debloat + Projectivy Launcher in a single command.

**Supported devices:** Fire TV Stick 3rd Gen / Lite (sheldon/sheldonp) · Fire OS 7.7.x

## Quick start

```bash
cd ghostlock

# Full setup (root + debloat + launcher + unlock sideloads)
./setup.sh 192.168.0.40

# Root only (temporary — lost on reboot)
./setup.sh 192.168.0.40 --root

# Debloat only + unlock sideloaded apps (root must be active)
./setup.sh 192.168.0.40 --debloat

# Install Projectivy only
./setup.sh 192.168.0.40 --launcher

# Restore everything to stock
./setup.sh 192.168.0.40 --restore
```

## Prerequisites

- `adb` installed (`brew install android-platform-tools`)
- Fire TV on the same Wi-Fi network
- ADB Debugging enabled on Fire TV (Settings > My Fire TV > Developer Options)

## What each step does

| Step | Action | Reversible? |
|---|---|---|
| **Root** | GhostLock kernel exploit (temporary) | ✅ Gone on reboot |
| **Debloat** | Disables 47 Amazon apps (telemetry, ads, bloatware) | ✅ `--restore` reverts |
| **Launcher** | Installs Projectivy 4.74 and disables Amazon launcher | ✅ `--restore` reverts |
| **Sideload** | Removes flag that blocks apps installed via APK | ✅ `--restore` reverts |
| **DNS** | AdGuard DNS to block ads and trackers | ✅ `--restore` reverts |
| **OTA** | Blocks Amazon automatic updates (3 layers) | ✅ `--restore` reverts |
| **Timezone** | Fixes timezone to America/Sao_Paulo | ✅ `--restore` reverts |

## Installing third-party apps (UniTV, etc.)

Fire OS blocks sideloaded apps (installed via APK outside the Amazon Appstore). The script fixes this automatically, but there is an order to follow:

```
1. Run the full setup:       ./setup.sh 192.168.0.XX
2. Install your APKs:        adb -s 192.168.0.XX:5555 install app.apk
3. Unlock the apps:          ./setup.sh 192.168.0.XX --root
                              ./setup.sh 192.168.0.XX --debloat
4. Reboot:                   adb -s 192.168.0.XX:5555 reboot
```

**Why is step 3 needed?** Fire OS marks every sideloaded APK with `amazonflagsattr="128"` in `/data/system/amazon_package_flags.xml`. The framework (`FTVDeepLinkHandler`) reads this flag at boot and blocks the app. The script changes the flag to `0`, but needs root to access the file. Apps installed **after** the script need a new `--debloat` run (which requires `--root` first, since root is lost on reboot).

**Tip:** Install all the APKs you want before running `--debloat` the second time. That way you unlock them all at once.

## Fire TV Settings

After setup, access settings via **long-press on the Home button** on the remote.

## Compatibility check

The script automatically verifies the device and firmware before running the exploit:
- **Device:** only `sheldon` and `sheldonp` (Fire TV Stick 3rd Gen / Lite)
- **Firmware:** list of builds supported by GhostLock (PS7234 through PS7717)

If the device or firmware is not compatible, the script aborts to prevent bricking.

## Files

| File | Description |
|---|---|
| `setup.sh` | Main automated script |
| `root.sh` | GhostLock script (called by setup.sh) |
| `ghostlock_root` | Exploit binary (ARM, sheldon PS7717.5746) |
| `debloat-sheldon.txt` | List of packages to disable |
| `ProjectivyLauncher-4.74.apk` | Launcher APK |
| `settings-redirector.apk` | Redirects Settings shortcut to the real settings app |

## Technical details

### Sideloaded app blocking

Fire OS uses two layers to block sideloaded apps:

1. **`amazon_package_flags.xml`** (`/data/system/`) — The PackageManager writes `amazonflagsattr="128"` for every APK installed outside the Amazon Appstore. The `fosservices` framework (class `FTVDeepLinkHandler`) reads these flags at boot and calls `shouldAbortActivityStart()` to block the app.

2. **ADEP** (`com.amazon.adep`) — Service that shows the "potentially harmful app" screen with an option to allow. If disabled without fixing the flags, the app is blocked silently.

The script fixes layer 1 (flags) directly, making layer 2 (ADEP) irrelevant.

### OTA update blocking

The script blocks Fire OS OTA updates with three independent layers:

1. **Packages disabled** — The three OTA services (`com.amazon.device.software.ota`, `com.amazon.device.software.ota.override`, `com.amazon.tv.forcedotaupdater.v2`) are disabled with `pm disable-user` and their data cleared. Persists across reboots without root.

2. **DNS-level blocking** — AdGuard DNS (`dns.adguard-dns.com`) blocks Amazon telemetry and ad domains at the DNS level.

3. **Hosts-level blocking** — Amazon OTA server domains are pointed to `0.0.0.0` in `/system/etc/hosts` (requires root). Blocked domains:
   - `softwareupdates.amazon.com`
   - `deviceoftasoftwareupdates.amazon.com`
   - `firs-ta-g7g.amazon.com`
   - `fireos-ota-catalog-eu.amazon.com`
   - `fireos-ota-catalog-na.amazon.com`
   - `fireos-ota-catalog-fe.amazon.com`

All three layers are applied automatically during `--debloat` and reverted by `--restore`.

### Temporary root

GhostLock is a kernel exploit that grants temporary root. Root is lost on reboot, but all changes made with root persist:
- Packages disabled with `pm disable-user`
- Settings modified with `settings put`
- Files edited in `/data/system/`

## Sources

- GhostLock: https://github.com/r0rt1z2/ghostlock (branch 4.4)
- Projectivy Launcher: https://github.com/spocky/miproja1/releases
- Debloat profile: https://github.com/saisarathbb/firetv-clean-root
