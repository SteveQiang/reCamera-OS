#!/usr/bin/env bash
set -euo pipefail

# SG2002 eMMC recovery media: one bootable FAT32 partition containing the
# exact raw images produced by this build. Keep the output self-contained.
if (( $# != 2 )); then
    echo "usage: $0 OUTPUT_DIR IMAGE_NAME" >&2
    exit 2
fi
for tool in python3 mformat mcopy mdir zip sha256sum; do
    command -v "$tool" >/dev/null || { echo "missing tool: $tool" >&2; exit 2; }
done

output_dir=$(realpath "$1")
name=$2
[[ $name =~ ^[A-Za-z0-9._-]+$ ]] || { echo "invalid image name" >&2; exit 2; }
for file in fip.bin boot.emmc rootfs_ext4.emmc; do
    [[ -s "$output_dir/$file" ]] || { echo "missing or empty: $output_dir/$file" >&2; exit 2; }
done

start=2048
sectors=1228800 # 600 MiB FAT32, with 1 MiB alignment
offset=$((start * 512))
image="$output_dir/$name.img"
archive="$output_dir/$name.zip"
tmp_image="$output_dir/.$name.img.tmp"
tmp_archive="$output_dir/.$name.tmp.zip"
trap 'rm -f "$tmp_image" "$tmp_archive"' EXIT
rm -f "$tmp_image" "$tmp_archive"

python3 - "$tmp_image" "$start" "$sectors" <<'PY'
import struct
import sys

path, start, sectors = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
with open(path, "wb") as image:
    image.truncate((start + sectors) * 512)
    mbr = bytearray(512)
    # Active FAT32 LBA partition. CHS fields are saturated; LBA is authoritative.
    mbr[446:462] = struct.pack("<B3sB3sII", 0x80, b"\xfe\xff\xff",
                                0x0c, b"\xfe\xff\xff", start, sectors)
    mbr[510:512] = b"\x55\xaa"
    image.write(mbr)
PY

mformat -i "$tmp_image@@$offset" -T "$sectors" -F -H "$start" -v RESERVED ::
for file in fip.bin boot.emmc rootfs_ext4.emmc; do
    mcopy -i "$tmp_image@@$offset" "$output_dir/$file" "::$file"
done

# Verify file contents through the FAT reader; a valid MBR alone is insufficient.
verify_dir=$(mktemp -d "$output_dir/.recovery-verify.XXXXXXXX")
trap 'rm -rf "$verify_dir"; rm -f "$tmp_image" "$tmp_archive"' EXIT
for file in fip.bin boot.emmc rootfs_ext4.emmc; do
    mcopy -i "$tmp_image@@$offset" "::$file" "$verify_dir/$file"
    cmp "$output_dir/$file" "$verify_dir/$file"
done
rm -rf "$verify_dir"
mdir -i "$tmp_image@@$offset" ::

mv "$tmp_image" "$image"
(cd "$output_dir" && zip -q -1 -j "$tmp_archive" "$name.img")
mv "$tmp_archive" "$archive"
rm -f "$image"
echo "Recovery image ready: $archive"
