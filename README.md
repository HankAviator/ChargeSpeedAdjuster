# ChargeSpeedAdjuster

ChargeSpeedAdjuster generates relaxed Xiaomi charging thermal profiles from
the files supplied by the currently installed OS. It does not keep stock
backups and does not copy generated files into Xiaomi's real configuration
directory.

## Boot design

1. KernelSU Next runs `post-fs-data.sh` after `/data` becomes available.
2. `edit.sh` reads immutable vendor, ODM, and system sources via private
   read-only block-device mounts, bypassing existing systemless modifications.
3. The source inventory, build identity, converter and patcher are hashed.
   Changed profiles undergo strict decryption, schema validation, patching,
   encryption and an exact decrypt/encrypt round trip.
4. Validated vendor copies are staged in `runtime/vendor-overlay`. A native,
   read-only OverlayFS mount merges these files with `/vendor/etc`, retaining
   unrelated stock files. The mount source is `KSU`.
5. A separately labelled generated directory is bind-mounted over
   `/data/vendor/thermal/config`. Both mounts finish before thermal startup;
   failures roll back mounts created by that invocation.
6. `service.sh` verifies visible vendor bytes and labels, enables wired and
   wireless thermal-removal controls and listens for charging-path events.

Install with KernelSU Next Manager on a kernel supporting OverlayFS. No Magic
Mount or mounting metamodule is required. `skip_mount` prevents external mounting;
there is no automatic `system/` payload. Disable/remove and reboot to restore
stock mount views. Generation and mount errors are recorded in `runtime` logs.
The charging patch and charging control values are unchanged by this migration.

On a phone previously modified by v4.2, the real `/data` files may already
contain v4.2's permanent copies. This redesign never writes another restoration
over them. It generates clean mounted profiles from immutable current sources;
an OS/vendor reset of the writable thermal cache is the safe way to remove that
pre-existing legacy state.

## Charging patch

Only charging-specific sections are considered. A section must have one of the
known schemas:

- `algo_type monitor` with `device battery`
- `algo_type sic` with `device thermal_fcc_override`
- `algo_type monitor` with `device wireless_charge`

The patcher retains v4.2 behavior where appropriate, but replaces its disabled
FCC/SIC controller with an explicit relaxed curve:

- In `monitor`/`battery` sections, the first `trig` and `clr` threshold lists
  are replaced by empty `trig` and `clr` fields.
- In `sic`/`thermal_fcc_override` sections, the stock controller is replaced
  with the following battery-side current curve. Power figures use 4.3 V and
  are approximate; input power and displayed charger power are different.

| Virtual temperature band | Target | FCC range | Approx. battery power |
| --- | --- | --- | --- |
| Below 40 C | Unregulated by this profile | Up to 20.9 A | Up to 90 W |
| 40-42.3 C | 40.5 C | 13.95-20.9 A | 60-90 W |
| 42.3-44.5 C | 42.5 C | 8.14-16.28 A | 35-70 W |
| 44.5-45.5 C | 44 C | 5.81-11.63 A | 25-50 W |
| 45.5-47 C | 45 C | 4.65-10.47 A | 20-45 W |
| 47 C and above | 47 C | 3.5-8.14 A | 15-35 W |

  These ranges bound the SIC controller’s current request. Other firmware
  limits can reduce actual battery power below the listed minimum.
  Each transition clears 0.5 C below its trigger to avoid rapid band changes.
- In `monitor`/`wireless_charge` sections, stock mitigation states use a
  dedicated wireless temperature curve:

| Virtual temperature trigger | Wireless mitigation state |
| --- | --- |
| 42 C | 0 |
| 43.3 C | 705 |
| 44.5 C | 1008 |
| 45.5 C | 1413 |
| 47 C | 1515 |

  Each state clears 0.5 C below its trigger. These packed firmware states are
  not watts. Based on live measurements, state 0 is the least restrictive,
  705/1008 held about 37 W, and 1413/1515 held about 32 W.
  `1515` is the strongest state observed in the current stock profiles, so
  FCC/SIC supplies the additional battery-current reduction at 47 C and above.

The temperatures used here come from Xiaomi's composite `VIRTUAL-SENSOR0`, not
necessarily the battery temperature shown by Android. Unknown charging schemas
fail generation instead of being guessed. GPU, modem, display, and emergency
platform thermal controls retain their original profiles.

On the Xiaomi 14 (`houji`), the module also adjusts the four CPU cluster
curves in `thermal-normal.conf`. Each curve must match its verified stock
temperature, clear, and frequency rows before it is adjusted. The new targets
preserve or raise the original caps and keep the stock targets at and above
44 °C on `VIRTUAL-SENSOR0`. WALT and any separate Tasker caps still apply.
The `-newcharger` profile keeps its stock CPU curves. Xiaomi can also use the
normal profile while charging, so this adjustment follows the active profile.

Xiaomi's charging firmware also exposes independent wired and wireless thermal
votes outside the encrypted profiles. The module sets both removal controls to
`1`; device testing shows that the mapped userspace wireless monitor continues
to apply its `wlscharge_control_limit` states independently:

```text
/sys/class/qcom-battery/thermal_remove
/sys/class/qcom-battery/wls_thermal_remove
```

Xiaomi can reset these controls when a charging path is detached or
reconfigured. The listener filters kernel uevents before invoking the charging
handler. It checks immediately on the first USB or wireless event, then after
one and three seconds to catch delayed resets. A burst shares the pending
checks, and the final check runs three seconds after the last notification.
There is no periodic polling or wakelock. If the module is disabled, the event
handler stops reapplying the controls. Uninstall waits for the listener to
finish any in-progress check before restoring the controls to `0`.

`StepChgJeit` is the battery firmware's temperature-, voltage-, and
state-of-charge-dependent FCC/FV curve. On the tested Xiaomi 14 (`houji`),
writing `1` to `/sys/class/qcom-battery/remove_temp_limit` does not bypass that
curve: it makes the reported battery temperature jump to 50 C and causes
StepChgJeit to impose its hot-battery FCC/FV limits. The module therefore
leaves this property at its default `0`; disabling or uninstalling the module
also restores it to `0`. Separate platform emergency thermal controls remain
untouched.

The generated audit files are stored under the module's `runtime` directory:

- `source-manifest.txt`: filename, selected source layer, and source SHA-256
- `source.signature`: cache identity for the complete current source set
- `patch-manifest.txt`: every patched or unchanged file and section
- `generator.log`: generation and mount decisions
- `vendor-overlay.log`: late byte-for-byte verification of `/vendor/etc`
- `charge-controls.log`: driver thermal-removal writes and readback validation

If early profile generation/mounting, late vendor-overlay verification,
charging-control setup, or event-time control restoration fails, the KernelSU Next
module description is prefixed with `[MODULE INACTIVE]`. Each boot stage owns
its failure state, so a later successful stage cannot hide an unrelated
failure. The marker is removed automatically after all recorded components
recover.

The legacy `thermal-bat` binary is used only as a development reference. It is
not run by the module and is removed from the installed module during
installation.

## Converter

The Xiaomi AES-CBC converter is source-controlled in `tools/miui-thermal`.
Build the Android ARM64 binary with:

```sh
cd tools/miui-thermal
GOOS=android GOARCH=arm64 CGO_ENABLED=0 \
  go build -trimpath -buildvcs=false -ldflags='-s -w' -o ../../miui-thermal .
```

The converter uses the Xiaomi-compatible key and IV `thermalopenssl.h`, strict
PKCS#7 padding validation, atomic output writes, and mode `0755` for newly
created directories.

## Publishing a release

1. Set `version=` in `module.prop` to the intended release tag, for example
   `version=v4.5`, and commit the change.
2. Create and push the matching tag: `git tag v4.5` followed by
   `git push origin v4.5`.

The release workflow builds a minimal KernelSU Next-installable ZIP, verifies its
contents, creates a SHA-256 checksum, and publishes both files in a GitHub
Release with generated release notes. A tag that does not exactly match
`module.prop` is rejected.

Payloads are staged in private tmpfs mounts before OverlayFS mounting, so
F2FS or encrypted `/data` need not support OverlayFS lower layers. These RAM
copies and all overlays disappear on reboot.

Run `tests/test-native-overlay.sh` as root on Android for isolated mount
regression tests (merge, replacement, read-only behavior, repeat execution and
rollback). It creates a private mount namespace and touches no active modules.
