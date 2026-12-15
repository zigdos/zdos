#!/usr/bin/env bash
# Makes build/zfs.img (or IMAGE): a 100 MB disk with a ZFS pool the
# ZFS driver can write, plus two test files. Run as root:
#   sudo tools/zfs/make-image.sh [gpt|mbr|whole] [IMAGE]
# The pool is in partition 1 at 1 MiB (whole: from sector 0).
set -euo pipefail

LAYOUT=${1:-gpt}
case "$LAYOUT" in
    gpt|mbr|whole) ;;
    *) echo "Usage: $0 [gpt|mbr|whole] [IMAGE]"; exit 1 ;;
esac

here=$(cd "$(dirname "$0")" && pwd)
IMAGE=$(realpath -m "${2:-$here/../../build/zfs.img}")
mkdir -p "$(dirname "$IMAGE")"
POOL_NAME="zdos"
MOUNT_DIR="/mnt/zfs_test"
LOOP_DEV=""

if [ "$EUID" -ne 0 ]; then
    echo "Error: this script must be run as root (sudo)."
    exit 1
fi

if ! lsmod | grep -q "^zfs"; then
    echo "Loading the ZFS kernel module..."
    modprobe zfs || { echo "Error: could not load the ZFS kernel module."; exit 1; }
fi

echo "Creating a blank 100 MB image ($IMAGE)..."
rm -f "$IMAGE"
dd if=/dev/zero of="$IMAGE" bs=1M count=100 status=none

case "$LAYOUT" in
    gpt)
        echo "Writing a GPT with one ZFS partition..."
        echo 'start=2048, type=516E7CBA-6ECF-11D6-8FF8-00022D09712B, name="zfs"' |
            sfdisk --quiet --label gpt "$IMAGE"
        ;;
    mbr)
        echo "Writing an MBR with one ZFS partition..."
        echo 'start=2048, type=bf' | sfdisk --quiet --label dos "$IMAGE"
        ;;
esac

# Exporting writes the final txg and marks the pool cleanly exported:
cleanup() {
    if zpool list "$POOL_NAME" >/dev/null 2>&1; then
        zpool export "$POOL_NAME" || true
    fi
    if [ -n "$LOOP_DEV" ]; then
        losetup -d "$LOOP_DEV" || true
    fi
    # Owned by the user who ran sudo, so QEMU can open it without root:
    if [ -n "${SUDO_USER:-}" ] && [ -f "$IMAGE" ]; then
        chown "$SUDO_USER": "$IMAGE"
    fi
}
trap cleanup EXIT

if [ "$LAYOUT" = whole ]; then
    LOOP_DEV=$(losetup -f --show "$IMAGE")
    VDEV=$LOOP_DEV
else
    LOOP_DEV=$(losetup -f --show -P "$IMAGE")
    VDEV=${LOOP_DEV}p1
    udevadm settle
    [ -b "$VDEV" ] || { echo "Error: $VDEV did not appear."; exit 1; }
fi

# The driver writes only pools without features (legacy space maps, no
# log space maps); ashift 9 for 512-byte sectors (it mounts up to 10).
# ZPL 5 (new files copy system attributes from an existing one), data
# uncompressed (metadata ZLE), fletcher4, one copy, no xattrs or ACLs
# (SELinux would put one on every file), no atime, 512-byte dnodes, 4
# KiB records (the cache keeps blocks up to 32 KiB).
echo "Creating pool $POOL_NAME..."
mkdir -p "$MOUNT_DIR"
zpool create -f -d \
    -o compatibility=legacy \
    -o ashift=9 \
    -O mountpoint="$MOUNT_DIR" \
    -O compression=off \
    -O checksum=fletcher4 \
    -O copies=1 \
    -O redundant_metadata=most \
    -O recordsize=4096 \
    -O dnodesize=legacy \
    -O version=5 \
    -O xattr=off \
    -O acltype=off \
    -O atime=off \
    -O normalization=none \
    "$POOL_NAME" "$VDEV"

echo "Writing test files..."
echo "Hello ZFS World from host side mapping!" > "$MOUNT_DIR/hello.txt"
dd if=/dev/zero of="$MOUNT_DIR/data.bin" bs=512 count=2000 status=none
# New files get the owner of their folder: a root writable by all lets
# every ZDOS user write.
chmod 0777 "$MOUNT_DIR"

# What would make the driver mount the pool read-only:
bad=$(zpool get -H -o property,value all "$POOL_NAME" | awk '$1 ~ /^feature@/ && $2 != "disabled" { print $1 "=" $2 }')
[ -z "$bad" ] || { echo "Error: pool features not disabled: $bad"; exit 1; }
[ -z "$(zfs list -H -t snapshot -r "$POOL_NAME")" ] || { echo "Error: the pool has snapshots."; exit 1; }

# On ZFS the inode number of a file is its object number:
echo "Object numbers (ls -i):"
ls -i "$MOUNT_DIR"
zpool sync "$POOL_NAME"
# The export leaves the intent log empty: the driver won't write a pool
# with log records to replay.

echo "Done: $IMAGE ($LAYOUT, pool $POOL_NAME, exported)"
