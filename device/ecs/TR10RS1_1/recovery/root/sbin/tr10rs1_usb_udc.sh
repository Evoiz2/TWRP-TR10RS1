#!/sbin/sh
export PATH=/sbin:/system/bin
# Dynamic UDC detection & FunctionFS-aware binding for Intel Bay Trail DWC3 USB ConfigFS

MODE="${1:-bind}"
CFG="${2:-}"
G="/sys/kernel/config/usb_gadget/g1"

UDC=""
i=0
while [ "$i" -lt 40 ]; do
    UDC="$(ls /sys/class/udc 2>/dev/null | head -n 1)"
    [ -n "$UDC" ] && break
    usleep 100000 2>/dev/null || sleep 1
    i=$((i + 1))
done

[ -n "$UDC" ] || exit 0
setprop sys.usb.controller "$UDC"

[ "$MODE" = "bind" ] || exit 0
[ -w "$G/UDC" ] || exit 0

[ -n "$CFG" ] || CFG="$(getprop sys.usb.config)"

# Wait for FunctionFS endpoints (adb and/or mtp) to be opened by adbd / twrpmtp-ffs
# before writing UDC, otherwise dwc3 returns -ENODEV.
i=0
while [ "$i" -lt 30 ]; do
    ADB_OK=1
    MTP_OK=1
    case "$CFG" in
        *adb*) [ -e /dev/usb-ffs/adb/ep1 ] || ADB_OK=0 ;;
    esac
    case "$CFG" in
        *mtp*) [ -e /dev/usb-ffs/mtp/ep1 ] || MTP_OK=0 ;;
    esac
    if [ "$ADB_OK" -eq 1 ] && [ "$MTP_OK" -eq 1 ]; then
        CUR="$(cat "$G/UDC" 2>/dev/null)"
        if [ "$CUR" != "$UDC" ]; then
            echo "$UDC" > "$G/UDC" 2>/dev/null || true
        fi
        CUR="$(cat "$G/UDC" 2>/dev/null)"
        [ "$CUR" = "$UDC" ] && exit 0
    fi
    usleep 100000 2>/dev/null || sleep 1
    i=$((i + 1))
done

# Fallback: if mtp,adb timed out waiting for mtp ep1, keep ADB functional so host never loses ADB
if [ "$CFG" = "mtp,adb" ] && [ -e /dev/usb-ffs/adb/ep1 ] && [ ! -e /dev/usb-ffs/mtp/ep1 ]; then
    echo "none" > "$G/UDC" 2>/dev/null || true
    rm -f "$G/configs/b.1/f1" "$G/configs/b.1/f2" 2>/dev/null || true
    ln -sf "$G/functions/ffs.adb" "$G/configs/b.1/f1" 2>/dev/null || true
    echo "$UDC" > "$G/UDC" 2>/dev/null || true
fi

exit 0
