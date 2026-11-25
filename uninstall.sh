#!/system/bin/sh

# Generated profiles are Native OverlayFS mounts or bind mounts and disappear on reboot.
# Never delete or restore files in /vendor or /data/vendor/thermal/config here.
MODDIR=${0%/*}

listener_running() {
    cmdline=$(tr '\000' ' ' 2>/dev/null < "/proc/$watcher_pid/cmdline") || return 1
    case "$cmdline" in
        "$MODDIR/charge-uevent $MODDIR "|*busybox*uevent*"$MODDIR/charge-event.sh "*) return 0 ;;
        *) return 1 ;;
    esac
}

if [ -f "$MODDIR/runtime/charge-uevent.pid" ]; then
    watcher_pid=$(cat "$MODDIR/runtime/charge-uevent.pid" 2>/dev/null)
    case "$watcher_pid" in
        ''|*[!0-9]*) ;;
        *)
            if listener_running; then
                kill "$watcher_pid" 2>/dev/null
                attempts=0
                while listener_running; do
                    if [ "$attempts" -ge 50 ]; then
                        echo "ChargeSpeedAdjuster: listener has not stopped; cannot safely reset charging controls." >&2
                        exit 1
                    fi
                    sleep 0.1
                    attempts=$((attempts + 1))
                done
            fi
            ;;
    esac
fi
for control in \
    /sys/class/qcom-battery/thermal_remove \
    /sys/class/qcom-battery/wls_thermal_remove \
    /sys/class/qcom-battery/remove_temp_limit; do
    [ ! -e "$control" ] || echo 0 > "$control" 2>/dev/null
done
echo "ChargeSpeedAdjuster: reboot to remove the thermal overlays and mounts."
