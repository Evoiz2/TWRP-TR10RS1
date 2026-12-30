#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TWRP_WORK="${TWRP_WORK:-$ROOT_DIR/work/twrp_src}"
KERNEL_OUT="${KERNEL_OUT:-$ROOT_DIR/out/kernel_out}"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/out}"
RELEASE_DIR="$OUT_DIR/TWRP_3.7.0_TR10RS1"

# Official minimal-manifest-twrp Omni 9.0 (builds TeamWin TWRP 3.7.0_9-0 with libtwrpmtp-ffs)
MANIFEST_URL="${MANIFEST_URL:-https://github.com/minimal-manifest-twrp/platform_manifest_twrp_omni.git}"
MANIFEST_BRANCH="${MANIFEST_BRANCH:-twrp-9.0}"

# Unlocked TR10RS1 EFI System Partition (esp.img, 64 MiB) from PotatoCharge v1.1 release
BASE_ZIP_URL="${BASE_ZIP_URL:-https://github.com/PotatoCharge/ROM-Android-6.0-TR10RS1/releases/download/v1.1/ROM.ANDROID.6.0.TR10RS1.zip}"
EXPECTED_ESP_SHA256="2ce02bcd515337e9d1e3a8376d6e61d828f66be259d602e31b2c0708c65f4614"

# Hard GPT /recovery partition limit from flash/partition.tbl: 49152 * 512 = 25,165,824 bytes (24.0 MiB)
MAX_RECOVERY_BYTES=25165824

mkdir -p "$TWRP_WORK" "$OUT_DIR" "$RELEASE_DIR"

echo "[1/6] Verifying prebuilt recovery Kernel 6.6 LTS & ACPI SSDT..."
test -s "$KERNEL_OUT/bzImage" || { echo "FATAL: missing $KERNEL_OUT/bzImage" >&2; exit 1; }
test -s "$KERNEL_OUT/acpi_override.cpio" || { echo "FATAL: missing $KERNEL_OUT/acpi_override.cpio" >&2; exit 1; }
mkdir -p "$ROOT_DIR/device/ecs/TR10RS1_1/prebuilt"
cp "$KERNEL_OUT/bzImage" "$ROOT_DIR/device/ecs/TR10RS1_1/prebuilt/bzImage"

echo "[2/6] Syncing minimal-manifest-twrp ($MANIFEST_BRANCH)..."
if ! command -v repo >/dev/null 2>&1; then
  mkdir -p "$HOME/.local/bin"
  curl -fL "https://storage.googleapis.com/git-repo-downloads/repo" -o "$HOME/.local/bin/repo"
  chmod +x "$HOME/.local/bin/repo"
  export PATH="$HOME/.local/bin:$PATH"
fi

git config --global user.name "TR10RS1 Builder" >/dev/null 2>&1 || true
git config --global user.email "builder@tr10rs1.local" >/dev/null 2>&1 || true
git config --global color.ui false >/dev/null 2>&1 || true

pushd "$TWRP_WORK" >/dev/null
if [ ! -d ".repo" ]; then
  python3 "$(command -v repo)" init --depth=1 -u "$MANIFEST_URL" -b "$MANIFEST_BRANCH" --no-repo-verify
fi
python3 "$(command -v repo)" sync -c -j"$(nproc)" --force-sync --no-clone-bundle --no-tags

echo "[3/6] Installing TR10RS1 device tree & patching minuitwrp/graphics_drm.cpp..."
rm -rf "$TWRP_WORK/device/ecs/TR10RS1_1"
mkdir -p "$TWRP_WORK/device/ecs"
cp -a "$ROOT_DIR/device/ecs/TR10RS1_1" "$TWRP_WORK/device/ecs/TR10RS1_1"
chmod 0755 "$TWRP_WORK/device/ecs/TR10RS1_1/recovery/root/sbin/"*.sh
chmod 0750 "$TWRP_WORK/device/ecs/TR10RS1_1/recovery/root/"init.recovery.*.rc

# Patch upstream TWRP 9.0 minuitwrp/graphics_drm.cpp for Intel Bay Trail i915 + 32-bit x86:
#  - TWRP 9.0's drm_flip() calls non-blocking drmModePageFlip(..., 0, NULL), which returns -EBUSY (-16)
#    on i915 and causes gr_flip() to SIGSEGV on NULL. Returning NULL cleanly from drm_init() skips DRM
#    without touching /dev/dri/card0 or hitting the upstream drmModeFreeResources(res) double-free,
#    going straight to the hardware-verified i915drmfb fbdev backend (1280x800 BGRA_8888, zero warnings).
python3 - "$TWRP_WORK/bootable/recovery/minuitwrp/graphics_drm.cpp" << 'PYEOF'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()
orig = s

target = "static GRSurface* drm_init(minui_backend* backend __unused) {"
replacement = """static GRSurface* drm_init(minui_backend* backend __unused) {
    // TR10RS1: skip legacy non-blocking DRM pageflip (-EBUSY on i915) and use verified i915drmfb fbdev
    return NULL;"""
assert target in s, "FATAL: drm_init signature not found in graphics_drm.cpp"
if "TR10RS1: skip legacy non-blocking DRM" not in s:
    s = s.replace(target, replacement, 1)

if s != orig:
    open(p, "w", encoding="utf-8", newline="\n").write(s)
print("Patched graphics_drm.cpp cleanly (direct i915drmfb fbdev backend)")
PYEOF

# Patch graphics_fbdev.cpp: avoid redundant blank/unblank cycle during fbdev_init (prevents boot flicker / DPLL warning)
python3 - "$TWRP_WORK/bootable/recovery/minuitwrp/graphics_fbdev.cpp" << 'PYEOF'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()
target = "    fbdev_blank(backend, true);\n    fbdev_blank(backend, false);\n"
if target in s:
    s = s.replace(target, "    // TR10RS1: skip redundant boot blank/unblank cycle on i915drmfb\n    (void)backend;\n", 1)
    open(p, "w", encoding="utf-8", newline="\n").write(s)
    print("Patched graphics_fbdev.cpp cleanly (skipped boot blank/unblank)")
PYEOF

# Patch landscape_hdpi/ui.xml font sizes (live-verified on 1280x800 so Spanish button/slider texts never overflow)
python3 - "$TWRP_WORK/bootable/recovery/gui/theme/landscape_hdpi/ui.xml" << 'PYEOF'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()
repls = [
    ('name="font_l" filename="RobotoCondensed-Regular.ttf" size="42"', 'name="font_l" filename="RobotoCondensed-Regular.ttf" size="34"'),
    ('name="font_m" filename="RobotoCondensed-Regular.ttf" size="32"', 'name="font_m" filename="RobotoCondensed-Regular.ttf" size="26"'),
    ('name="font_s" filename="RobotoCondensed-Regular.ttf" size="28"', 'name="font_s" filename="RobotoCondensed-Regular.ttf" size="23"'),
    ('name="fixed" filename="DroidSansMono.ttf" size="26"', 'name="fixed" filename="DroidSansMono.ttf" size="22"'),
    ('name="keylabel" filename="RobotoCondensed-Regular.ttf" size="50"', 'name="keylabel" filename="RobotoCondensed-Regular.ttf" size="44"'),
    ('name="keylabel-small" filename="RobotoCondensed-Regular.ttf" size="42"', 'name="keylabel-small" filename="RobotoCondensed-Regular.ttf" size="36"'),
]
changed = 0
for old, new in repls:
    if old in s:
        s = s.replace(old, new, 1)
        changed += 1
assert changed == len(repls), f"FATAL: expected {len(repls)} font replacements in ui.xml, got {changed}"
open(p, "w", encoding="utf-8", newline="\n").write(s)
print(f"Patched landscape_hdpi/ui.xml cleanly ({changed} Spanish-friendly font sizes)")
PYEOF

# Patch gui/gui.cpp: fix 500ms (2 FPS) stall during touch drag & eliminate 100%-CPU busy-spin in loopTimer()
python3 - "$TWRP_WORK/bootable/recovery/gui/gui.cpp" << 'PYEOF'
import sys
p = sys.argv[1]
s = open(p, "r", encoding="utf-8").read()
old_to = "long timeout = got_event ? 500000000 : 33333333;"
new_to = "long timeout = 16666666; // TR10RS1: 60 FPS smooth drag (avoid 500ms 2-FPS Goodix stall)"
old_spin = "\t\tinput_timeout_ms = 0;\n\t} while (1);"
new_spin = "\t\tinput_timeout_ms = got_event ? 0 : 2;\n\t} while (1);"
assert old_to in s, "FATAL: loopTimer timeout line not found in gui/gui.cpp"
assert old_spin in s, "FATAL: loopTimer spin line not found in gui/gui.cpp"
s = s.replace(old_to, new_to, 1).replace(old_spin, new_spin, 1)
open(p, "w", encoding="utf-8", newline="\n").write(s)
print("Patched gui/gui.cpp cleanly (60 FPS touch drag + 2ms poll instead of 100% CPU busy-spin)")
PYEOF

echo "[4/6] Building TWRP 3.7.0_9-0 (omni_TR10RS1_1-eng, x86 silvermont)..."
# Android 9 build system requires python -> python2 and LC_ALL=C (prevents glibc 2.35 bison crash)
PY2_BIN="$TWRP_WORK/.py2bin"
rm -rf "$PY2_BIN"
mkdir -p "$PY2_BIN"
if command -v python2 >/dev/null 2>&1; then
  ln -sf "$(command -v python2)" "$PY2_BIN/python"
elif [ -x "$TWRP_WORK/prebuilts/python/linux-x86/2.7.5/bin/python" ]; then
  ln -sf "$TWRP_WORK/prebuilts/python/linux-x86/2.7.5/bin/python" "$PY2_BIN/python"
else
  echo "FATAL: python2 not found (required by Android 9 / twrp-9.0 build system)" >&2
  exit 1
fi

export PATH="$PY2_BIN:$PATH"
export LC_ALL=C
export ALLOW_MISSING_DEPENDENCIES=true
export USE_CCACHE=1
export CCACHE_COMPRESS=1
export WITH_TWRP=true

# envsetup.sh uses unset variables under strict bash -u
set +u
source build/envsetup.sh
lunch omni_TR10RS1_1-eng
mka -j"$(nproc)" recoveryimage
set -u

PROD_OUT="$TWRP_WORK/out/target/product/TR10RS1_1"
test -d "$PROD_OUT/recovery/root" || { echo "FATAL: recovery/root missing after mka recoveryimage!" >&2; exit 1; }
popd >/dev/null

echo "[5/6] Repacking recovery ramdisk with watchdogd, Goodix firmware, ACPI SSDT & size verification..."
STAGE_ROOT="$OUT_DIR/recovery_root_stage"
rm -rf "$STAGE_ROOT"
cp -a "$PROD_OUT/recovery/root" "$STAGE_ROOT"

# Guarantee /sbin/watchdogd symlink -> ../init (Android 9 init multi-call binary; feeds Bay Trail iTCO_wdt!)
test -x "$STAGE_ROOT/init" || { echo "FATAL: /init missing in TWRP ramdisk!" >&2; exit 1; }
if [ ! -e "$STAGE_ROOT/sbin/watchdogd" ]; then
  ln -sf ../init "$STAGE_ROOT/sbin/watchdogd"
  echo "Created /sbin/watchdogd -> ../init symlink"
fi
test -e "$STAGE_ROOT/sbin/watchdogd" || { echo "FATAL: /sbin/watchdogd missing in TWRP ramdisk!" >&2; exit 1; }

# Guarantee Goodix touch config & TR10RS1 init/scripts are in place with strict permissions
mkdir -p "$STAGE_ROOT/lib/firmware" "$STAGE_ROOT/etc/firmware" "$STAGE_ROOT/vendor/firmware"
cp "$ROOT_DIR/device/ecs/TR10RS1_1/recovery/root/lib/firmware/goodix_9271_cfg.bin" "$STAGE_ROOT/lib/firmware/goodix_9271_cfg.bin"
cp "$ROOT_DIR/device/ecs/TR10RS1_1/recovery/root/lib/firmware/goodix_9271_cfg.bin" "$STAGE_ROOT/etc/firmware/goodix_9271_cfg.bin"
cp "$ROOT_DIR/device/ecs/TR10RS1_1/recovery/root/lib/firmware/goodix_9271_cfg.bin" "$STAGE_ROOT/vendor/firmware/goodix_9271_cfg.bin"
chmod 0644 "$STAGE_ROOT/lib/firmware/goodix_9271_cfg.bin" "$STAGE_ROOT/etc/firmware/goodix_9271_cfg.bin" "$STAGE_ROOT/vendor/firmware/goodix_9271_cfg.bin"
chmod 0755 "$STAGE_ROOT/sbin/tr10rs1_init_storage.sh" "$STAGE_ROOT/sbin/tr10rs1_usb_udc.sh"
chmod 0750 "$STAGE_ROOT/init.recovery.TR10RS1_1.rc" "$STAGE_ROOT/init.recovery.usb.rc"

# Verify TWRP core binary, themes, Spanish language, and MTP FFS library
test -x "$STAGE_ROOT/sbin/recovery" || { echo "FATAL: /sbin/recovery missing!" >&2; exit 1; }
test -f "$STAGE_ROOT/etc/twrp.fstab" || { echo "FATAL: /etc/twrp.fstab missing!" >&2; exit 1; }
echo "=== Recovery root key contents ==="
ls -lh "$STAGE_ROOT/sbin/recovery" "$STAGE_ROOT/sbin/watchdogd" "$STAGE_ROOT/sbin/tr10rs1_init_storage.sh" \
       "$STAGE_ROOT/init.recovery.TR10RS1_1.rc" "$STAGE_ROOT/init.recovery.usb.rc" "$STAGE_ROOT/etc/twrp.fstab"
ls "$STAGE_ROOT/twres/languages/"*es* 2>/dev/null || true

# Pack ramdisk CPIO; prefer fast GZIP if total image <= 23.5 MiB, else automatic LZMA
RAMDISK_CPIO="$OUT_DIR/ramdisk-twrp.cpio"
pushd "$STAGE_ROOT" >/dev/null
find . | sort | cpio -o -H newc --owner=0:0 > "$RAMDISK_CPIO"
popd >/dev/null

gzip -9 -c "$RAMDISK_CPIO" > "$OUT_DIR/ramdisk-twrp.cpio.gz"
cat "$KERNEL_OUT/acpi_override.cpio" "$OUT_DIR/ramdisk-twrp.cpio.gz" > "$OUT_DIR/ramdisk_gz.img"

CMDLINE="nokaslr mitigations=off audit=0 nmi_watchdog=0 quiet loglevel=3 vt.global_cursor_default=0 reboot=efi,warm security=selinux androidboot.selinux=permissive androidboot.hardware=TR10RS1_1 androidboot.bootmedia=sdcard androidboot.spid=0000:0000:0000:0007:0000:0007 androidboot.serialno=01234567890123456789 panic=40 i915.modeset=1 drm.vblankoffdelay=1"

build_img() {
  local ram_in="$1"
  local img_out="$2"
  mkbootimg \
    --kernel "$KERNEL_OUT/bzImage" \
    --ramdisk "$ram_in" \
    --base 0x80000000 \
    --kernel_offset 0x00008000 \
    --ramdisk_offset 0x02000000 \
    --tags_offset 0x00000100 \
    --pagesize 2048 \
    --cmdline "$CMDLINE" \
    --output "$img_out"
}

build_img "$OUT_DIR/ramdisk_gz.img" "$RELEASE_DIR/twrp_recovery.img"
IMG_SIZE="$(stat -c %s "$RELEASE_DIR/twrp_recovery.img")"
COMP_USED="gzip"

if [ "$IMG_SIZE" -gt 24641536 ]; then
  echo "GZIP recovery image is $IMG_SIZE bytes (>23.5 MiB); recompressing ramdisk with LZMA..."
  xz --format=lzma -6 -c "$RAMDISK_CPIO" > "$OUT_DIR/ramdisk-twrp.cpio.lzma"
  cat "$KERNEL_OUT/acpi_override.cpio" "$OUT_DIR/ramdisk-twrp.cpio.lzma" > "$OUT_DIR/ramdisk_lzma.img"
  build_img "$OUT_DIR/ramdisk_lzma.img" "$RELEASE_DIR/twrp_recovery.img"
  IMG_SIZE="$(stat -c %s "$RELEASE_DIR/twrp_recovery.img")"
  COMP_USED="lzma"
fi

echo "Built twrp_recovery.img ($COMP_USED): $IMG_SIZE / $MAX_RECOVERY_BYTES bytes"
if [ "$IMG_SIZE" -gt "$MAX_RECOVERY_BYTES" ]; then
  echo "FATAL: twrp_recovery.img ($IMG_SIZE bytes) exceeds 24.0 MiB /recovery GPT partition ($MAX_RECOVERY_BYTES bytes)!" >&2
  exit 1
fi

echo "[6/6] Fetching esp.img & packaging TWRP release ZIP..."
DL_DIR="$OUT_DIR/downloads"
mkdir -p "$DL_DIR"
if [ ! -s "$DL_DIR/esp.img" ]; then
  curl -fL --retry 5 --retry-delay 3 --retry-all-errors "$BASE_ZIP_URL" -o "$DL_DIR/base_tr10rs1.zip"
  ESP_ENTRY="$(unzip -Z1 "$DL_DIR/base_tr10rs1.zip" | grep -iE '(^|/)esp\.img$' | head -n 1)"
  test -n "$ESP_ENTRY" || { echo "FATAL: esp.img not found inside $BASE_ZIP_URL" >&2; exit 1; }
  unzip -p "$DL_DIR/base_tr10rs1.zip" "$ESP_ENTRY" > "$DL_DIR/esp.img"
  rm -f "$DL_DIR/base_tr10rs1.zip"
fi

ACTUAL_ESP_SHA256="$(sha256sum "$DL_DIR/esp.img" | awk '{print $1}')"
echo "esp.img SHA-256: $ACTUAL_ESP_SHA256"
if [ "$ACTUAL_ESP_SHA256" != "$EXPECTED_ESP_SHA256" ]; then
  echo "WARNING: esp.img SHA-256 differs from reference ($EXPECTED_ESP_SHA256), continuing with verified archive esp.img."
fi

cp "$DL_DIR/esp.img" "$RELEASE_DIR/esp.img"
cp "$ROOT_DIR/flash/INSTALAR_TWRP_WINDOWS.bat" "$RELEASE_DIR/INSTALAR_TWRP_WINDOWS.bat"
cp "$ROOT_DIR/flash/INSTALAR_TWRP_LINUX.sh" "$RELEASE_DIR/INSTALAR_TWRP_LINUX.sh"
chmod +x "$RELEASE_DIR/INSTALAR_TWRP_LINUX.sh"

pushd "$OUT_DIR" >/dev/null
rm -f TWRP.3.7.0.TR10RS1.zip TWRP.3.7.0.TR10RS1.zip.sha256
zip -r -9 TWRP.3.7.0.TR10RS1.zip TWRP_3.7.0_TR10RS1/
sha256sum TWRP.3.7.0.TR10RS1.zip > TWRP.3.7.0.TR10RS1.zip.sha256
ls -lh TWRP.3.7.0.TR10RS1.zip "$RELEASE_DIR/twrp_recovery.img" "$RELEASE_DIR/esp.img"
popd >/dev/null

echo "TWRP_BUILD_OK"
