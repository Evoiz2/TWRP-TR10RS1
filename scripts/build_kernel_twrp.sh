#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${OUT_DIR:-$ROOT_DIR/out/kernel_out}"
LINUX_DIR="${LINUX_DIR:-$ROOT_DIR/work/linux}"
KERNEL_REPO="${KERNEL_REPO:-https://github.com/Evoiz2/kernel-tr10rs1-6.6.git}"
KERNEL_BRANCH="${KERNEL_BRANCH:-tr10rs1-6.6}"
# Pinned exact commit SHA (tag tr10rs1-6.6-r2 over Darkmatter-kernel crimson @ 447ff15)
KERNEL_COMMIT="${KERNEL_COMMIT:-586078ef160639d45fa8b9ea4ff7d5ad7c2a197f}"

mkdir -p "$OUT_DIR" "$(dirname "$LINUX_DIR")"

if [ ! -d "$LINUX_DIR/.git" ]; then
  echo "[1/4] Fetching pinned kernel $KERNEL_REPO @ $KERNEL_COMMIT ($KERNEL_BRANCH)..."
  mkdir -p "$LINUX_DIR"
  git -C "$LINUX_DIR" init -q
  git -C "$LINUX_DIR" remote add origin "$KERNEL_REPO"
  git -C "$LINUX_DIR" fetch --depth=1 origin "$KERNEL_COMMIT"
  git -C "$LINUX_DIR" checkout -q --detach FETCH_HEAD
else
  CUR_SHA="$(git -C "$LINUX_DIR" rev-parse HEAD 2>/dev/null || true)"
  if [ "$CUR_SHA" != "$KERNEL_COMMIT" ]; then
    echo "[1/4] Updating cached kernel tree to pinned commit $KERNEL_COMMIT..."
    git -C "$LINUX_DIR" remote set-url origin "$KERNEL_REPO"
    git -C "$LINUX_DIR" fetch --depth=1 origin "$KERNEL_COMMIT"
    git -C "$LINUX_DIR" checkout -q --detach FETCH_HEAD
  fi
fi

ACTUAL_SHA="$(git -C "$LINUX_DIR" rev-parse HEAD)"
if [ "$ACTUAL_SHA" != "$KERNEL_COMMIT" ]; then
  echo "FATAL: kernel HEAD ($ACTUAL_SHA) does not match pinned KERNEL_COMMIT ($KERNEL_COMMIT)!" >&2
  exit 1
fi
echo "Pinned kernel verified: $ACTUAL_SHA"

CC_BIN="${CC_BIN:-clang}"
LLVM_FLAG=""
if [ "${LLVM:-1}" = "1" ] && command -v clang >/dev/null 2>&1; then
  CC_BIN=clang
  LLVM_FLAG="LLVM=1"
else
  CC_BIN=gcc
fi
USE_CCACHE="${USE_CCACHE:-1}"
if [ "$USE_CCACHE" = "1" ] && command -v ccache >/dev/null 2>&1; then
  CC_WRAPPER="ccache $CC_BIN"
else
  CC_WRAPPER="$CC_BIN"
fi

echo "[2/4] Configuring lean recovery Kernel 6.6 LTS (CC=$CC_WRAPPER ${LLVM_FLAG})..."
mkdir -p "$LINUX_DIR/firmware_tr10rs1"
cp "$ROOT_DIR/device/ecs/TR10RS1_1/recovery/root/lib/firmware/goodix_9271_cfg.bin" \
   "$LINUX_DIR/firmware_tr10rs1/goodix_9271_cfg.bin"

pushd "$LINUX_DIR" >/dev/null
make ARCH=x86_64 $LLVM_FLAG CC="$CC_WRAPPER" HOSTCC="$CC_BIN" android-x86_64_defconfig
./scripts/kconfig/merge_config.sh -m .config "$ROOT_DIR/kernel/tr10rs1_66_twrp.fragment"
make ARCH=x86_64 $LLVM_FLAG CC="$CC_WRAPPER" HOSTCC="$CC_BIN" olddefconfig

echo "=== Verifying critical recovery Kernel 6.6 options ==="
MISSING=0
for req in CONFIG_64BIT CONFIG_IA32_EMULATION CONFIG_MSILVERMONT CONFIG_KERNEL_XZ \
           CONFIG_RD_GZIP CONFIG_RD_LZMA CONFIG_RD_XZ CONFIG_EFI_BOOTLOADER_CONTROL \
           CONFIG_DRM_I915 CONFIG_DRM_FBDEV_EMULATION CONFIG_PWM_LPSS CONFIG_BACKLIGHT_PWM \
           CONFIG_ACPI_TABLE_UPGRADE CONFIG_PINCTRL_BAYTRAIL CONFIG_TOUCHSCREEN_GOODIX \
           CONFIG_INPUT_SOC_BUTTON_ARRAY CONFIG_KEYBOARD_GPIO CONFIG_ASHMEM \
           CONFIG_WDAT_WDT CONFIG_ITCO_WDT CONFIG_INTEL_SOC_DTS_THERMAL \
           CONFIG_REGULATOR CONFIG_XPOWER_PMIC_OPREGION \
           CONFIG_IIO CONFIG_AXP288_ADC CONFIG_AXP288_FUEL_GAUGE \
           CONFIG_AXP288_CHARGER CONFIG_EXTCON_AXP288 CONFIG_INPUT_AXP20X_PEK \
           CONFIG_MMC_BLOCK CONFIG_EXT4_FS CONFIG_F2FS_FS CONFIG_EXFAT_FS \
           CONFIG_NTFS3_FS CONFIG_FUSE_FS CONFIG_USB_DWC3 CONFIG_PHY_TUSB1210 CONFIG_USB_XHCI_HCD \
           CONFIG_USB_STORAGE CONFIG_USB_CONFIGFS CONFIG_USB_CONFIGFS_F_FS; do
  if ! grep -q "^${req}=y$" .config; then
    echo "FATAL: ${req}=y missing in .config!" >&2
    MISSING=1
  fi
done
if ! grep -q '^CONFIG_MMC_BLOCK_MINORS=32$' .config; then
  echo "FATAL: CONFIG_MMC_BLOCK_MINORS=32 missing!" >&2
  MISSING=1
fi
[ "$MISSING" -eq 0 ] || exit 1

echo "[3/4] Building lean bzImage..."
make -j"$(nproc)" ARCH=x86_64 $LLVM_FLAG CC="$CC_WRAPPER" HOSTCC="$CC_BIN" bzImage
if [ "$USE_CCACHE" = "1" ] && command -v ccache >/dev/null 2>&1; then
  ccache -s || true
fi
cp arch/x86/boot/bzImage "$OUT_DIR/bzImage"
popd >/dev/null

echo "[4/4] Compiling ACPI SSDT (Goodix GT9271 -> touch.aml) & early initrd CPIO..."
ACPI_STAGE="$ROOT_DIR/work/acpi_stage"
rm -rf "$ACPI_STAGE"
mkdir -p "$ACPI_STAGE/kernel/firmware/acpi"
# Keep filename <= 18 chars (touch.aml) to avoid Linux MAX_CPIO_FILE_NAME warning
iasl -p "$ACPI_STAGE/kernel/firmware/acpi/touch" "$ROOT_DIR/kernel/acpi/goodix_gt9271.asl"
cp "$ACPI_STAGE/kernel/firmware/acpi/touch.aml" "$OUT_DIR/touch.aml"

pushd "$ACPI_STAGE" >/dev/null
find kernel | sort | cpio -o -H newc > "$OUT_DIR/acpi_override.cpio"
popd >/dev/null

mkdir -p "$ROOT_DIR/device/ecs/TR10RS1_1/prebuilt"
cp "$OUT_DIR/bzImage" "$ROOT_DIR/device/ecs/TR10RS1_1/prebuilt/bzImage"

file "$OUT_DIR/bzImage"
ls -lh "$OUT_DIR/bzImage" "$OUT_DIR/acpi_override.cpio"
echo "TWRP_KERNEL_BUILD_OK"
