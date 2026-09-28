#!/bin/bash

export TARGET=$1
if [ -z "$TARGET" ]; then
    echo "Usage:  <project>"
    exit 1
fi
export PROJECT_OUT=$OUTDIR/$TARGET
export PROJECT_DIR=$(dirname $(realpath $DEFCONFIGS/${1}_defconfig))

export BR2_EXTERNAL="$EXTERNAL/br2-external"
export BUILDROOT_DIR=$(basename $(realpath $TOPDIR/buildroot*))
export UBOOT_DIR=$(basename $(realpath $TOPDIR/u-boot*))
export LINUX_DIR=$(basename $(realpath $TOPDIR/linux*))

CHANGELOG=$TOPDIR/CHANGELOG.md

source $EXTERNAL/setenv.sh || exit 1
defconfig ${TARGET} || exit 1

# copy project rootfs to buildroot overlay
rsync -av $PROJECT_DIR/rootfs/ $BR_OVERLAY_DIR

# Embed source identity in the image; final archive SHA256 is recorded beside it.
_os_commit=$(git -C "$TOPDIR" rev-parse HEAD) || exit 1
_osdrv_commit=$(git -C "$TOPDIR/osdrv" rev-parse HEAD) || exit 1
_build_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)
mkdir -p "$BR_OVERLAY_DIR/etc" || exit 1
cat > "$BR_OVERLAY_DIR/etc/firmware-provenance.json" <<EOF_PROVENANCE
{"schema":1,"kind":"release-candidate","app_commit":"309fb28656f3fcff698100162e01c2ada15ddaf0","os_commit":"$_os_commit","osdrv_commit":"$_osdrv_commit","built_at_utc":"$_build_utc","build_identity":"sg2002_recamera_emmc-$_os_commit-$_build_utc"}
EOF_PROVENANCE

##### [local-patch] point app packages at local source tree #####
LOCAL_APP_SRC="/appsrc"
if [ ! -d "$LOCAL_APP_SRC/solutions/supervisor" ]; then
    echo "[local-patch] ERROR: $LOCAL_APP_SRC not found in container; refusing to build from upstream git (would lose local changes)"
    exit 1
fi
echo "[local-patch] using local app source: $LOCAL_APP_SRC"
# The app source must match the recorded clean application commit byte-for-byte.
if ! (cd "$LOCAL_APP_SRC" && sha256sum -c "$EXTERNAL/app-source-309fb28.sha256" >/dev/null); then
    echo "[local-patch] FATAL: application source differs from commit 309fb28656f3fcff698100162e01c2ada15ddaf0" >&2
    exit 1
fi
_lws_sha=$(sha256sum "$LOCAL_APP_SRC/components/libwebsockets/prebuilt/lib/libwebsockets.a" 2>/dev/null | awk '{print $1}')
if [ "$_lws_sha" != "4f02da67203651a3dd6487d82b497099ed2ecbb3a55bc17cc393dbb028789d27" ]; then
    echo "[local-patch] FATAL: libwebsockets prebuilt hash differs" >&2
    exit 1
fi
# The static library and generated headers are pinned together in this OS
# source commit. Compare the whole prebuilt tree, including generated config.
_lws_check_dir=$(mktemp -d) || exit 1
if ! tar -xzf "$EXTERNAL/libwebsockets-prebuilt.tar.gz" -C "$_lws_check_dir" \
    || ! diff -qr "$_lws_check_dir/prebuilt" "$LOCAL_APP_SRC/components/libwebsockets/prebuilt" >/dev/null; then
    echo "[local-patch] FATAL: libwebsockets prebuilt tree differs" >&2
    rm -rf "$_lws_check_dir"
    exit 1
fi
rm -rf "$_lws_check_dir"
sed -i -e "s|^SSCMA_SUPERVISOR_SITE = .*|SSCMA_SUPERVISOR_SITE = ${LOCAL_APP_SRC}|" \
       -e "s|^SSCMA_SUPERVISOR_SITE_METHOD = .*|SSCMA_SUPERVISOR_SITE_METHOD = local|" \
       -e "/^SSCMA_SUPERVISOR_GIT_SUBMODULES/d" \
    "$BR2_EXTERNAL/sscma-supervisor/sscma-supervisor.mk"
sed -i -e "s|^SSCMA_NODE_SITE = .*|SSCMA_NODE_SITE = ${LOCAL_APP_SRC}|" \
       -e "s|^SSCMA_NODE_SITE_METHOD = .*|SSCMA_NODE_SITE_METHOD = local|" \
       -e "/^SSCMA_NODE_GIT_SUBMODULES/d" \
    "$BR2_EXTERNAL/sscma-node/sscma-node.mk"
# force buildroot to re-extract/rebuild these packages (drop stamps + build dirs)
BR_BUILD_ROOT="$OUTDIR/$TARGET/$BUILDROOT_DIR/output/cvitek_CV181X_musl_riscv64/build"
rm -rf "$BR_BUILD_ROOT"/sscma-supervisor-* "$BR_BUILD_ROOT"/sscma-node-* 2>/dev/null || true
echo "[local-patch] cleared stale sscma-supervisor/sscma-node build dirs (if any)"
# pre-clean previously installed footprints in TARGET_DIR so stale files cannot survive a reinstall
BR_TARGET_DIR="$OUTDIR/$TARGET/$BUILDROOT_DIR/output/cvitek_CV181X_musl_riscv64/target"
rm -rf "$BR_TARGET_DIR/usr/share/supervisor" "$BR_TARGET_DIR/usr/local/bin/supervisor" "$BR_TARGET_DIR/usr/local/bin/sscma-node" "$BR_TARGET_DIR/home/recamera/.node-red" 2>/dev/null || true
echo "[local-patch] pre-cleaned supervisor/sscma-node footprints in TARGET_DIR"
##### [local-patch] end #####

##### [osdrv-camera-fix] require the committed, device-tested driver #####
_osdrv_expected=6525d1625f366a84977ae75007ed4bc9983e5e20
if [ "$(git -C "$TOPDIR/osdrv" rev-parse HEAD)" != "$_osdrv_expected" ]; then
    echo "[osdrv-camera-fix] FATAL: wrong osdrv commit" >&2
    exit 1
fi
for _f in interdrv/base/base_context.c interdrv/vi/chip/cv181x/vi.c interdrv/vi/chip/cv181x/vi_sdk_layer.c; do
    if ! cmp -s "$TOPDIR/osdrv/$_f" "$PROJECT_OUT/osdrv/$_f"; then
        echo "[osdrv-camera-fix] FATAL: copied driver differs: $_f" >&2
        exit 1
    fi
done
_vi="$PROJECT_OUT/osdrv/interdrv/vi/chip/cv181x/vi.c"
_bc="$PROJECT_OUT/osdrv/interdrv/base/base_context.c"
_vs="$PROJECT_OUT/osdrv/interdrv/vi/chip/cv181x/vi_sdk_layer.c"
[ "$(grep -c 'do_exit(1);' "$_vi" | head -n1)" = 0 ] || exit 1
[ "$(grep -c 'vc_total_grid > MO_TBL_SIZE' "$_vi" | head -n1)" = 1 ] || exit 1
[ "$(grep -c 'Touch the dequeued block only under the lock' "$_bc" | head -n1)" = 1 ] || exit 1
[ "$(grep -c 'Join it before changing any of those objects' "$_vs" | head -n1)" = 1 ] || exit 1
##### [osdrv-camera-fix] end #####






md5file=${TARGET}_md5sum.txt
ISSUE_FILE=$PROJECT_DIR/rootfs/etc/issue
if [ -f $ISSUE_FILE ]; then
    issue=$(cat $ISSUE_FILE)
fi
if [ -z "$issue" ]; then
    target_name="${1}"
else
    target_name=${CHIP}

    version_name=$issue
    target_name=${target_name}_${version_name}

    # TODO: get version from CHANGELOG.md base on project name
    if [ -f $CHANGELOG ]; then
        verison_num=$(awk -F' ' 'BEGIN {f=0} /^## .*/ && !f {print $2; f=1; exit}' $CHANGELOG)
        echo "$version_name $verison_num" >$BR_OVERLAY_DIR/etc/issue
        cp -fv $CHANGELOG $BR_OVERLAY_DIR/etc/
        target_name=${target_name}_${verison_num}
    fi

    target_name=${target_name}_${STORAGE_TYPE}
fi

export LIVE555_DIR=${TPU_SDK_INSTALL_PATH}
build_all || exit 1

##################################################
# gen packages
echo "Target name: ${target_name}"
echo "Output directory: ${OUTPUT_DIR}"

function gen_emmc_zip() {
    echo "Run ${FUNCNAME[0]}"

    pushd $OUTPUT_DIR
    if [ -f upgrade.zip ]; then
        rm -rf ${1}.zip
        cp -fv upgrade.zip ${1}.zip || exit 1
    fi
    popd

    echo "${FUNCNAME[0]} ok"
}

function gen_rawimages_zip() {
    echo "Run ${FUNCNAME[0]}"

    pushd $OUTPUT_DIR/rawimages
    rm -rfv ../*rawimages.zip
    cp -fv ../fip.bin . || exit 1
    md5sum fip.bin boot.emmc rootfs_ext4.emmc >md5sum.txt
    zip -j rawimages.zip fip.bin boot.emmc rootfs_ext4.emmc md5sum.txt || exit 1
    rm -rf fip.bin
    mv -fv rawimages.zip ../${1}.zip
    popd

    echo "${FUNCNAME[0]} ok"
}

function gen_sd_recovery_zip() {
    echo "Run ${FUNCNAME[0]}"

    echo PROJECT_OUT=$PROJECT_OUT
    pushd $PROJECT_OUT
    ./build/tools/common/sd_tools/sd_gen_recovery_image.sh ${OUTPUT_DIR} ${1}
    popd

    echo "${FUNCNAME[0]} ok"
}

function gen_sd_zip() {
    echo "Run ${FUNCNAME[0]}"

    echo PROJECT_OUT=$PROJECT_OUT
    pushd $PROJECT_OUT
    ./build/tools/common/sd_tools/sd_gen_burn_image.sh ${OUTPUT_DIR} ${1}
    popd

    echo "${FUNCNAME[0]} ok"
}

function gen_swu() {
    echo "Run ${FUNCNAME[0]}"

    pushd $OUTPUT_DIR
    rm -rfv *.swu
    cd rawimages/
    cp ${PROJECT_OUT}/build/tools/common/sw-description .
    FILES="sw-description rootfs_ext4.emmc"
    for i in $FILES; do
        echo $i
    done | cpio -ov -H crc >${1}.swu
    mv -fv *.swu ../
    cd ..
    zip -j ${1}_swu.zip *.swu || exit 1
    popd

    echo "${FUNCNAME[0]} ok"
}

function check_zip() {
    file=$1
    if [ -f ${file} ]; then
        md5sum ${file} >>${2}
    else
        echo "Gen ${file} failed!"
        exit 1
    fi
}

function gen_md5sum() {
    echo "Run ${FUNCNAME[0]}"

    pushd $OUTPUT_DIR/ >/dev/null 2>&1
    rm -rf $md5file

    LIST=$(find . -maxdepth 1 -name "${target_name}*.zip")
    while IFS= read -r file; do
        file=$(basename $file)
        check_zip $file $md5file
    done <<<"$LIST"

    echo "Success"
    popd >/dev/null 2>&1
}

function gen_sdk() {
    echo "Run ${FUNCNAME[0]}"

    pushd $OUTDIR
    rm -rf ${1}.tar.gz
    SDK_LIST=(
        "${TARGET}/buildroot-2021.05/output/cvitek_CV181X_musl_riscv64/host/riscv64-buildroot-linux-musl/sysroot/usr/include"
        "${TARGET}/buildroot-2021.05/output/cvitek_CV181X_musl_riscv64/host/riscv64-buildroot-linux-musl/sysroot/usr/lib"
        "${TARGET}/cvi_mpi/include"
        "${TARGET}/cvi_mpi/lib"
        "${TARGET}/cvi_mpi/modules"
        "${TARGET}/osdrv/interdrv"
        "${TARGET}/cvi_rtsp/install"
        "${TARGET}/install/soc_${TARGET}/rootfs/mnt/system/lib"
        "${TARGET}/install/soc_${TARGET}/tpu_musl_riscv64/cvitek_tpu_sdk/include"
        "${TARGET}/install/soc_${TARGET}/tpu_musl_riscv64/cvitek_tpu_sdk/lib"
        "${TARGET}/install/soc_${TARGET}/tpu_musl_riscv64/cvitek_tpu_sdk/opencv"
    )
    MISSING=0
    for p in "${SDK_LIST[@]}"; do
        if [ ! -e "$p" ]; then
            echo "[gen_sdk] Missing path: $p" >&2
            MISSING=1
        fi
    done
    if [ $MISSING -eq 1 ]; then
        echo "[gen_sdk] Abort: one or more required paths are missing." >&2
        popd
        return 2
    fi
    # Use --warning=no-file-changed to reduce noise; build deterministic list file
    printf "%s\n" "${SDK_LIST[@]}" >.sdk_filelist.txt
    tar -czvf ${1}.tar.gz -T .sdk_filelist.txt || {
        echo "[gen_sdk] tar failed" >&2
        popd
        return 3
    }
    rm -f .sdk_filelist.txt
    mv -fv ${1}.tar.gz "$OUTPUT_DIR" || {
        echo "[gen_sdk] move failed" >&2
        popd
        return 4
    }
    popd
}






##### [local-patch] skip unrequested artifacts (only emmc zip + ota rawimages wanted) #####
gen_sd_recovery_zip() {
    echo "Run ${FUNCNAME[0]}"
    echo "[local-patch] skipped: sd recovery image not requested"
    echo "${FUNCNAME[0]} ok"
}
gen_sd_zip() {
    echo "Run ${FUNCNAME[0]}"
    echo "[local-patch] skipped: sd burn image not requested"
    echo "${FUNCNAME[0]} ok"
}
gen_sdk() {
    echo "Run ${FUNCNAME[0]}"
    echo "[local-patch] skipped: sdk tarball not requested"
    echo "${FUNCNAME[0]} ok"
}
##### [local-patch] end #####

if [ $STORAGE_TYPE = "emmc" ]; then
    gen_emmc_zip ${target_name} || exit 1
    gen_rawimages_zip ${target_name}_ota || exit 1
    gen_sd_recovery_zip ${target_name}_recovery || exit 1
    gen_sd_zip ${target_name}_sd_compat || exit 1
    gen_swu ${target_name} || exit 1
else
    gen_sd_zip ${target_name} || exit 1
fi

gen_sdk ${target_name}_sdk || exit 1
gen_md5sum || exit 1
