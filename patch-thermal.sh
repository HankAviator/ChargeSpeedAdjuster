#!/system/bin/sh

# Schema-aware patcher for decrypted Xiaomi thermal profiles.
# It retains v4.2 compatibility for the battery monitor, installs a relaxed
# but bounded FCC/SIC curve, and maps Xiaomi's separate wireless-charge
# temperature controller to a dedicated mitigation curve.

set -u

INPUT=${1:-}
OUTPUT=${2:-}
MANIFEST=${3:-}
DEVICE=${4:-}

[ -n "$INPUT" ] && [ -n "$OUTPUT" ] && [ -n "$MANIFEST" ] || {
    echo "Usage: patch-thermal.sh INPUT OUTPUT MANIFEST [DEVICE]" >&2
    exit 2
}

filename=${INPUT##*/}

awk -v filename="$filename" -v manifest="$MANIFEST" -v model="$DEVICE" '
function reset_section() {
    delete section
    count = 0
    is_bat_header = 0
    header = ""
    algo_count = 0
    device_count = 0
    sensor_count = 0
    trig_count = 0
    clr_count = 0
    proportion_count = 0
    target_count = 0
    ks_count = 0
    ki_count = 0
    kc_count = 0
    max_count = 0
    min_count = 0
    trig_index = 0
    clr_index = 0
    proportion_index = 0
    target_index = 0
    ks_index = 0
    ki_index = 0
    kc_index = 0
    max_index = 0
    min_index = 0
}

function first_field(line, fields) {
    sub(/\r$/, "", line)
    return split(line, fields, /[\t ]+/) ? fields[1] : ""
}

function normalized(line) {
    sub(/\r$/, "", line)
    gsub(/[\t ]+/, " ", line)
    sub(/ $/, "", line)
    return line
}

function patch_cpu(device, algo, sensor,    row, index_by_row, line) {
    if (algo_count != 1 || algo != "ss" || device_count != 1 ||
        header != "[NORMAL-SS-" toupper(device) "]" ||
        sensor_count != 1 || sensor != "VIRTUAL-SENSOR0" ||
        trig_count != 1 || clr_count != 1 || target_count != 1)
        return 0

    index_by_row[1] = trig_index
    index_by_row[2] = clr_index
    index_by_row[3] = target_index
    for (row = 1; row <= 3; row++)
        if (normalized(section[index_by_row[row]]) != cpu_stock[device, row])
            return 0

    for (row = 1; row <= 3; row++) {
        line = cpu_tuned[device, row]
        gsub(/ /, "\t", line)
        section[index_by_row[row]] = line
    }
    return 1
}

function flush_section(    i, fields, field, algo, device, sensor, schema) {
    if (count == 0)
        return

    for (i = 2; i <= count; i++) {
        field = first_field(section[i], fields)
        if (field == "algo_type") {
            algo_count++
            algo = fields[2]
        } else if (field == "device") {
            device_count++
            device = fields[2]
        } else if (field == "sensor") {
            sensor_count++
            sensor = fields[2]
        } else if (field == "trig") {
            trig_count++
            if (trig_index == 0)
                trig_index = i
        } else if (field == "clr") {
            clr_count++
            if (clr_index == 0)
                clr_index = i
        } else if (field == "proportion") {
            proportion_count++
            if (proportion_index == 0)
                proportion_index = i
        } else if (field == "target") {
            target_count++
            if (target_index == 0)
                target_index = i
        } else if (field == "ks") {
            ks_count++
            if (ks_index == 0)
                ks_index = i
        } else if (field == "ki") {
            ki_count++
            if (ki_index == 0)
                ki_index = i
        } else if (field == "kc") {
            kc_count++
            if (kc_index == 0)
                kc_index = i
        } else if (field == "max") {
            max_count++
            if (max_index == 0)
                max_index = i
        } else if (field == "min") {
            min_count++
            if (min_index == 0)
                min_index = i
        }
    }

    if (algo_count == 1 && device_count == 1) {
        if (algo == "monitor" && device == "battery")
            schema = "battery-monitor"
        else if (algo == "sic" && device == "thermal_fcc_override")
            schema = "battery-sic"
        else if (algo == "monitor" && device == "wireless_charge")
            schema = "wireless-monitor"
    }

    if (model == "houji" && filename == "thermal-normal.conf" &&
        clean_header ~ /^\[NORMAL-SS-CPU[0257]\]$/) {
        if (patch_cpu(device, algo, sensor)) {
            printf "%s|PATCHED|%s|Xiaomi 14 normal CPU curve relaxed\n",
                filename, header >> manifest
            patched++
        } else {
            printf "%s|UNCHANGED|%s|CPU curve differs from validated stock\n",
                filename, header >> manifest
        }
    }

    if (schema != "" || is_bat_header ||
        device == "battery" || device == "thermal_fcc_override" ||
        device == "wireless_charge") {
        if (schema == "battery-monitor" && trig_count >= 1 && clr_count >= 1) {
            # v4.2 clears both threshold lists in monitor/battery sections.
            section[trig_index] = "trig"
            section[clr_index] = "clr"
            printf "%s|PATCHED|%s|v4.2 monitor compatibility: trig/clr cleared\n",
                filename, header >> manifest
            patched++
        } else if (schema == "battery-sic" && trig_count == 1 && clr_count == 1 &&
                   proportion_count == 1 && target_count == 1 && ks_count == 1 &&
                   ki_count == 1 && kc_count == 1 && max_count == 1 && min_count == 1) {
            # Temperatures are millidegrees Celsius. FCC values are mA. The
            # clear points provide 0.5 C hysteresis below each upward trigger.
            section[proportion_index] = "proportion\t0"
            section[trig_index] = "trig\t15000\t40000\t42300\t44500\t45500\t47000"
            section[clr_index] = "clr\t14000\t39500\t41800\t44000\t45000\t46500"
            section[target_index] = "target\t0\t40500\t42500\t44000\t45000\t47000"
            section[ks_index] = "ks\t0\t6500000\t6500000\t6500000\t6500000\t6500000"
            section[ki_index] = "ki\t0\t100000\t100000\t100000\t100000\t100000"
            section[kc_index] = "kc\t0\t0\t0\t0\t0\t0"
            section[max_index] = "max\t20900\t20900\t16280\t11630\t9300\t6980"
            section[min_index] = "min\t20900\t13950\t11630\t6980\t4650\t3500"
            printf "%s|PATCHED|%s|relaxed bounded FCC/SIC curve installed\n",
                filename, header >> manifest
            patched++
        } else if (schema == "wireless-monitor" && trig_count == 1 && clr_count == 1 &&
                   target_count == 1 && proportion_count == 0) {
            # Packed stock mitigation states use their own wireless trigger
            # points. Clear each state 0.5 C below its upward trigger.
            section[trig_index] = "trig\t42000\t43300\t44500\t45500\t47000"
            section[clr_index] = "clr\t41500\t42800\t44000\t45000\t46500"
            section[target_index] = "target\t0\t705\t1008\t1413\t1515"
            printf "%s|PATCHED|%s|wireless charging thermal curve installed\n",
                filename, header >> manifest
            patched++
        } else {
            printf "%s|ERROR|%s|unknown charging schema algo=%s device=%s proportion=%d trig=%d clr=%d target=%d ks=%d ki=%d kc=%d max=%d min=%d\n",
                filename, header, algo, device, proportion_count, trig_count, clr_count,
                target_count, ks_count, ki_count, kc_count, max_count, min_count >> manifest
            invalid = 1
        }
    }

    for (i = 1; i <= count; i++)
        print section[i]
}

BEGIN {
    reset_section()
    # Millidegrees Celsius and kHz. Exact stock rows guard against OTA changes.
    # Keep stock clear points, adding clear points only for the new bands.
    cpu_stock["cpu0", 1] = "trig 25000 39000 40000 45000 48000"
    cpu_stock["cpu0", 2] = "clr 23000 37000 39000 43000 46000"
    cpu_stock["cpu0", 3] = "target 2035200 1689600 1459200 1344000 1017600"
    cpu_stock["cpu2", 1] = "trig 25000 34000 37000 39000 41000 42000 43000 44000 45000 46000 47000 48000 49000 50000"
    cpu_stock["cpu2", 2] = "clr 23000 32000 34000 37000 39000 41000 42000 43000 44000 45000 46000 47000 48000 49000"
    cpu_stock["cpu2", 3] = "target 2630400 2323200 2188800 2035200 1824000 1612800 1612800 1286400 1286400 1286400 1190400 1190400 1075200 960000"
    cpu_stock["cpu5", 1] = "trig 25000 34000 37000 39000 41000 41500 42000 43000 45000 46000 47000 48000 49000 50000"
    cpu_stock["cpu5", 2] = "clr 23000 32000 34000 37000 39000 41000 41500 42000 44000 45000 46000 47000 48000 49000"
    cpu_stock["cpu5", 3] = "target 2630400 2323200 2188800 1824000 1497600 1401600 1286400 1286400 1286400 1286400 1190400 1190400 1075200 960000"
    cpu_stock["cpu7", 1] = "trig 25000 32000 34000 37000 39000 40000 41000 41500 42000 43000 44000 45000 46000 47000 48000 50000"
    cpu_stock["cpu7", 2] = "clr 23000 30000 32000 34000 37000 39000 40000 41000 41500 42000 43000 44000 45000 46000 47000 48000"
    cpu_stock["cpu7", 3] = "target 2630400 2169600 1939200 1824000 1708800 1363200 1248000 1248000 1248000 1248000 1248000 1132800 1132800 1017600 1017600 1017600"
    cpu_tuned["cpu0", 1] = "trig 25000 39000 40000 41000 42000 43000 45000 48000"
    cpu_tuned["cpu0", 2] = "clr 23000 37000 39000 40000 41000 42000 43000 46000"
    cpu_tuned["cpu0", 3] = "target 2035200 2035200 1804800 1689600 1574400 1459200 1344000 1017600"
    cpu_tuned["cpu2", 1] = "trig 25000 34000 37000 39000 40000 41000 42000 43000 44000 45000 46000 47000 48000 49000 50000"
    cpu_tuned["cpu2", 2] = "clr 23000 32000 34000 37000 38000 39000 41000 42000 43000 44000 45000 46000 47000 48000 49000"
    cpu_tuned["cpu2", 3] = "target 2630400 2515200 2515200 2323200 2188800 2035200 1824000 1612800 1286400 1286400 1286400 1190400 1190400 1075200 960000"
    cpu_tuned["cpu5", 1] = "trig 25000 34000 37000 39000 40000 41000 41500 42000 43000 44000 45000 46000 47000 48000 49000 50000"
    cpu_tuned["cpu5", 2] = "clr 23000 32000 34000 37000 38000 39000 41000 41500 42000 43000 44000 45000 46000 47000 48000 49000"
    cpu_tuned["cpu5", 3] = "target 2630400 2438400 2438400 2188800 2035200 1824000 1824000 1612800 1497600 1286400 1286400 1286400 1190400 1190400 1075200 960000"
    cpu_tuned["cpu7", 1] = "trig 25000 32000 34000 37000 39000 40000 41000 41500 42000 43000 44000 45000 46000 47000 48000 50000"
    cpu_tuned["cpu7", 2] = "clr 23000 30000 32000 34000 37000 39000 40000 41000 41500 42000 43000 44000 45000 46000 47000 48000"
    cpu_tuned["cpu7", 3] = "target 2630400 2496000 2496000 2496000 2304000 2169600 1939200 1939200 1708800 1478400 1248000 1132800 1132800 1017600 1017600 1017600"
}

/^\[/ {
    flush_section()
    reset_section()
    section[++count] = $0
    header = $0
    clean_header = $0
    sub(/\r$/, "", clean_header)
    is_bat_header = (clean_header ~ /^\[[^]]*-BAT\]$/)
    next
}

{
    section[++count] = $0
}

END {
    flush_section()
    if (invalid)
        exit 3
    if (patched == 0)
        printf "%s|UNCHANGED|-|no matching thermal sections\n", filename >> manifest
}
' "$INPUT" > "$OUTPUT"

status=$?
if [ "$status" -ne 0 ]; then
    rm -f "$OUTPUT"
    exit "$status"
fi

exit 0
