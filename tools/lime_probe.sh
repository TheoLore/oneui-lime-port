#!/usr/bin/env bash
# Read-only audit of a Redmi 9T (lime) before trying One UI 9 via DSU.
# Usage: ADB_SERIAL=<serial> tools/lime_probe.sh [output-dir]
# Nothing is installed, flashed, rebooted or modified on the phone.
set -u

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
# shellcheck source=../lime/port.conf
. "$ROOT_DIR/lime/port.conf"

ADB=${ADB:-adb}
SERIAL=${ADB_SERIAL:-}
OUT=${1:-"lime-probe-$(date +%Y%m%d-%H%M%S)"}
TMO=${LIME_ADB_TIMEOUT:-30}

if ! command -v "$ADB" >/dev/null 2>&1; then
  echo "error: adb not found (set ADB=/path/to/adb)" >&2
  exit 2
fi

if [ -z "$SERIAL" ]; then
  mapfile -t _devices < <("$ADB" devices 2>/dev/null | awk 'NR > 1 && $2 == "device" { print $1 }')
  if [ "${#_devices[@]}" -ne 1 ]; then
    echo "error: need exactly one authorized adb device; found ${#_devices[@]}" >&2
    "$ADB" devices -l >&2 || true
    echo "hint: set ADB_SERIAL=<serial> or authorize the phone" >&2
    exit 2
  fi
  SERIAL=${_devices[0]}
fi

if ! "$ADB" -s "$SERIAL" get-state 2>/dev/null | tr -d '\r' | grep -qx device; then
  echo "error: device $SERIAL is not in 'device' state" >&2
  "$ADB" devices -l >&2 || true
  exit 2
fi

mkdir -p "$OUT" || exit 1
echo "Collecting read-only probe from $SERIAL into $OUT ..."

capture() {
  local name=$1
  local cmd=$2
  {
    printf '$ %s\n' "$cmd"
    timeout "$TMO" "$ADB" -s "$SERIAL" shell "$cmd" 2>&1
    local rc=$?
    [ "$rc" -ne 0 ] && printf '\n[exit %s]\n' "$rc"
  } > "$OUT/$name.txt"
}

capture props 'getprop'
capture id 'id; command -v su 2>/dev/null; su -c id 2>&1'
capture treble 'getprop ro.treble.enabled; getprop ro.vndk.version; getprop ro.board.api_level; getprop ro.board.platform; getprop ro.hardware; getprop ro.product.cpu.abilist; getprop ro.product.cpu.abilist64; getprop ro.product.cpu.abilist32'
capture build 'getprop ro.build.version.release; getprop ro.build.version.sdk; getprop ro.build.version.security_patch; getprop ro.build.fingerprint; getprop ro.vendor.build.fingerprint; getprop ro.bootimage.build.fingerprint; getprop ro.build.version.oneui; getprop ro.build.version.onewand'
capture dynamic 'getprop ro.boot.dynamic_partitions; getprop ro.boot.dynamic_partitions_super_partition_name; getprop ro.boot.slot_suffix; getprop ro.boot.slot; getprop ro.boot.verifiedbootstate; getprop ro.boot.flash.locked; getprop ro.boot.vbmeta.device_state; getprop ro.boot.selinux'
capture gsi 'command -v gsi_tool 2>&1; ls -l /system/bin/gsi_tool /vendor/bin/gsi_tool 2>&1; gsi_tool status 2>&1; getprop ro.gsid.image_running; getprop gsid.image_installed'
capture packages "pm list packages 2>/dev/null | grep -Ei 'dynsystem|gsid|dsu' || true"
capture metadata 'ls -ld /metadata 2>&1; ls -la /metadata 2>&1 | head -60'
capture storage 'df -h /data /metadata /storage/emulated/0 2>&1; sm list-volumes all 2>&1; ls -ld /data/gsi /data/gsi/dsu 2>&1'
capture dfk 'df -k /data'
capture super 'ls -l /dev/block/by-name/super 2>&1; lpdump 2>&1 | head -220'
capture superbytes "su -c 'blockdev --getsize64 /dev/block/by-name/super' 2>&1; blockdev --getsize64 /dev/block/by-name/super 2>&1"
capture kernel 'uname -a; cat /proc/version; cat /proc/uptime; ls -la /sys/fs/pstore 2>&1'
capture selinux 'getenforce 2>&1; ls -ld /sys/fs/selinux 2>&1; getprop ro.boot.selinux'
capture vendor 'getprop ro.vendor.product.device; getprop ro.vendor.product.model; getprop ro.vendor.build.version.release; getprop ro.vendor.build.version.sdk; getprop ro.product.vendor.device; ls -ld /vendor /odm 2>&1'
capture battery 'dumpsys battery 2>&1 | head -30'
capture display 'wm size 2>&1; wm density 2>&1; dumpsys display 2>&1 | grep -E "mBaseDisplayInfo|DisplayDeviceInfo" | head -8'
capture pstore 'ls -la /sys/fs/pstore 2>&1; for f in /sys/fs/pstore/*; do [ -f "$f" ] && echo "--- $f" && wc -c "$f"; done'
capture adb_info 'true'
{
  echo "adb version: $("$ADB" version 2>/dev/null | head -1)"
  echo "serial: $SERIAL"
  echo "date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
} > "$OUT/meta.txt"

prop() {
  sed -n "s/^\[$1\]: \[\(.*\)\]$/\1/p" "$OUT/props.txt" 2>/dev/null | head -1
}
has_line() {
  grep -q -- "$2" "$1" 2>/dev/null
}
free_bytes=$(awk 'NR > 1 && $NF == "/data" { print $4 * 1024; exit }' "$OUT/dfk.txt" 2>/dev/null)
[ -n "${free_bytes:-}" ] || free_bytes=0
human() {
  awk -v b="$1" 'BEGIN { printf "%.1f GiB", b / 1073741824 }'
}

summary="$OUT/summary.txt"
{
  echo "Redmi 9T (lime) DSU probe"
  echo "device: $(prop ro.product.device) / $(prop ro.product.model) / $(prop ro.product.name)"
  echo "system: Android $(prop ro.build.version.release) (SDK $(prop ro.build.version.sdk)), One UI prop '$(prop ro.build.version.oneui)'"
  echo "vendor: $(prop ro.vendor.build.version.release) (SDK $(prop ro.vendor.build.version.sdk)), VNDK $(prop ro.vndk.version), board API $(prop ro.board.api_level)"
  echo "kernel: $(grep -m1 '^Linux ' "$OUT/kernel.txt" 2>/dev/null | cut -c1-110)"
  echo "slot suffix: '$(prop ro.boot.slot_suffix)'"
  echo "free /data: $(human "$free_bytes") ($free_bytes bytes)"
  echo
  check() { printf '%-45s %s\n' "$1" "$2"; }
  if [ "$(prop ro.treble.enabled)" = true ]; then check "Project Treble" "PASS"; else check "Project Treble" "FAIL (ro.treble.enabled=$(prop ro.treble.enabled))"; fi
  case "$(prop ro.product.cpu.abilist)" in *arm64-v8a*) check "64-bit ARM userspace" "PASS";; *) check "64-bit ARM userspace" "FAIL";; esac
  if [ "$(prop ro.boot.dynamic_partitions)" = true ] || has_line "$OUT/dynamic.txt" 'true'; then check "Dynamic partitions" "PASS"; else check "Dynamic partitions" "WARN (check dynamic.txt)"; fi
  if has_line "$OUT/super.txt" 'super'; then check "super partition visible" "PASS"; else check "super partition visible" "WARN"; fi
  if [ "$(prop ro.boot.dynamic_partitions_super_partition_name)" = super ]; then check "super partition name" "PASS"; else check "super partition name" "INFO '$(prop ro.boot.dynamic_partitions_super_partition_name)'"; fi
  if grep -qiE 'gsi_tool|/system/bin/gsi_tool' "$OUT/gsi.txt" 2>/dev/null; then check "gsi_tool present" "PASS"; else check "gsi_tool present" "FAIL/WARN (see gsi.txt)"; fi
  if has_line "$OUT/packages.txt" 'com.android.dynsystem'; then check "com.android.dynsystem package" "PASS"; else check "com.android.dynsystem package" "WARN"; fi
  if has_line "$OUT/metadata.txt" '/metadata'; then check "/metadata directory" "PASS"; else check "/metadata directory" "WARN"; fi
  if [ "$(prop ro.boot.dynamic_partitions)" = true ] && [ -n "$(prop ro.boot.slot_suffix)" ]; then check "A/B slot" "PASS"; else check "A/B slot" "INFO suffix='$(prop ro.boot.slot_suffix)'"; fi
  if [ "$free_bytes" -ge "$LIME_DSU_MIN_FREE" ]; then check "free space for DSU (~24 GiB)" "PASS ($(human "$free_bytes"))"; else check "free space for DSU (~24 GiB)" "WARN ($(human "$free_bytes")); see storage.txt"; fi
  if has_line "$OUT/storage.txt" 'public:'; then check "portable SD card" "DETECTED/WARN (verify it is not adopted)"; else check "portable SD card" "none detected"; fi
  if grep -q 'uid=0' "$OUT/id.txt" 2>/dev/null; then check "root available over adb" "YES"; else check "root available over adb" "NO (DSU Sideloader can still use its ADB mode)"; fi
  if [ "$(prop ro.boot.verifiedbootstate)" = orange ] || [ "$(prop ro.boot.flash.locked)" = 0 ]; then check "bootloader state" "UNLOCKED"; else check "bootloader state" "check props (verifiedbootstate=$(prop ro.boot.verifiedbootstate), flash.locked=$(prop ro.boot.flash.locked))"; fi
  echo
  echo "Vendor API: $(prop ro.vndk.version) / board API $(prop ro.board.api_level) (expected around API $LIME_EXPECTED_VENDOR_API)"
  echo "DSU conclusion is advisory only: a PASS means the phone has the DSU plumbing, not that One UI 9 will boot."
} | tee "$summary"

echo
echo "Saved to $OUT/"
echo "Most useful files: summary.txt, props.txt, gsi.txt, super.txt, storage.txt, id.txt"
