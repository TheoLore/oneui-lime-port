#!/usr/bin/env bash
# Install a DSU image on a Redmi 9T (lime) with gsi_tool. Does not flash or
# touch any physical partition; the image and its userdata live in /data.
#
# Usage:
#   ADB_SERIAL=<serial> tools/lime_dsu_install.sh <system.img>
#
# Environment:
#   LIME_USERDATA_SIZE=8589934592   guest userdata size in bytes (empty = gsi_tool default)
#   LIME_REBOOT=0                   set 1 to reboot into the DSU after install
#   LIME_SU=auto                    auto | 1 (use su) | 0 (use adb shell directly)
#   LIME_SKIP_SPACE_CHECK=1         skip the free-space check
#   LIME_INSTALL_TIMEOUT=1800       seconds to wait for gsi_tool install
#   LIME_GSI_TOOL=gsi_tool          command name/path on the phone
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
# shellcheck source=../lime/port.conf
. "$ROOT_DIR/lime/port.conf"

die() { echo "error: $*" >&2; exit 1; }
note() { echo "==> $*"; }

ADB=${ADB:-adb}
IMG=${1:-}
[ -n "$IMG" ] || die "usage: $0 <system.img>"
[ -f "$IMG" ] || die "image not found: $IMG"
IMG=$(cd -- "$(dirname -- "$IMG")" && pwd)/$(basename -- "$IMG")
SIZE=$(stat -c %s "$IMG")
[ "$SIZE" -gt 0 ] || die "image is empty: $IMG"

command -v "$ADB" >/dev/null 2>&1 || die "adb not found"
SERIAL=${ADB_SERIAL:-}
if [ -z "$SERIAL" ]; then
  mapfile -t _devices < <("$ADB" devices 2>/dev/null | awk 'NR > 1 && $2 == "device" { print $1 }')
  [ "${#_devices[@]}" -eq 1 ] || die "need exactly one authorized adb device; found ${#_devices[@]} (set ADB_SERIAL)"
  SERIAL=${_devices[0]}
fi
"$ADB" -s "$SERIAL" get-state 2>/dev/null | tr -d '\r' | grep -qx device || die "device $SERIAL is not ready"

adb_shell() {
  timeout 30 "$ADB" -s "$SERIAL" shell "$1" 2>/dev/null | tr -d '\r'
}

BOOTED_ONEUI=$(adb_shell 'getprop ro.build.version.oneui')
[ -z "$BOOTED_ONEUI" ] || die "phone is already running One UI (ro.build.version.oneui=$BOOTED_ONEUI). Reboot to crDroid first."

GSI=${LIME_GSI_TOOL:-gsi_tool}
SU_MODE=${LIME_SU:-auto}
if [ "$SU_MODE" = auto ]; then
  if adb_shell "command -v $GSI >/dev/null 2>&1 && echo yes" | grep -qx yes; then
    SU_MODE=0
  elif adb_shell "su -c 'command -v $GSI >/dev/null 2>&1 && echo yes'" | grep -qx yes; then
    SU_MODE=1
  else
    die "$GSI was not found. This ROM probably does not ship the DSU stack (or try LIME_SU=1)."
  fi
elif [ "$SU_MODE" = 1 ]; then
  adb_shell "su -c 'command -v $GSI >/dev/null 2>&1' && echo yes" | grep -qx yes || die "$GSI not found in su shell"
else
  adb_shell "command -v $GSI >/dev/null 2>&1 && echo yes" | grep -qx yes || die "$GSI not found in adb shell; try LIME_SU=1"
fi

USERDATA=${LIME_USERDATA_SIZE-$LIME_DSU_USERDATA_SIZE}
USE_ROOT=0
[ "$SU_MODE" = 1 ] && USE_ROOT=1

note "device $SERIAL, gsi_tool mode: $([ "$USE_ROOT" = 1 ] && echo 'su -c' || echo 'adb shell')"
note "image: $IMG"
note "image size: $SIZE bytes ($(awk -v b="$SIZE" 'BEGIN { printf "%.2f GiB", b / 1073741824 }'))"
note "userdata: $([ -n "$USERDATA" ] && echo "$USERDATA bytes ($(awk -v b="$USERDATA" 'BEGIN { printf "%.2f GiB", b / 1073741824 }'))" || echo 'gsi_tool default')"

if [ "${LIME_SKIP_SPACE_CHECK:-0}" != 1 ]; then
  FREE_KB=$(adb_shell 'df -k /data' | awk 'NR > 1 && $NF == "/data" { print $4; exit }')
  [ -n "$FREE_KB" ] || die "could not read free space on /data"
  FREE=$((FREE_KB * 1024))
  UD=${USERDATA:-0}
  # Staging copy + installed DSU image + guest userdata + 1 GiB overhead.
  NEED=$((SIZE * 2 + UD + 1073741824))
  note "free /data: $(awk -v b="$FREE" 'BEGIN { printf "%.2f GiB", b / 1073741824 }')"
  if [ "$FREE" -lt "$NEED" ]; then
    die "not enough free space on /data: need ~$(awk -v b="$NEED" 'BEGIN { printf "%.2f GiB", b / 1073741824 }'), have $(awk -v b="$FREE" 'BEGIN { printf "%.2f GiB", b / 1073741824 }'). Use a smaller LIME_USERDATA_SIZE, free space, or install to a portable SD card via DSU Sideloader. (LIME_SKIP_SPACE_CHECK=1 overrides.)"
  fi
fi

STAGE=/data/local/tmp/oneui9-lime-stage.img
LOG=/data/local/tmp/oneui9-lime-install.log
SCRIPT=/data/local/tmp/oneui9-lime-install.sh

cleanup_local() { rm -f "$TMP_SCRIPT" 2>/dev/null || true; }
TMP_SCRIPT=$(mktemp "${TMPDIR:-/tmp}/lime_install.XXXXXX")
trap cleanup_local EXIT

cat > "$TMP_SCRIPT" <<'EOS'
#!/system/bin/sh
# Installed by tools/lime_dsu_install.sh. Reads the staged image from stdin path.
STAGE="$1"
SIZE="$2"
USERDATA="$3"
LOG="$4"
GSI="$5"
rm -f "$LOG"
{
  if [ -n "$USERDATA" ]; then
    cat "$STAGE" | "$GSI" install --gsi-size "$SIZE" --userdata-size "$USERDATA" --no-reboot
  else
    cat "$STAGE" | "$GSI" install --gsi-size "$SIZE" --no-reboot
  fi
} > "$LOG" 2>&1
RC=$?
echo "EXIT=$RC" >> "$LOG"
rm -f "$STAGE"
EOS

note "pushing image to $STAGE (this can take a while) ..."
"$ADB" -s "$SERIAL" push "$IMG" "$STAGE" >/dev/null || die "adb push failed"
"$ADB" -s "$SERIAL" push "$TMP_SCRIPT" "$SCRIPT" >/dev/null || die "could not push installer script"
if [ "$USE_ROOT" = 1 ]; then
  adb_shell "su -c 'chmod 755 $SCRIPT'" >/dev/null || die "chmod failed"
else
  adb_shell "chmod 755 $SCRIPT" >/dev/null || die "chmod failed"
fi

# Launch in the background so adb disconnects do not kill gsi_tool.
LOG_REDIR=/data/local/tmp/oneui9-lime-launch.log
if [ "$USE_ROOT" = 1 ]; then
  LAUNCH="su -c 'nohup sh $SCRIPT $STAGE $SIZE \"$USERDATA\" $LOG $GSI > $LOG_REDIR 2>&1 &'"
else
  LAUNCH="nohup sh $SCRIPT $STAGE $SIZE \"$USERDATA\" $LOG $GSI > $LOG_REDIR 2>&1 &"
fi
note "starting gsi_tool install ..."
"$ADB" -s "$SERIAL" shell "$LAUNCH" >/dev/null 2>&1 || true

TIMEOUT=${LIME_INSTALL_TIMEOUT:-1800}
START=$(date +%s)
LAST=""
while :; do
  OUT=$(adb_shell "cat $LOG 2>/dev/null; cat $LOG_REDIR 2>/dev/null" || true)
  if [ -n "$OUT" ] && [ "$OUT" != "$LAST" ]; then
    echo "$OUT" | tail -3
    LAST=$OUT
  fi
  if echo "$OUT" | grep -q '^EXIT='; then
    break
  fi
  NOW=$(date +%s)
  if [ $((NOW - START)) -ge "$TIMEOUT" ]; then
    echo "warning: timed out after ${TIMEOUT}s; the install may still be running on the phone" >&2
    echo "check: adb -s $SERIAL shell cat $LOG" >&2
    exit 4
  fi
  sleep 5
done

RC=$(echo "$OUT" | sed -n 's/^EXIT=//p' | tail -1)
echo
if [ "${RC:-1}" != 0 ]; then
  echo "error: gsi_tool install failed (EXIT=$RC)" >&2
  echo "--- install log ---" >&2
  echo "$OUT" >&2
  echo "--- gsi_tool status ---" >&2
  if [ "$USE_ROOT" = 1 ]; then adb_shell "su -c '$GSI status'" >&2 || true; else adb_shell "$GSI status" >&2 || true; fi
  exit 5
fi

note "gsi_tool install finished successfully"
if [ "$USE_ROOT" = 1 ]; then
  adb_shell "su -c '$GSI status'" || true
else
  adb_shell "$GSI status" || true
fi

if [ "${LIME_REBOOT:-0}" = 1 ]; then
  note "rebooting into the DSU ..."
  "$ADB" -s "$SERIAL" reboot
else
  cat <<EOF

Done. Reboot when ready:
  1. Open the "Dynamic System" notification on the phone and tap Restart, or
  2. adb -s $SERIAL reboot
If One UI does not boot, the phone should return to crDroid after the DSU
boot attempt; then run tools/lime_collect.sh to save pstore/logs.
EOF
fi
