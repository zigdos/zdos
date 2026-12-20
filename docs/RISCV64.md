# ZDOS for RISC-V

ZDOS runs on 64-bit RISC-V machines with UEFI firmware, as a UEFI and a Metal edition. The kernel and the platform layers are those of x86-64 and ARM64; the CPU code, the start from the firmware, and the program format differ.

```sh
zig build uefi-riscv64   # build/uefi-riscv64/
zig build riscv64        # build/metal-riscv64/
./run-uefi-riscv64.sh    # QEMU "virt" machine
./run-metal-riscv64.sh
```

QEMU needs the RISC-V UEFI firmware: `edk2-riscv64` on Fedora, `qemu-efi-riscv64` on Debian / Ubuntu. `system.img` is laid out as on x86-64 (see [Building](../README.md#building)); `zig build test-disks` adds `data.img` with one empty ext2 partition (D:).

## Contents

1. [Status](#status)
2. [Requirements](#requirements)
3. [Boards](#boards)
4. [Metal edition](#metal-edition)
5. [USB stick or card](#usb-stick-or-card)
6. [How it differs from x86-64](#how-it-differs-from-x86-64)
7. [Programs](#programs)

---

## Status

- [x] UEFI and Metal editions, run scripts, release images.
- [x] C, C++, and Rust SDK.
- [x] Text console, disks (NVMe, SATA, virtio), and network on QEMU.
- [ ] GUI and sound on QEMU.
- [x] Board support in the Metal edition ([Boards](#boards)).
- [ ] Tested on real hardware.
- [x] U-Boot as the firmware (both editions, on QEMU).
- [x] Interrupts by IMSIC or PLIC.
- [x] Vector registers (V 1.0) for programs, where the CPU has them.
- [ ] Interrupts by PLIC with ACPI instead of a device tree: polled.
- [x] Ports.

## Requirements

- The RV64GC instruction set. Extensions ZDOS uses where they are: Sstc, Svpbmt, Zicbom, and V.
- UEFI firmware (EDK II, U-Boot) that starts ZDOS in supervisor mode. U-Boot has no MP Services: the UEFI edition runs on one core there, the Metal edition on all.
- For the Metal edition: the SBI's timer, hart state, IPI, and remote fence calls (OpenSBI has them), and a PCIe controller with standard configuration space (ECAM) or one of the chips below.

## Boards

The board code is written from the chip manuals, the OpenBSD drivers, and the Linux device trees. It has not run on real boards yet: reports of what works are welcome. `[•]` is written, `-` is not:

| Chip         | SD, eMMC | PCIe | USB | Ethernet |
| ------------ | :------: | :--: | :-: | :------: |
| SpacemiT K1  |   [•]    | [•]  | [•] |   [•]    |
| SpacemiT K3  |   [•]    | [•]  | [•] |   [•]    |
| JH7110       |   [•]    | [•]  | [•] |   [•]    |
| TH1520       |   [•]    |  -   |  -  |    -     |
| SG2042       |   [•]    |  -   |  -  |    -     |
| SG2002       |   [•]    |  -   |  -  |    -     |
| Allwinner D1 |   [•]    |  -   |  -  |    -     |

- SpacemiT K1: Banana Pi F3, Milk-V Jupiter, Orange Pi RV2.
- SpacemiT K3: Pico-ITX.
- StarFive JH7110: VisionFive 2, Milk-V Mars, Star64. USB is behind PCIe.
- T-Head TH1520: Lichee Pi 4A.
- Sophgo SG2042 and SG2002: Milk-V Pioneer, Milk-V Duo.
- Allwinner D1: Nezha, MangoPi MQ Pro.

With PCIe, NVMe and SATA disks and PCIe network cards work too. The UEFI edition uses what the firmware drives instead, on any board whose U-Boot has UEFI.

Without a battery-backed clock, the date is when ZDOS last ran, until `NTP=true` in `\CONF\SERVICES.CFG` gets it from the network ([NETWORK.md](NETWORK.md#time)). The CPU runs at the speed the firmware set.

The console is on the serial port and, if the firmware gives one, the screen. The lines at startup (`Board:`, `PCIe 0:`, `Disk 0:`) tell how far ZDOS came.

## Metal edition

Started by the firmware, ZDOS leaves it and drives the machine itself, with tasks on all cores and its own page tables.

- `src/platform/metal/machine_riscv64.zig`: the cores, interrupt pages, PCIe configuration space, and serial port, from the ACPI tables, else from the device tree.
- `switch_riscv64.zig`: traps and task switching; vector registers are saved only for a task interrupted after using them. Programs run in supervisor mode, as the kernel.
- `cpu_riscv64.zig`: the timer, through `stimecmp` where the CPU has Sstc, else the SBI.
- `smp_riscv64.zig`: the other cores, started and woken through the SBI.
- `paging_riscv64.zig`: 4 KiB pages in three levels (Sv39), more if the addresses need them. `RW_NX=true` works ([CONFIG.md](CONFIG.md)).
- `imsic.zig`: MSI and MSI-X through the IMSIC. On QEMU it needs `-machine virt,aia=aplic-imsic`, as the run script has it.
- `soc/`: the chips' own devices: clocks, resets, pins, and PCIe hosts.
- `src/arch/cache.zig`: devices that don't see the CPU cache (K1, K3, T-Head cores) get uncached memory.
- `plic.zig`: wired interrupts through the PLIC, where there is no IMSIC; the lines come from the device tree.

The console is also on the serial port: a 16550, else the SBI's debug console.

## USB stick or card

```sh
zig build usb-metal-riscv64                              # or usb-uefi-riscv64
./install.sh metal-riscv64 /run/media/$USER/ZDOS         # the mounted stick
```

The firmware starts `\EFI\BOOT\BOOTRISCV64.EFI`.

## How it differs from x86-64

|                        | x86-64              | RISC-V               |
| ---------------------- | ------------------- | -------------------- |
| UEFI boot file         | `BOOTX64.EFI`       | `BOOTRISCV64.EFI`    |
| API calling convention | Microsoft x64       | standard (LP64D)     |
| `.APP` magic           | `ZAP6`              | `ZAPR`               |
| Linker script          | `app-x86_64.ld`     | `app-riscv64.ld`     |
| Relocations            | `R_X86_64_RELATIVE` | `R_RISCV_RELATIVE`   |
| Millisecond counter    | TSC (`rdtsc`)       | `time` (`rdtime`)    |
| After loading          | nothing             | `fence.i`, all cores |

Zig 0.14 can't link a UEFI application for RISC-V. The kernel is linked as an ELF file (`src/boot/riscv64/kernel.ld`), and `tools/build/elf2efi.zig` makes `BOOTRISCV64.EFI` from it.

## Programs

The same sources, built for `riscv64-freestanding`:

```sh
sdk/bin/zdos-cc --arch=riscv64 hello.c -o HELLO.APP
```

```sh
zig build-exe -target riscv64-freestanding -O ReleaseSmall -fPIE \
    -fentry=zdos_entry -T sdk/linkers/app-riscv64.ld -femit-bin=hello.elf \
    --dep abi -Mroot=hello.zig -Mabi=src/kernel/abi.zig
zig objcopy -O binary hello.elf HELLO.APP
```

### Vector registers

Programs are built for RV64GC. A program with V code asks first, and has other code for CPUs without it:

```c
if (zdos->system->cpu_features() & ZDOS_CPU_RISCV_V) fast(); else plain();
```

ZDOS keeps the vector registers of each task. It offers them if every core has V 1.0 with registers of the same size, 128 to 512 bits.

### Linker scripts

Linker scripts of your own need RISC-V's small data sections: `.srodata`, `.sdata`, and `.sbss`.
