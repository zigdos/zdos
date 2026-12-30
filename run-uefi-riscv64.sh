#!/bin/bash
# Runs ZDOS for RISC-V UEFI in QEMU (virt, virtio).
#   ./run-uefi-riscv64.sh [QEMU options]
set -e
here=$(cd "$(dirname "$0")" && pwd)

if [ -f "$here/zdos-uefi-riscv64.img" ]; then
    dir=$here
    disk=$here/zdos-uefi-riscv64.img
else
    dir=$here/build/uefi-riscv64
    disk=$dir/system.img
fi
[ -f "$disk" ] || { echo "$disk missing: run zig build uefi-riscv64 first"; exit 1; }

test_disks=()
if [ -n "${ZDOS_TEST_DISKS:-}" ]; then
    [ -d "$here/build/test-disks" ] || { echo "build/test-disks missing: run zig build test-disks first"; exit 1; }
    test_disks+=(-drive "file=$here/build/test-disks/gpt.img,if=none,id=data,format=raw" -device virtio-blk-pci,drive=data)
fi

# ZDOS_GAMES="NAME ...": folders of build/GAMES as drives, read
# only without ZDOS_GAMES_WRITE=1
games_ro=on
[ -n "${ZDOS_GAMES_WRITE:-}" ] && games_ro=off
for g in ${ZDOS_GAMES:-}; do
    [ -d "$here/build/GAMES/$g" ] || { echo "build/GAMES/$g missing"; exit 1; }
    test_disks+=(-fsdev "local,id=$g,path=$here/build/GAMES/$g,security_model=none,readonly=$games_ro" -device "virtio-9p-pci,fsdev=$g,mount_tag=$g")
done

# PLAN9=FOLDER: a folder as a drive (PLAN9_WRITE=1: writable)
if [ -n "${PLAN9:-}" ]; then
    [ -d "$PLAN9" ] || { echo "PLAN9: no folder $PLAN9"; exit 1; }
    plan9=$(cd "$PLAN9" && pwd)
    plan9_ro=on
    [ -n "${PLAN9_WRITE:-}" ] && plan9_ro=off
    plan9_tag=$(basename "$plan9" | tr ', ' '__' | cut -c1-31)
    test_disks+=(-fsdev "local,id=plan9,path=${plan9//,/,,},security_model=none,readonly=$plan9_ro" -device "virtio-9p-pci,fsdev=plan9,mount_tag=$plan9_tag")
fi

# pflash keeps the settings made in the firmware setup:
code=""
brew=$(brew --prefix 2>/dev/null || true)/share/qemu
for pair in "/usr/share/edk2/riscv/RISCV_VIRT_CODE.qcow2 /usr/share/edk2/riscv/RISCV_VIRT_VARS.qcow2" \
            "/usr/share/qemu-efi-riscv64/RISCV_VIRT_CODE.fd /usr/share/qemu-efi-riscv64/RISCV_VIRT_VARS.fd" \
            "$brew/edk2-riscv-code.fd $brew/edk2-riscv-vars.fd" \
            "$here/firmware/RISCV_VIRT_CODE.qcow2 $here/firmware/RISCV_VIRT_VARS.qcow2" \
            "$here/firmware/RISCV_VIRT_CODE.fd $here/firmware/RISCV_VIRT_VARS.fd"; do
    c=${pair% *} v=${pair##* }
    if [ -f "$c" ] && [ -f "$v" ]; then
        code=$c
        format=raw
        [ "${c##*.}" = qcow2 ] && format=qcow2
        vars=$dir/RISCV_VARS.${v##*.}
        [ -f "$vars" ] || cp "$v" "$vars"
        break
    fi
done
[ -n "$code" ] || { echo "RISC-V UEFI firmware not found: install edk2-riscv64 / qemu-efi-riscv64"; exit 1; }

if [ "$(uname)" = Darwin ]; then display=cocoa audio=coreaudio; else display=sdl audio=pa; fi

# The CPU is always emulated.
exec qemu-system-riscv64 \
    -machine virt -cpu rv64,v=on -smp 4 -m 2G \
    -drive "if=pflash,unit=0,format=$format,readonly=on,file=$code" \
    -drive "if=pflash,unit=1,format=$format,file=$vars" \
    -drive "file=$disk,if=none,id=nvme0,format=raw" \
    -device nvme,serial=ZDOS0001,drive=nvme0,bootindex=0 \
    "${test_disks[@]}" \
    -device virtio-gpu-pci \
    -device qemu-xhci -device usb-kbd -device usb-mouse \
    -display $display \
    -netdev user,id=net0 -device virtio-net-pci,netdev=net0,romfile= \
    -audiodev $audio,id=snd \
    -device intel-hda -device hda-duplex,audiodev=snd \
    -rtc base=localtime \
    "$@"
