#!/bin/sh

set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
WORK=${TMPDIR:-/tmp}/csa-charge-controls-test.$$
trap 'rm -rf "$WORK"' EXIT HUP INT TERM

mkdir -p "$WORK/runtime"
cp "$ROOT/charge-event.sh" "$WORK/charge-event.sh"
cat > "$WORK/module-status.sh" <<'EOF'
#!/bin/sh
exit 0
EOF

WIRED_REMOVE="$WORK/thermal_remove"
WIRELESS_REMOVE="$WORK/wls_thermal_remove"
TEMP_LIMIT_REMOVE="$WORK/remove_temp_limit"
export WIRED_REMOVE WIRELESS_REMOVE TEMP_LIMIT_REMOVE

printf '0\n' > "$WIRED_REMOVE"
printf '0\n' > "$WIRELESS_REMOVE"
printf '7\n' > "$TEMP_LIMIT_REMOVE"

POWER_SUPPLY_NAME=usb sh "$WORK/charge-event.sh"

[ "$(cat "$WIRED_REMOVE")" = 1 ]
[ "$(cat "$WIRELESS_REMOVE")" = 1 ]
[ "$(cat "$TEMP_LIMIT_REMOVE")" = 7 ]

# A subsequent check must restore a control reset by firmware.
printf '0\n' > "$WIRELESS_REMOVE"
POWER_SUPPLY_NAME=wireless sh "$WORK/charge-event.sh"
[ "$(cat "$WIRELESS_REMOVE")" = 1 ]

touch "$WORK/disable"
POWER_SUPPLY_NAME=wireless sh "$WORK/charge-event.sh"

[ "$(cat "$WIRED_REMOVE")" = 0 ]
[ "$(cat "$WIRELESS_REMOVE")" = 0 ]
[ "$(cat "$TEMP_LIMIT_REMOVE")" = 0 ]

echo "charging control restoration test passed"
