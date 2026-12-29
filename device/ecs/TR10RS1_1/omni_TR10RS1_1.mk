# TWRP 3.7.0_9-0 product configuration for Canaima / ECS TR10RS1 (baylake / TR10RS1_1)
$(call inherit-product, $(SRC_TARGET_DIR)/product/embedded.mk)

PRODUCT_NAME := omni_TR10RS1_1
PRODUCT_DEVICE := TR10RS1_1
PRODUCT_BRAND := i-Buddie
PRODUCT_MODEL := TR10RS1
PRODUCT_MANUFACTURER := ECS
PRODUCT_GMS_CLIENTID_BASE := android-ecs

# Recovery watchdogd (keeps Intel Bay Trail iTCO_wdt fed so BIOS never hard-reboots at 60s)
PRODUCT_PACKAGES += \
    watchdogd

# Default recovery properties (ADB + MTP over USB ConfigFS, Caracas TZ, permissive)
PRODUCT_DEFAULT_PROPERTY_OVERRIDES += \
    ro.product.board=baylake \
    ro.board.platform=baytrail \
    ro.sf.lcd_density=160 \
    ro.secure=0 \
    ro.adb.secure=0 \
    ro.debuggable=1 \
    persist.sys.timezone=America/Caracas \
    sys.usb.configfs=1 \
    persist.sys.usb.config=mtp,adb \
    sys.usb.config=mtp,adb
