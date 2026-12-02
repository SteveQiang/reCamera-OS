#!/bin/sh
# Trim build-only weight from the target rootfs before the filesystem images
# are generated.
#
# 0.5.0 ships Node.js 26 + Node-RED 4.1 + the Studio web bundle, which overflowed
# the 508M ext2 image that the 512MB ROOTFS partition can hold. Only files that
# are provably build-time-only or developer documentation are removed here:
#
#   - npm / npx / corepack in the target: the OS installs Node-RED and every
#     palette module at build time, and nothing on the device invokes npm
#     (the Node-RED runtime is loaded from /usr/lib/node_modules/node-red).
#   - test/, docs/, examples/, .github/ trees, *.md, *.map, *.ts sources inside
#     node_modules: package documentation and source maps, never required at
#     runtime by Node-RED or its nodes.
#
# The script must stay conservative: product assets (Studio web bundle, CJK
# fonts, preset models, Node-RED palette modules) are never touched.
set -eu

TARGET_DIR="${1:?target dir}"
rm -rf "$TARGET_DIR/usr/lib/node_modules/npm" \
       "$TARGET_DIR/usr/lib/node_modules/corepack"
rm -f "$TARGET_DIR/usr/bin/npm" "$TARGET_DIR/usr/bin/npx" \
      "$TARGET_DIR/usr/bin/corepack" 2>/dev/null || true

for root in "$TARGET_DIR/usr/lib/node_modules" "$TARGET_DIR/home/recamera/.node-red/node_modules"; do
    [ -d "$root" ] || continue
    find "$root" -type d \
        \( -name test -o -name tests -o -name __tests__ -o -name docs \
           -o -name examples -o -name .github \) -prune -exec rm -rf {} + 2>/dev/null || true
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

echo "rootfs-prune: target size now $(du -sb "$TARGET_DIR" | cut -f1) bytes"