#!/bin/sh
# Trim build-only weight from the target rootfs before the filesystem images
# are generated, and normalise two leftovers of the reused build tree.
#
# 0.5.0 ships Node.js 26 + Node-RED 4.1 + the Studio web bundle, which put the
# target tree just over the 508M ext2 image that the 512MB ROOTFS partition can
# hold. Only developer documentation and test trees inside node_modules are
# removed; every runtime asset is kept (npm is kept too, so the Node-RED palette
# editor keeps working).
#
# NOTE: node-red scans "@node-red/nodes/examples" at startup - never prune
# "examples" (doing so makes Node-RED die with ENOENT while loading the palette).
set -eu

TARGET_DIR="${1:?target dir}"

for root in "$TARGET_DIR/usr/lib/node_modules" "$TARGET_DIR/home/recamera/.node-red/node_modules"; do
    [ -d "$root" ] || continue
    find "$root" -type d \
        \( -name test -o -name tests -o -name __tests__ -o -name .github \) \
        -prune -exec rm -rf {} + 2>/dev/null || true
    find "$root" -type f \( -name '*.md' -o -name '*.map' \) -delete 2>/dev/null || true
done

# --- Node.js C++ runtime -----------------------------------------------------
# nodejs.mk ships the GCC 16 libstdc++ (needed by the Node 26 binary) and points
# the libstdc++.so.6 SONAME at it from its own post-install hook. In per-package
# builds the external-toolchain package is merged into the target after that
# hook, so its own libstdc++.so.6 -> 6.0.28 (GCC 10, too old: node fails with
# "Error relocating /usr/bin/node ... symbol not found") wins. Re-point it here,
# after every package has been merged into the final target tree.
if [ -f "$TARGET_DIR/lib/libstdc++.so.6.0.35" ]; then
    ln -sf libstdc++.so.6.0.35 "$TARGET_DIR/lib/libstdc++.so.6"
    echo "rootfs-prune: libstdc++.so.6 -> libstdc++.so.6.0.35 (GCC 16 runtime)"
fi

# --- stale init script -------------------------------------------------------
# The build tree is reused from the 0.4.x image, whose app rootfs shipped
# /etc/init.d/S03node-red. Upstream 0.2.6 renamed the service to S92node-red and
# the supervisor now resolves the new name, so the old script is dead weight and
# would start a second Node-RED if it ever ended up enabled. Remove both prefix
# variants; the new image must ship S92node-red only.
rm -f "$TARGET_DIR/etc/init.d/S03node-red" "$TARGET_DIR/etc/init.d/K03node-red"

echo "rootfs-prune: target size now $(du -sb "$TARGET_DIR" | cut -f1) bytes"
