#!/system/bin/sh
# KernelSU Next runs this blocking stage before Android services start.
MODDIR=${0%/*}
LOG="$MODDIR/runtime/post-fs-data.log"
STATUS="$MODDIR/module-status.sh"

[ ! -f "$MODDIR/disable" ] && [ ! -f "$MODDIR/remove" ] || exit 0
mkdir -p "$MODDIR/runtime"
sh "$STATUS" fail boot "profile generation and mounting did not complete" || true
if ! sh "$MODDIR/edit.sh" boot > "$LOG" 2>&1; then
    echo "ChargeSpeedAdjuster: generation/mount failed; using current stock profiles" >> "$LOG"
    sh "$STATUS" fail boot "profile generation or mounting failed" || \
        echo "ChargeSpeedAdjuster: ERROR: could not update module inactive status" >> "$LOG"
    exit 0
fi

# Keep the module marked inactive until service verification completes.
sh "$STATUS" fail service "late overlay and charging-control verification pending" || \
    echo "ChargeSpeedAdjuster: ERROR: could not set pending service status" >> "$LOG"
sh "$STATUS" pass boot || \
    echo "ChargeSpeedAdjuster: ERROR: could not clear boot failure status" >> "$LOG"

exit 0
