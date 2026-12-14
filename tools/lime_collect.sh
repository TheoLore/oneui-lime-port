#!/usr/bin/env bash
# Read-only log collector for a Redmi 9T (lime) after a DSU boot attempt.
# Run it while the phone is in crDroid (or in a booted One UI) after a failed
# boot; pstore usually contains the previous kernel's crash log.
#
# Usage: ADB_SERIAL=<serial> tools/lime_collect.sh [output-dir]
set -u

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
# shellcheck source=../lime/port.conf
. "$ROOT_DIR/lime/port.conf"

ADB=${ADB:-adb}
SERIAL=${ADB_SERIAL:-}
OUT=${1:-"lime-logs-$(date +%Y%m%d-%H%M%S)"}
TMO=${LIME_ADB_TIMEOUT:-60}

command -v "$ADB" >/dev/null 2>&1 || { echo "error: adb not found" >&2; exit 2; }
if [ -z "$SERIAL" ]; then
  mapfile -t _devices < <("$ADB" devices 2>/dev/null | awk 'NR > 1 && $2 == "device" { print $1 }')
  [ "${#_devices[@]}" -eq 1 ] || { echo "error: set ADB_SERIAL (found ${#_devices[@]} devices)" >&2; "$ADB" devices -l >&2; exit 2; }
  SERIAL=${_devices[0]}
fi
"$ADB" -s "$SERIAL" get-state 2>/dev/null | tr -d '\r' | grep -qx device || { echo "error: device not ready" >&2; exit 2; }

mkdir -p "$OUT" || exit 1
echo "Collecting logs from $SERIAL into $OUT ..."

capture() {
  local name=$1 cmd=$2 rc
  {
    printf '$ %s\n' "$cmd"
    timeout "$TMO" "$ADB" -s "$SERIAL" shell "$cmd" 2>&1
    rc=$?
    [ "$rc" -ne 0 ] && printf '\n[exit %s]\n' "$rc"
  } > "$OUT/$name.txt"
}

capture props 'getprop'
capture gsi 'command -v gsi_tool 2>&1; gsi_tool status 2>&1; getprop ro.gsid.image_running; getprop gsid.image_installed'
capture boot 'getprop ro.boot.slot_suffix; getprop ro.build.version.oneui; getprop ro.build.version.release; getprop ro.build.fingerprint; cat /proc/sys/kernel/random/boot_id; uptime'
capture storage 'df -h /data /metadata 2>&1; sm list-volumes all 2>&1'
capture logcat_all 'logcat -d -b all -v threadtime 2>&1'
capture logcat_crash 'logcat -d -b crash -v threadtime 2>&1'
capture logcat_events 'logcat -d -b events -v threadtime 2>&1'
capture logcat_kernel 'logcat -d -b kernel -v threadtime 2>&1'
capture dmesg 'dmesg 2>&1'
capture pstore 'ls -la /sys/fs/pstore 2>&1; for f in /sys/fs/pstore/*; do [ -f "$f" ] && { echo "===== $f"; cat "$f"; }; done'
capture ps 'ps -A 2>&1 | head -300'
capture packages 'pm list packages -d 2>&1; pm list packages 2>&1 | grep -Ei "samsung|sec\\.|dynsystem|gsid" | head -100'
capture display 'dumpsys display 2>&1 | head -200'
capture overlay 'dumpsys overlay 2>&1 | head -200'

# pstore and dmesg are often root-only. Try su as a fallback without failing.
for f in pstore dmesg; do
  if grep -qiE 'permission denied|not permitted|operation not permitted' "$OUT/$f.txt" 2>/dev/null; then
    echo "retrying $f with su ..."
    {
      echo '$ su -c ...'
      if [ "$f" = pstore ]; then
        timeout "$TMO" "$ADB" -s "$SERIAL" shell "su -c 'ls -la /sys/fs/pstore; cat /sys/fs/pstore/*'" 2>&1
      else
        timeout "$TMO" "$ADB" -s "$SERIAL" shell "su -c dmesg" 2>&1
      fi
    } > "$OUT/${f}_root.txt"
  fi
done

{
  echo "serial: $SERIAL"
  echo "date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "oneui: $(sed -n 's/^\[ro.build.version.oneui\]: \[\(.*\)\]$/\1/p' "$OUT/props.txt" | head -1)"
  echo "fingerprint: $(sed -n 's/^\[ro.build.fingerprint\]: \[\(.*\)\]$/\1/p' "$OUT/props.txt" | head -1)"
  echo "boot_id: $(tr -d '\r' < "$OUT/boot.txt" | sed -n '3p')"
  echo
  echo "pstore files:"
  grep -E '^-' "$OUT/pstore.txt" 2>/dev/null | head -20 || true
} > "$OUT/summary.txt"

echo "Saved to $OUT/"
echo "Share: summary.txt, pstore.txt (or pstore_root.txt), logcat_kernel.txt, dmesg.txt"
