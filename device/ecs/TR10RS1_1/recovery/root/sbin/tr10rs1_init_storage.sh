#!/sbin/sh
export PATH=/sbin:/system/bin
# Dynamic block device mapper & graphics helper for Canaima TR10RS1 on Kernel 6.6 LTS
# Resolves GPT PARTNAME -> /dev/block/by-name/<name> regardless of mmcblk0/1/2 probe order.

LOG=/tmp/tr10rs1_storage.log
mkdir -p /dev/block/by-name /dev/block/platform/80860F14:00/by-name /dev/graphics

# Ensure fbdev node exists at /dev/graphics/fb0 for minuitwrp fallback
if [ -c /dev/fb0 ] && [ ! -e /dev/graphics/fb0 ]; then
    ln -sf /dev/fb0 /dev/graphics/fb0
elif [ -c /dev/graphics/fb0 ] && [ ! -e /dev/fb0 ]; then
    ln -sf /dev/graphics/fb0 /dev/fb0
fi

# Wait up to 6 seconds for internal eMMC GPT partitions (system/data) to finish probing
INTERNAL_DEV=""
i=0
while [ "$i" -lt 60 ]; do
    for uev in /sys/class/block/mmcblk*p*/uevent; do
        [ -r "$uev" ] || continue
        pname=""
        devname=""
        while IFS='=' read -r k v; do
            case "$k" in
                PARTNAME) pname="$v" ;;
                DEVNAME) devname="$v" ;;
            esac
        done < "$uev"
        if [ "$pname" = "system" ] || [ "$pname" = "data" ]; then
            INTERNAL_DEV="${devname%p*}"
            break 2
        fi
    done
    sleep 0.1 2>/dev/null || usleep 100000 2>/dev/null || sleep 1
    i=$((i + 1))
done

echo "=== tr10rs1_init_storage.sh (wait=$i, internal=${INTERNAL_DEV:-none}) ===" >> "$LOG"

# Map all internal eMMC GPT partitions to /dev/block/by-name/<PARTNAME>
if [ -n "$INTERNAL_DEV" ]; then
    for uev in /sys/class/block/${INTERNAL_DEV}p*/uevent; do
        [ -r "$uev" ] || continue
        pname=""
        devname=""
        while IFS='=' read -r k v; do
            case "$k" in
                PARTNAME) pname="$v" ;;
                DEVNAME) devname="$v" ;;
            esac
        done < "$uev"
        if [ -n "$pname" ] && [ -n "$devname" ] && [ -b "/dev/block/$devname" ]; then
            ln -sf "/dev/block/$devname" "/dev/block/by-name/$pname"
            ln -sf "/dev/block/$devname" "/dev/block/platform/80860F14:00/by-name/$pname"
            echo "  by-name/$pname -> /dev/block/$devname" >> "$LOG"
        fi
    done
fi

# Map external MicroSD (any mmcblk device that is NOT the internal eMMC)
for blk in /sys/class/block/mmcblk[0-9]; do
    [ -d "$blk" ] || continue
    bname="${blk##*/}"
    [ "$bname" = "$INTERNAL_DEV" ] && continue
    # Skip boot/rpmb subdevices (mmcblkXboot0, mmcblkXrpmb)
    case "$bname" in
        *boot*|*rpmb*) continue ;;
    esac
    if [ -b "/dev/block/$bname" ]; then
        ln -sf "/dev/block/$bname" /dev/block/tr10rs1_extsd
        echo "  tr10rs1_extsd -> /dev/block/$bname" >> "$LOG"
        if [ -b "/dev/block/${bname}p1" ]; then
            ln -sf "/dev/block/${bname}p1" /dev/block/tr10rs1_extsd1
            echo "  tr10rs1_extsd1 -> /dev/block/${bname}p1" >> "$LOG"
        fi
        break
    fi
done

# Backwards compatibility with PotatoCharge TR10FMT1 / TR10DATA auto-format markers
# (runs only once when a freshly repartitioned tablet enters TWRP)
if [ ! -f /tmp/.tr10_fmt_checked ] && [ -n "$INTERNAL_DEV" ]; then
    touch /tmp/.tr10_fmt_checked
    MKE2FS=""
    for bin in /sbin/mke2fs /system/bin/mke2fs /sbin/make_ext4fs; do
        [ -x "$bin" ] && { MKE2FS="$bin"; break; }
    done
    if [ -n "$MKE2FS" ]; then
        for part in factory config cache logs system; do
            dev="/dev/block/by-name/$part"
            if [ -b "$dev" ]; then
                sig="$(dd if="$dev" bs=8 count=1 2>/dev/null)"
                if [ "$sig" = "TR10FMT1" ]; then
                    echo "Auto-formatting $part ($dev)..." >> "$LOG"
                    "$MKE2FS" -t ext4 -F "$dev" >> "$LOG" 2>&1
                fi
            fi
        done
        DATA_DEV="/dev/block/by-name/data"
        MISC_DEV="/dev/block/by-name/misc"
        NEED_DATA=0
        MISC_HIT=0
        if [ -b "$DATA_DEV" ] && [ "$(dd if="$DATA_DEV" bs=8 count=1 2>/dev/null)" = "TR10FMT1" ]; then
            NEED_DATA=1
        fi
        if [ -b "$MISC_DEV" ] && [ "$(dd if="$MISC_DEV" bs=512 skip=128 count=1 2>/dev/null | dd bs=8 count=1 2>/dev/null)" = "TR10DATA" ]; then
            NEED_DATA=1
            MISC_HIT=1
        fi
        if [ "$NEED_DATA" = "1" ] && [ -b "$DATA_DEV" ]; then
            echo "Auto-formatting data ($DATA_DEV)..." >> "$LOG"
            "$MKE2FS" -t ext4 -F -b 4096 "$DATA_DEV" >> "$LOG" 2>&1
            if [ "$MISC_HIT" = "1" ] && [ -b "$MISC_DEV" ]; then
                dd if=/dev/zero of="$MISC_DEV" bs=512 seek=128 count=1 conv=notrunc 2>/dev/null || true
            fi
        fi
    fi
fi

exit 0
