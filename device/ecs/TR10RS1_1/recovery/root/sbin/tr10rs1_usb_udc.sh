#!/sbin/sh
export PATH=/sbin:/system/bin
# Dynamic UDC detection & binding for Intel Bay Trail DWC3 USB ConfigFS in TWRP

MODE="${1:-bind}"
UDC=""
i=0
while [ "$i" -lt 40 ]; do
    UDC="$(ls /sys/class/udc 2>/dev/null | head -n 1)"
    [ -n "$UDC" ] && break
    sleep 0.1 2>/dev/null || usleep 100000 2>/dev/null || sleep 1
    i=$((i + 1))
done

[ -n "$UDC" ] || exit 0
setprop sys.usb.controller "$UDC"

if [ "$MODE" = "bind" ] && [ -w /config/usb_gadget/g1/UDC ]; then
    CUR="$(cat /config/usb_gadget/g1/UDC 2>/dev/null)"
    if [ "$CUR" != "$UDC" ]; then
        echo "$UDC" > /config/usb_gadget/g1/UDC 2>/dev/null || true
    fi
fi

exit 0
