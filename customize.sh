#!/system/bin/sh
[ "$KSU" = true ] || abort "Install using KernelSU Next Manager."
grep -qw overlay /proc/filesystems || abort "This kernel requires OverlayFS support."
touch "$MODPATH/skip_mount" || abort "Cannot disable external module mounting."

SKIPUNZIP=0
REPLACE=""

ui_print " "
ui_print "*******************"
ui_print "- Device information"
ui_print "- SDK: $(getprop ro.build.version.sdk)"
ui_print "- Manufacturer: $(getprop ro.fota.oem)"
ui_print "- Device codename: $(getprop ro.product.device)"
ui_print "- Android version: Android $(getprop ro.build.version.release)"
ui_print "*******************"

if [ "$(getprop ro.fota.oem)" != "Xiaomi" ]; then
    abort "This module supports Xiaomi devices only."
fi

if [ ! -d /data/vendor/thermal/config ]; then
    abort "Xiaomi thermal profile directory was not found."
fi

ui_print "- Installing the current-stock thermal profile generator"
ui_print "- Stock and /data files will not be overwritten"
ui_print "- Generated profiles will overlay /vendor/etc and mount over Xiaomi's /data cache"
ui_print "- Battery limits are removed; FCC and wireless charging use relaxed mapped curves"
ui_print "- An empty Xiaomi writable profile directory is supported"
ui_print "- An OS/profile change will force regeneration from the new sources"

# Remove only this installation's obsolete generated files.
module_root=$(readlink -f "$MODPATH") || abort "Invalid module path."
case "$module_root" in ""|/|/data|/data/adb|/data/adb/modules|/data/adb/modules_update) abort "Unsafe module path." ;; esac
[ -f "$module_root/module.prop" ] || abort "Module metadata is missing."
for stale in system runtime; do
    resolved=$(readlink -f "$module_root/$stale") || abort "Invalid cache path."
    [ "$resolved" = "$module_root/$stale" ] || abort "Cache path escapes module."
    rm -rf -- "$resolved" || abort "Cannot clear old generated files."
done
rm -f "$MODPATH/thermal-bat"

chmod 755 \
    "$MODPATH/native-overlay.sh" \
    "$MODPATH/charge-event.sh" \
    "$MODPATH/charge-uevent" \
    "$MODPATH/edit.sh" \
    "$MODPATH/module-status.sh" \
    "$MODPATH/patch-thermal.sh" \
    "$MODPATH/post-fs-data.sh" \
    "$MODPATH/service.sh" \
    "$MODPATH/uninstall.sh" \
    "$MODPATH/miui-thermal" || abort "Cannot set module executable permissions."

# Validate compatibility and prepare the first cache now. No profiles are
# mounted during installation; post-fs-data.sh applies them after reboot.
if ! sh "$MODPATH/edit.sh" generate; then
    abort "Failed to generate validated thermal profiles from current stock."
fi

ui_print "- Profile generation, charging patch, vendor-overlay staging, and crypto validation succeeded"
ui_print "- Runtime failures will mark the module description with [MODULE INACTIVE]"
ui_print "- Reboot to apply the reversible vendor overlay and data-directory mount"
