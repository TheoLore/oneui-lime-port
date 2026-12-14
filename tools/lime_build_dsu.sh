#!/usr/bin/env bash
# Build a DSU system image for the Redmi 9T (lime) from an extracted One UI 9 tree.
#
# Usage:
#   tools/lime_build_dsu.sh <iteration-dir|root-dir> [output.img]
#
# Accepted layouts:
#   <iteration-dir>/root/{system,system_ext,product,...}
#   <iteration-dir>/file_contexts
# or a root directory itself containing system/, system_ext/, product/...
#
# Environment:
#   LIME_MKFS_EROFS=/path/to/mkfs.erofs   override erofs tool
#   LIME_AVBTOOL=/path/to/avbtool         override avbtool
#   LIME_AVB_KEY=/path/to/key.pem         override signing key (auto-generated if missing)
#   LIME_ALLOW_UNLABELED=1                allow a host mkfs.erofs without --file-contexts
#                                          (only for a smoke test, never for a phone image)
#   LIME_FORCE=1                          overwrite an existing output image
#
# This script does not download Samsung firmware and does not include any
# Samsung or Xiaomi files.
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ROOT_DIR=$(cd -- "$SCRIPT_DIR/.." && pwd)
# shellcheck source=../lime/port.conf
. "$ROOT_DIR/lime/port.conf"

die() { echo "error: $*" >&2; exit 1; }

SRC=${1:-}
[ -n "$SRC" ] || die "usage: $0 <iteration-dir|root-dir> [output.img]"
[ -d "$SRC" ] || die "not a directory: $SRC"
SRC=$(cd -- "$SRC" && pwd)

if [ -d "$SRC/root" ]; then
  ROOT="$SRC/root"
  DEFAULT_FC="$SRC/file_contexts"
else
  ROOT="$SRC"
  DEFAULT_FC="$SRC/file_contexts"
fi
[ -d "$ROOT" ] || die "root tree not found: $ROOT"

OUT=${2:-"$SRC/system.img"}
[ "${LIME_FORCE:-0}" = 1 ] || [ ! -e "$OUT" ] || die "output exists: $OUT (set LIME_FORCE=1 to overwrite)"

for part in system; do
  [ -d "$ROOT/$part" ] || die "missing $ROOT/$part; this does not look like an extracted system tree"
done
[ -d "$ROOT/system_ext" ] || echo "warning: $ROOT/system_ext is missing; One UI usually needs it" >&2
[ -d "$ROOT/product" ] || echo "warning: $ROOT/product is missing; Samsung apps/overlays may be absent" >&2
[ -e "$ROOT/vendor" ] && echo "warning: $ROOT/vendor exists; DSU images normally must not contain vendor. Remove it unless you know why it is there." >&2

MKFS=${LIME_MKFS_EROFS:-}
if [ -z "$MKFS" ]; then
  if command -v mkfs.erofs >/dev/null 2>&1; then
    MKFS=$(command -v mkfs.erofs)
  elif [ -x "$ROOT_DIR/tools/port/erofs/bin/mkfs.erofs" ]; then
    MKFS="$ROOT_DIR/tools/port/erofs/bin/mkfs.erofs"
  fi
fi
[ -n "$MKFS" ] && [ -x "$MKFS" ] || die "mkfs.erofs not found; install erofs-utils or set LIME_MKFS_EROFS"

AVBTOOL=${LIME_AVBTOOL:-}
if [ -z "$AVBTOOL" ]; then
  AVBTOOL=$(command -v avbtool 2>/dev/null || true)
fi
[ -n "$AVBTOOL" ] && [ -x "$AVBTOOL" ] || die "avbtool not found; install android-sdk-libsparse-utils/avbtool or set LIME_AVBTOOL"

FC=${LIME_FILE_CONTEXTS:-$DEFAULT_FC}
HAS_FC=0
if "$MKFS" --help 2>&1 | grep -q -- '--file-contexts'; then
  HAS_FC=1
fi

FC_ARGS=()
if [ "$HAS_FC" = 1 ]; then
  [ -f "$FC" ] || die "file_contexts not found: $FC (set LIME_FILE_CONTEXTS)"
  FC_ARGS=(--file-contexts="$FC")
else
  if [ "${LIME_ALLOW_UNLABELED:-0}" != 1 ]; then
    cat >&2 <<'EOF'
error: this mkfs.erofs was built without --file-contexts (SELinux labels).
Use an erofs-utils build with SELinux support (AOSP prebuilt or a distro package
that enables it), or set LIME_ALLOW_UNLABELED=1 only for a host smoke test.
An unlabeled image is not bootable on an enforcing Android device.
EOF
    exit 3
  fi
  echo "warning: building an UNLABELED smoke-test image (LIME_ALLOW_UNLABELED=1)" >&2
fi

KEY=${LIME_AVB_KEY:-"$ROOT_DIR/keys/avb_rsa4096.pem"}
if [ ! -f "$KEY" ]; then
  command -v openssl >/dev/null 2>&1 || die "openssl not found; cannot create AVB key (set LIME_AVB_KEY)"
  mkdir -p "$(dirname -- "$KEY")"
  echo "Generating a local AVB test key: $KEY"
  openssl genrsa -out "$KEY" "$LIME_AVB_KEY_SIZE" 2>/dev/null
  chmod 600 "$KEY"
fi

mkdir -p "$(dirname -- "$OUT")"
echo "root:       $ROOT"
echo "output:     $OUT"
echo "erofs:      $MKFS"
echo "avbtool:    $AVBTOOL"
echo "file ctx:   $([ "$HAS_FC" = 1 ] && echo "$FC" || echo '(none, smoke test)')"
echo "key:        $KEY"

rm -f -- "$OUT"
echo "Building EROFS image ..."
"$MKFS" -zlz4hc,9 --all-root "${FC_ARGS[@]}" --mount-point=/ -T "$LIME_BUILD_TIME" "$OUT" "$ROOT"

SIZE=$(stat -c %s "$OUT")
[ "$SIZE" -gt 0 ] || die "mkfs.erofs produced an empty image"

# Leave room for the AVB hashtree + footer. Keep the same generous formula as
# the upstream klee build, because AVB is not always able to grow the file.
PART_SIZE=$(( (SIZE + SIZE / 100 + 16 * 1024 * 1024 + 4095) / 4096 * 4096 ))
echo "Adding AVB hashtree footer (partition size $PART_SIZE bytes) ..."
"$AVBTOOL" add_hashtree_footer \
  --image "$OUT" \
  --partition_name system \
  --partition_size "$PART_SIZE" \
  --hash_algorithm sha256 \
  --algorithm "$LIME_AVB_ALGORITHM" \
  --key "$KEY" \
  --do_not_generate_fec \
  --prop "com.android.build.system.os_version:$LIME_OS_VERSION"

"$AVBTOOL" verify_image --image "$OUT" | tail -1

FINAL_SIZE=$(stat -c %s "$OUT")
echo
echo "Built: $OUT"
echo "Size:  $FINAL_SIZE bytes ($(awk -v b="$FINAL_SIZE" 'BEGIN { printf "%.2f GiB", b / 1073741824 }'))"
sha256sum "$OUT"
echo
echo "Next:"
echo "  ADB_SERIAL=<serial> tools/lime_dsu_install.sh '$OUT'"
