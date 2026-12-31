# BoardConfig for Canaima / ECS TR10RS1 (TR10RS1_1 / baylake)
# Intel Atom Z3735F (Bay Trail Silvermont, SSE4.2, NO AVX/AVX2) + Kernel 6.6 LTS

DEVICE_PATH := device/ecs/TR10RS1_1

# Architecture: pure 32-bit x86 (Silvermont SSE4.2) running on 64-bit Kernel 6.6 (IA32_EMULATION)
# Keeps recovery image compact (<24 MiB partition limit) and 100% compatible with x86 TR10RS1 ZIPs
TARGET_ARCH := x86
TARGET_ARCH_VARIANT := silvermont
TARGET_CPU_ABI := x86
TARGET_CPU_ABI2 :=
TARGET_CPU_SMP := true

TARGET_NO_BOOTLOADER := true
TARGET_BOARD_PLATFORM := baytrail
TARGET_BOOTLOADER_BOARD_NAME := baylake

# Prebuilt Kernel 6.6 LTS (compiled from Evoiz2/kernel-tr10rs1-6.6 @ pinned SHA by scripts/build_kernel_twrp.sh)
TARGET_PREBUILT_KERNEL := $(DEVICE_PATH)/prebuilt/bzImage
BOARD_KERNEL_BASE := 0x80000000
BOARD_KERNEL_PAGESIZE := 2048
BOARD_MKBOOTIMG_ARGS := --kernel_offset 0x00008000 --ramdisk_offset 0x02000000 --tags_offset 0x00000100
BOARD_KERNEL_CMDLINE := nokaslr mitigations=off audit=0 nmi_watchdog=0 quiet loglevel=3 vt.global_cursor_default=0 reboot=efi,warm security=selinux androidboot.selinux=permissive androidboot.hardware=TR10RS1_1 androidboot.bootmedia=sdcard androidboot.spid=0000:0000:0000:0007:0000:0007 androidboot.serialno=01234567890123456789 panic=40 i915.modeset=1 drm.vblankoffdelay=1

# Exact GPT partition sizes from flash/partition.tbl (512-byte sectors)
# recovery = 49152 sectors = 25,165,824 bytes (24.0 MiB HARD LIMIT)
BOARD_BOOTIMAGE_PARTITION_SIZE := 25165824
BOARD_RECOVERYIMAGE_PARTITION_SIZE := 25165824
BOARD_SYSTEMIMAGE_PARTITION_SIZE := 2147483648
BOARD_CACHEIMAGE_PARTITION_SIZE := 134217728
BOARD_FLASH_BLOCK_SIZE := 131072
BOARD_HAS_LARGE_FILESYSTEM := true
TARGET_USERIMAGES_USE_EXT4 := true
TARGET_USERIMAGES_USE_F2FS := true
BOARD_CACHEIMAGE_FILE_SYSTEM_TYPE := ext4

# TWRP 3.7.0_9-0 core configuration
RECOVERY_VARIANT := twrp
TW_DEVICE_VERSION := TR10RS1
TW_THEME := landscape_hdpi
TW_EXTRA_LANGUAGES := true
TW_DEFAULT_LANGUAGE := es

# Display & Graphics: Intel Bay Trail i915drmfb 1280x800 (auto-detects vi.red.offset=16 -> GGL_PIXEL_FORMAT_BGRA_8888
# natively inside pixelflinger WITHOUT triggering RECOVERY_BGRA's slow 4 MB per-frame CPU byte-swap loop!)
TARGET_RECOVERY_FSTAB := $(DEVICE_PATH)/recovery/root/etc/twrp.fstab
TW_BRIGHTNESS_PATH := "/sys/class/backlight/intel_backlight/brightness"
TW_MAX_BRIGHTNESS := 100
TW_DEFAULT_BRIGHTNESS := 25
TW_SCREEN_BLANK_ON_BOOT := false

# Power / Battery: AXP288 calibrated Fuel Gauge (6456 mAh + RS1_TCL_8100 OCV curve)
TW_CUSTOM_BATTERY_PATH := "/sys/class/power_supply/axp288_fuel_gauge"
TW_NO_BATT_PERCENT := false

# Storage & Filesystems (modern ext4, F2FS, exFAT, NTFS-3G, MTP via FunctionFS ConfigFS)
TW_USE_TOOLBOX := true
TW_INCLUDE_NTFS_3G := true
TW_NO_EXFAT_FUSE := false
TW_EXCLUDE_DEFAULT_USB_INIT := true
TARGET_USE_CUSTOM_LUN_FILE_PATH := /sys/kernel/config/usb_gadget/g1/functions/mass_storage.0/lun.%d/file

# Size trims to keep recovery.img well under 24 MiB without losing any recovery functionality
TW_EXCLUDE_SUPERSU := true
TW_EXCLUDE_TWRPAPP := true
TW_EXCLUDE_PYTHON := true
TW_EXCLUDE_NANO := true
TW_INCLUDE_CRYPTO := false
TW_NO_HAPTICS := true
# Leave TW_NO_SCREEN_TIMEOUT unset (TWRP checks ifdef, so setting it to false actually disabled timeout!)
RECOVERY_SDCARD_ON_DATA := true
BOARD_SUPPRESS_SECURE_ERASE := true

# Avoid missing platform-specific rules in minimal manifest
ALLOW_MISSING_DEPENDENCIES := true
