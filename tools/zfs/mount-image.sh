#!/usr/bin/env bash
# Mounts build/zfs.img on this host as pool zdos at /mnt/zfs_test:
#   sudo tools/zfs/mount-image.sh mount [IMAGE] [ro] | umount | status
# Always umount before booting ZDOS: the export leaves an empty intent
# log, which the driver needs. Never "zpool upgrade": ZDOS would only
# read it then.
set -euo pipefail

ACTION=${1:-}
here=$(cd "$(dirname "$0")" && pwd)
IMAGE=$(realpath "${2:-$here/../../build/zfs.img}")
READONLY=${3:-}
POOL_NAME="zdos"

usage() {
    sed -n '4,6p' "$0" | sed 's/^# *//'
    exit 1
}
[ -n "$ACTION" ] || usage
[ "$EUID" -eq 0 ] || { echo "Error: run as root (sudo)."; exit 1; }
[ -f "$IMAGE" ] || { echo "Error: no image $IMAGE"; exit 1; }

loops() {
    losetup -j "$IMAGE" -O NAME -n 2>/dev/null || true
}

case "$ACTION" in
mount)
    if zpool list "$POOL_NAME" >/dev/null 2>&1; then
        echo "Pool $POOL_NAME is already imported:"
        zfs list -o name,mountpoint,mounted "$POOL_NAME"
        exit 0
    fi
    if fuser "$IMAGE" >/dev/null 2>&1; then
        echo "Error: $IMAGE is in use (QEMU?); stop it first."
        exit 1
    fi
    lsmod | grep -q "^zfs" || modprobe zfs
    loop=$(loops | head -n 1)
    [ -n "$loop" ] || loop=$(losetup -f --show -P "$IMAGE")
    udevadm settle
    # GPT or MBR: the pool is in partition 1; "whole": on the disk itself:
    vdev=$loop
    [ -b "${loop}p1" ] && vdev=${loop}p1
    opts=()
    [ "$READONLY" = ro ] && opts+=(-o readonly=on)
    if ! zpool import -d "$vdev" "${opts[@]}" "$POOL_NAME"; then
        echo "Import failed. If ZPOOL says the pool was last used by another"
        echo "system (ZDOS left it open), check it and import with -f by hand:"
        echo "  zpool import -f -d $vdev $POOL_NAME"
        losetup -d "$loop" || true
        exit 1
    fi
    zfs list -o name,mountpoint,mounted "$POOL_NAME"
    ;;
umount | unmount)
    if zpool list "$POOL_NAME" >/dev/null 2>&1; then
        sync
        zpool export "$POOL_NAME"
        echo "Pool $POOL_NAME exported."
    fi
    for loop in $(loops); do
        losetup -d "$loop"
        echo "Freed $loop."
    done
    # Owned by the user who ran sudo, so QEMU can open it without root:
    if [ -n "${SUDO_USER:-}" ]; then chown "$SUDO_USER": "$IMAGE"; fi
    ;;
status)
    echo "Loop devices: $(loops | tr '\n' ' ')"
    zpool status "$POOL_NAME" 2>/dev/null || echo "Pool $POOL_NAME not imported."
    ;;
*)
    usage
    ;;
esac
