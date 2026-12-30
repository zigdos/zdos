#!/bin/bash
# Runs ZDOS for BIOS PCs in QEMU: i440FX, Pentium 4, 4 cores, 1 GB, IDE.
#   ./run-bios-x86.sh [floppy] [QEMU options]
set -e
here=$(cd "$(dirname "$0")" && pwd)

if [ -f "$here/zdos-bios-x86.img" ]; then
    dir=$here
    disk=$here/zdos-bios-x86.img
else
    dir=$here/build/bios-x86
    disk=$dir/system.img
fi
[ -f "$disk" ] || { echo "$disk missing: run zig build x86 first"; exit 1; }

boot=c
if [ "$1" = floppy ]; then
    boot=a
    shift
    [ "$dir" = "$here" ] && { echo "A release has no boot floppy: start from the source folder"; exit 1; }
    [ -f "$dir/floppy.img" ] || { echo "$dir/floppy.img missing: run zig build x86 first"; exit 1; }
fi

other_disks=()
if [ -f "$dir/floppy.img" ]; then
    other_disks+=(-drive "file=$dir/floppy.img,format=raw,if=floppy,index=0")
fi
if [ -n "${ZDOS_TEST_DISKS:-}" ]; then
    [ -d "$here/build/test-disks" ] || { echo "build/test-disks missing: run zig build test-disks first"; exit 1; }
    other_disks+=(-device ich9-ahci,id=ahci -drive "file=$here/build/test-disks/mbr.img,if=none,id=sata0,format=raw" -device ide-hd,drive=sata0,bus=ahci.0)
fi

# ZDOS_GAMES="NAME ...": folders of build/GAMES as drives, read
# only without ZDOS_GAMES_WRITE=1
games_ro=on
[ -n "${ZDOS_GAMES_WRITE:-}" ] && games_ro=off
for g in ${ZDOS_GAMES:-}; do
    [ -d "$here/build/GAMES/$g" ] || { echo "build/GAMES/$g missing"; exit 1; }
    other_disks+=(-fsdev "local,id=$g,path=$here/build/GAMES/$g,security_model=none,readonly=$games_ro" -device "virtio-9p-pci,fsdev=$g,mount_tag=$g")
done

# PLAN9=FOLDER: a folder as a drive (PLAN9_WRITE=1: writable)
if [ -n "${PLAN9:-}" ]; then
    [ -d "$PLAN9" ] || { echo "PLAN9: no folder $PLAN9"; exit 1; }
    plan9=$(cd "$PLAN9" && pwd)
    plan9_ro=on
    [ -n "${PLAN9_WRITE:-}" ] && plan9_ro=off
    plan9_tag=$(basename "$plan9" | tr ', ' '__' | cut -c1-31)
    other_disks+=(-fsdev "local,id=plan9,path=${plan9//,/,,},security_model=none,readonly=$plan9_ro" -device "virtio-9p-pci,fsdev=plan9,mount_tag=$plan9_tag")
fi

# KVM (Linux) or HVF (macOS), else emulation. ZDOS_ACCEL=tcg|kvm|hvf picks one.
# -accel or -enable-kvm among the arguments wins.
host_cpu() {
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; then echo arm64; return; fi # also under Rosetta
    case "$(uname -m)" in
        x86_64 | amd64 | i?86) echo x86 ;;
        arm64 | aarch64) echo arm64 ;;
        *) echo other ;;
    esac
}
pick_accel() { # the guest's CPU family: x86 or arm64
    if [ -n "${ZDOS_ACCEL:-}" ]; then echo "$ZDOS_ACCEL"; return; fi
    if [ "$(host_cpu)" = "$1" ]; then
        if [ "$(uname)" = Darwin ]; then
            [ "$(sysctl -n kern.hv_support 2>/dev/null)" = 1 ] && { echo hvf; return; }
        elif [ -r /dev/kvm ] && [ -w /dev/kvm ]; then
            echo kvm; return
        fi
    fi
    echo tcg
}
accel=$(pick_accel x86)
for a in "$@"; do
    case "$a" in -accel | --accel | -enable-kvm | --enable-kvm) accel="" ;; esac
done
accel_args=()
[ -n "$accel" ] && accel_args=(-accel "$accel")

# QEMU has no Pentium 4: a Pentium III with SSE2 as constructed Pentium 4:
cpu="pentium3,+sse2,vendor=GenuineIntel,family=15,model=2,stepping=9,xlevel=0x80000004,model-id=Intel(R) Pentium(R) 4 CPU 2.80GHz"

if [ "$(uname)" = Darwin ]; then display=cocoa audio=coreaudio; else display=sdl audio=pa; fi

# The graphics card: gl draws 3D on the GPU of the host, virtio on
# the CPU, std is a plain framebuffer. ZDOS_GPU= picks one, else gl
# if this computer can. -display among the arguments: virtio
has_device() { qemu-system-i386 -device help 2>/dev/null | grep "\"$1\"" >/dev/null; }
can_gl() {
    has_device virtio-vga-gl || return 1
    for a in "$@"; do
        case "$a" in -display | --display | -nographic | --nographic) return 1 ;; esac
    done
    for d in /dev/dri/renderD*; do
        [ -r "$d" ] && [ -w "$d" ] && return 0
    done
    return 1
}
gpu=${ZDOS_GPU:-$(can_gl "$@" && echo gl || echo virtio)}
case "$gpu" in
    gl)
        has_device virtio-vga-gl || { echo "ZDOS_GPU=gl: this QEMU has no virtio-vga-gl"; exit 1; }
        card=(-vga none -device virtio-vga-gl) display=$display,gl=on
        ;;
    virtio) if has_device virtio-vga; then card=(-vga virtio); else card=(-vga std); fi ;;
    std) card=(-vga std) ;;
    *) echo "ZDOS_GPU: gl, virtio, or std"; exit 1 ;;
esac

exec qemu-system-i386 \
    "${accel_args[@]}" \
    -machine pc -cpu "$cpu" -smp 4 -m 2G \
    -drive "file=$disk,format=raw,if=ide,index=0" \
    "${other_disks[@]}" \
    -boot $boot \
    "${card[@]}" -display $display \
    -serial mon:stdio \
    -rtc base=localtime \
    -netdev user,id=net0 -device e1000e,netdev=net0 \
    -audiodev $audio,id=snd -machine pcspk-audiodev=snd \
    -device ac97,audiodev=snd \
    "$@"

# note: soundblaster 16 does not work with display sdl
# and generally not compatible with qemu