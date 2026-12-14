#!/usr/bin/env bash
# Inspect an extracted One UI 9 tree before building a lime DSU image.
# Read-only. Helps catch a wrong base (Android 16, 32-bit-only, vendor included,
# missing system_ext/product, etc.) before a multi-GB image build.
#
# Usage: tools/lime_inspect_base.sh <iteration-dir|root-dir>
set -euo pipefail

die() { echo "error: $*" >&2; exit 1; }
SRC=${1:-}
[ -n "$SRC" ] || die "usage: $0 <iteration-dir|root-dir>"
[ -d "$SRC" ] || die "not a directory: $SRC"
if [ -d "$SRC/root" ]; then ROOT="$SRC/root"; else ROOT="$SRC"; fi
[ -d "$ROOT" ] || die "root tree not found: $ROOT"

BP="$ROOT/system/build.prop"
prop() {
  [ -f "$BP" ] || return 0
  sed -n "s/^$1=//p" "$BP" | head -1
}
print_prop() { printf '%-42s %s\n' "$1" "$(prop "$2")"; }

echo "Base tree: $ROOT"
echo
echo "Android / One UI"
print_prop "ro.build.version.release" ro.build.version.release
print_prop "ro.build.version.sdk" ro.build.version.sdk
print_prop "ro.build.version.security_patch" ro.build.version.security_patch
print_prop "ro.build.version.oneui" ro.build.version.oneui
print_prop "ro.build.fingerprint" ro.build.fingerprint
print_prop "ro.product.system.model" ro.product.system.model
print_prop "ro.product.system.device" ro.product.system.device
print_prop "ro.product.system.name" ro.product.system.name
print_prop "ro.product.cpu.abilist" ro.product.cpu.abilist
print_prop "ro.treble.enabled" ro.treble.enabled
echo

echo "Partitions present"
for p in system system_ext product; do
  if [ -d "$ROOT/$p" ]; then
    printf '%-14s %s\n' "$p" "$(du -sh "$ROOT/$p" 2>/dev/null | awk '{print $1}')"
  else
    printf '%-14s MISSING\n' "$p"
  fi
done
if [ -d "$ROOT/vendor" ]; then
  echo "vendor         PRESENT (warning: DSU normally uses the installed vendor; a vendor tree here is suspicious)"
fi
if [ -d "$ROOT/odm" ]; then
  echo "odm            PRESENT (warning: DSU normally uses the installed odm)"
fi
echo

echo "Key files"
for f in \
  system/build.prop \
  system/framework/framework.jar \
  system/framework/services.jar \
  system/etc/selinux/plat_sepolicy.cil \
  system/etc/init/hw/init.rc \
  system/bin/gsi_tool \
  system_ext/etc/selinux/system_ext_sepolicy.cil \
  product/etc/selinux/product_sepolicy.cil; do
  [ -e "$ROOT/$f" ] && printf '%-55s yes\n' "$f" || printf '%-55s NO\n' "$f"
done
[ -f "$SRC/file_contexts" ] && echo "file_contexts                                  yes" || echo "file_contexts                                  NO (set LIME_FILE_CONTEXTS)"
echo

echo "Architecture"
if [ -d "$ROOT/system/lib64" ]; then echo "system/lib64: yes"; else echo "system/lib64: NO"; fi
if [ -d "$ROOT/system/lib" ]; then echo "system/lib (32-bit): yes"; else echo "system/lib (32-bit): no (64-bit-only base)"; fi
echo

echo "Samsung pieces"
for f in \
  system/priv-app/SecSettings \
  system/priv-app/SystemUI \
  system/priv-app/SamsungCamera \
  system/priv-app/SemFingerprintService \
  system/app/SamsungOne \
  system/etc/permissions/privapp-permissions-samsung.xml; do
  [ -e "$ROOT/$f" ] && echo "yes  $f" || echo "no   $f"
done
echo

echo "Sizes"
du -sh "$ROOT" 2>/dev/null | awk '{print "tree: " $1}'
echo

ok=0
[ -f "$BP" ] || { echo "FAIL: no system/build.prop"; ok=1; }
[ -f "$ROOT/system/framework/services.jar" ] || { echo "FAIL: no services.jar"; ok=1; }
[ -f "$ROOT/system/etc/selinux/plat_sepolicy.cil" ] || { echo "FAIL: no plat_sepolicy.cil"; ok=1; }
[ -d "$ROOT/system/lib64" ] || { echo "FAIL: no system/lib64 (not a 64-bit ARM system)"; ok=1; }
case "$(prop ro.product.cpu.abilist)" in *arm64-v8a*) ;; *) echo "FAIL: abilist does not include arm64-v8a"; ok=1;; esac
sdk=$(prop ro.build.version.sdk)
case "$sdk" in
  ''|*[!0-9]*) ;;
  *) if [ "$sdk" -lt 37 ]; then echo "WARN: SDK $sdk is older than Android 17 (SDK 37); this is not a One UI 9 base"; fi ;;
esac
oneui=$(prop ro.build.version.oneui)
case "$oneui" in
  ''|*[!0-9]*) ;;
  *) if [ "$oneui" -lt 90000 ]; then echo "WARN: One UI prop $oneui is older than 90000"; fi ;;
esac
[ "$ok" -eq 0 ] && echo "Basic layout checks passed." || echo "Fix the FAIL lines before building."
exit "$ok"
