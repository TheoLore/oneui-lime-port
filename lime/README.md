# lime (Redmi 9T) bring-up files

This directory is the Redmi 9T-specific layer of the fork. It does not contain
Samsung or Xiaomi binaries.

| File | Purpose |
|---|---|
| `port.conf` | device facts, DSU defaults and build settings shared by the tools |
| `../docs/LIME_PORT.md` | the full technical plan, blockers and test matrix |
| `../tools/lime_probe.sh` | read-only audit over ADB (DSU support, vendor API, free space, super layout) |
| `../tools/lime_inspect_base.sh` | sanity-check an extracted One UI 9 system tree |
| `../tools/lime_build_dsu.sh` | build an EROFS + AVB `system.img` from that tree |
| `../tools/lime_dsu_install.sh` | install it with `gsi_tool` without flashing |
| `../tools/lime_collect.sh` | save pstore/logcat after a boot attempt |

The port is **not finished**. The missing piece is not a script: it is a
matching One UI 9 system tree plus device-side logs. See the top-level
`README.md` for the exact status.
