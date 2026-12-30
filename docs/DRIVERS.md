# Drivers

The hardware ZDOS drives itself, on the metal editions (x86-64, ARM64, RISC-V) and the BIOS edition. The UEFI editions use the firmware's drivers instead, except for [P9.SYS](#p9sys). A driver is either built into the kernel or a `.SYS` file in `\SYSTEM\DRIVERS`, loaded at startup for the PCI devices it names ([SYS.md](SYS.md), [API](API.md#drivers-sys)). Interrupts means MSI-X or MSI on metal (RISC-V: also the device's PCI line), the device's PCI line on BIOS. Polled drivers are asked by ZDOS at short intervals.

**Disks**  
[ATA](#ata)  
[AHCI](#ahci)  
[NVMe](#nvme)  
[virtio-blk](#virtio-blk)  
[SD and eMMC](#sd-and-emmc)  
[P9.SYS](#p9sys)  

**USB**  
[xHCI](#xhci)  
[USB keyboard](#usb-keyboard)  
[USB mouse](#usb-mouse)  
[USB gamepads](#usb-gamepads)  
[USB mass storage](#usb-mass-storage)  
[USB serial](#usb-serial)  
[USB audio](#usb-audio)  

**PS/2**  
[PS/2 keyboard](#ps2-keyboard)  
[PS/2 mouse](#ps2-mouse)  

**NICs**  
[e1000 / e1000e](#e1000--e1000e)  
[RTL8139.SYS](#rtl8139sys)  
[RTL8168.SYS](#rtl8168sys)  
[virtio-net](#virtio-net)  
[Amazon ENA](#amazon-ena)  
[GENET.SYS](#genetsys)  
[DWMAC.SYS](#dwmacsys)  
[K1EMAC.SYS](#k1emacsys)  

**Graphics**  
[VIRTGPU.SYS](#virtgpusys)  

**Audio**  
[HDA.SYS](#hdasys)  
[AC97.SYS](#ac97sys)  
[ACP.SYS](#acpsys)  
[SB16.SYS](#sb16sys)  
[PC speaker](#pc-speaker)  

## Disks

On the BIOS edition every disk the BIOS sees also works through int 13h (floppies, USB sticks through the BIOS's emulation); the drivers below take over the disks they find, without real mode.

### ATA

ATA hard disks on the legacy IDE ports (primary and secondary channel), built into the kernel, BIOS edition only. LBA28 and LBA48, bus-master DMA where controller and drive have it, else PIO. Interrupt-driven (IRQ 14 and 15). ATAPI drives and SATA disks are left to other drivers.

### AHCI

SATA controllers in AHCI mode, built into the kernel. On metal: several ports, NCQ and ATAPI optical drives, with interrupts once tasks run. On BIOS: only the SATA disks the BIOS also reports, polled while a transfer runs (nothing between them); the firmware keeps the other ports.

### NVMe

NVMe SSDs, built into the kernel, metal editions only. Several namespaces and I/O queues, with interrupts once tasks run.

### virtio-blk

The disks of virtual machines (QEMU, KVM, cloud VMs), built into the kernel, metal editions only. virtio 1.x ("modern"); devices with only the legacy interface aren't driven. Interrupts once tasks run.

### SD and eMMC

SD cards and eMMC chips, built into the kernel, metal editions only. Controllers: the SD Host Controller standard (PCI card readers, Raspberry Pi 4, SpacemiT, T-Head, Sophgo), DesignWare (StarFive JH7110), and Allwinner. Up to 50 MHz, the CPU copying, without interrupts. A card has to be in its slot at startup.

### P9.SYS

Folders of another computer as drives, a `.SYS` driver for all editions. They come from a server in the network, or from the host of a virtual machine.

`DRIVES=` in `\CONF\P9.CFG` names servers over TCP, separated by commas, each as `HOST[:PORT][/FOLDER]` (port 5640 without one): `DRIVES=192.168.1.10/Data`. `M=` before a server assigns the letter M: (D to Z) to its drive: `DRIVES=M=192.168.1.10/Data`. The others, and those whose letter is taken, get the next free ones. In QEMU the host is 10.0.2.2. The network has to be on (`NETWORK=true`). The server is [P9SRV](NETWORK.md#file-server) on ZDOS, or p9srv on Linux, macOS, and Windows; others that speak 9P2000.L work too. Files aren't encrypted on their way.

Settings, File Sharing finds the folders of a server and adds them; drives come and go at once. `\CONF\P9.KEY` has the keys: a line `HOST=KEY` for each server, and a line with a key alone, which is this computer's own and is also used for servers without a line. A server without a key needs neither. Files edited by hand are read at the next startup.

QEMU on Linux and macOS also shares folders without a network, with virtio-9p; the tag becomes the label of the drive. QEMU for Windows can't: use a server there. The run scripts share a folder with `PLAN9=FOLDER`, and folders of `build/GAMES` with `ZDOS_GAMES="NAME ..."`. `PLAN9_WRITE=1` and `ZDOS_GAMES_WRITE=1` let programs write into them. The options for QEMU:

```sh
-fsdev local,id=data,path=FOLDER,security_model=none,readonly=on -device virtio-9p-pci,fsdev=data,mount_tag=DATA
```

- Up to 16 drives, after those of the disks
- Letter case of names counts
- Programs can write if the server allows it (QEMU: `readonly=off`)
- A change made on the other computer shows within a second
- Its owners and permissions aren't shown
- A server that went away is connected again when a file is used; until then files give errors, DRIVES says `(not connected)`, Files shows a red cross on the drive, and other drives go on working

## USB

USB works on the metal editions only, through xHCI controllers; the BIOS edition has the BIOS's emulation of USB keyboards and disks. Devices may be plugged in and pulled out while ZDOS runs.

### xHCI

USB 3 host controllers (they also drive USB 1 and 2 devices), and hubs on them, built into the kernel. On PCI, and on the chip of RISC-V boards. Polled during startup, until tasks run; interrupt-driven from then on. Older controllers (UHCI, OHCI, EHCI) aren't driven.

### USB keyboard

HID keyboards in the boot protocol, with their LEDs, built into the kernel; the layout is ZDOS's (`KEYB`).

### USB mouse

HID mice with up to 5 buttons and a wheel, read through their report descriptor, built into the kernel; mice whose descriptor can't be read fall back to the boot protocol (usually without the wheel).

### USB gamepads

HID gamepads and joysticks, and Xbox 360 pads, built into the kernel, metal editions only. Programs read them with `gamepad()` ([API](API.md#system-functions-systemzig)); Windows programs through DINPUT, XINPUT, or WINMM; SDL programs as joysticks.

### USB mass storage

USB sticks, card readers and disks speaking Bulk-Only Transport (SCSI commands), built into the kernel. A disk pulled out keeps its entry, for when it comes back.

### USB serial

USB serial adapters as COM ports, built into the kernel: FTDI chips (FT232 and their kin), CDC-ACM devices (Arduinos, modems, most microcontroller boards, ESP32-S2, S3, C3, and C6 by their own USB), WCH's CH340 and CH341, Silicon Labs CP210x (CP2102, CP2104, CP2105, CP2108: many ESP32 boards), and Prolific PL2303 (HX and the PL2303G family: most USB-RS232 cables). Each takes the lowest COM number no 16550 has (COM3 on most PCs, COM1 on ARM64 and RISC-V), shown on the screen as it is plugged in (`USB: COM3 (FT232R USB UART)`). Bytes come in by the controller's interrupt.

### USB audio

USB Audio Class 1 devices that play, record, or both, built into the kernel, metal editions only; up to 2 outputs and 2 inputs at once, also plugged in while ZDOS runs. Polled at 5 or 10 ms while a program plays or records, without interrupts.

## PS/2

### PS/2 keyboard

The keyboard on the 8042 controller, built into the kernel, BIOS edition and metal on x86-64 PCs. BIOS: interrupt-driven (IRQ 1) while a program waits for keys, otherwise read when a program asks; metal: polled at 1 ms while a program waits for keys, otherwise when a program asks.

### PS/2 mouse

The mouse on the 8042's second port, with a wheel where the mouse has one, built into the kernel, BIOS edition and metal on x86-64. BIOS: interrupt-driven (IRQ 12) while a program waits for keys, otherwise read when a program asks; metal: polled when a program asks for the mouse (and at each look for keys).

## NICs

The network runs on a CPU core of its own where there are several ([NETWORK.md](NETWORK.md)); interrupts are sent to that core (on BIOS, core 0 takes them and wakes it). `NETPOLLED=true` polls every card instead. In QEMU's user network the first UDP datagrams to a new socket can come late or be lost: not the drivers ([NETWORK.md](NETWORK.md#programs)).

### e1000 / e1000e

Intel's 8254x gigabit cards (82540, 82541, 82543, 82544, 82545, 82546, 82547) and the 82574 (e1000e), built into the kernel, metal and BIOS editions. Metal: interrupts where the card has MSI-X or MSI (the 82574 does; the older PCI cards mostly don't, and are polled at 2 ms); BIOS: interrupts.

### RTL8139.SYS

Realtek RTL8139 and RTL8129, 10/100 Mbit/s, and their clones (D-Link, SMC, Accton, Allied Telesyn, Planex, Edimax and others), a `.SYS` driver for metal and BIOS. Metal: polled at 2 ms (the card has no MSI), on RISC-V interrupts; BIOS: interrupts.

### RTL8168.SYS

Realtek's gigabit and 2.5 gigabit PCIe cards: RTL8168 / 8111 (most onboard LAN), 8411B and 8125A / B, set up after Realtek's FreeBSD driver; other members of the family are recognized but left alone. A `.SYS` driver for metal and BIOS. Metal: interrupts (MSI-X or MSI), polled at 2 ms if they can't be connected; BIOS: interrupts, likewise. Run on a real RTL8111/8168 card, polled; its interrupts not yet tried there.

### virtio-net

The network card of virtual machines (QEMU, KVM, cloud VMs), built into the kernel, metal editions only. virtio 1.x ("modern") only. Interrupts (MSI-X).

### Amazon ENA

The Elastic Network Adapter of AWS's Nitro instances (x86-64 and Graviton), built into the kernel, metal editions only. One receive and one transmit queue, polled at 2 ms. Not yet run on AWS.

### GENET.SYS

The gigabit Ethernet of the Raspberry Pi 4, a `.SYS` driver for metal on ARM64. Interrupts.

### DWMAC.SYS

Synopsys DesignWare gigabit Ethernet in StarFive JH7110 and SpacemiT K3, a `.SYS` driver for metal on RISC-V. Interrupts through the PLIC, else polled at 2 ms.

### K1EMAC.SYS

The gigabit Ethernet of SpacemiT K1, a `.SYS` driver for metal on RISC-V. Interrupts through the PLIC, else polled at 2 ms.

## Graphics

### VIRTGPU.SYS

The graphics card of virtual machines (QEMU, KVM), a `.SYS` driver for metal and BIOS. On metal it also drives the screen and switches its resolution. With virgl on the host it draws for Direct3D and OpenGL, else the CPU does; the startup messages and the Display page of Settings tell which. Polled.

`ZDOS_GPU=` before a run script of these editions picks the card:

- `gl`: 3D drawn by the GPU of the host; the default if the host has a GPU and its QEMU has virgl
- `virtio`: 3D drawn by the CPU; the default otherwise, and with `-display` among the arguments
- `std`: a plain framebuffer, without the driver

Drivers for NVIDIA, Radeon, and Intel cards are in the zdos-gpus project ([GPUS.md](GPUS.md)).

## Audio

Cards play 16-bit stereo, at the rate `SOUNDRATE=` sets ([CONFIG](CONFIG.md#sound)); ZDOS converts, resamples, and mixes what programs give, so several play at once (`MIXER=`), each with a volume of its own under the card volume. One card plays: a USB audio device when one is plugged in, else the first a driver registers (`SNDOUTPUT=`); every card that can record does, one input at a time (`SNDINPUT=`).

### HDA.SYS

High Definition Audio controllers (any vendor), a `.SYS` driver for metal and BIOS. Plays on the connected outputs of the first codec with one (line out, speakers, headphones); speakers and headphones as `SNDOUTPUT=` sets ([CONFIG](CONFIG.md#sound)). Records from the microphones and line inputs on that codec; the built-in microphones of many newer laptops are not on it. Polled at 10 ms while one program plays or records, 5 ms while several play, not at all otherwise.

### AC97.SYS

AC'97 on Intel's ICH chipsets (82801AA up to ICH7, 440MX) and compatibles from NVIDIA (nForce, CK804, MCP) and AMD (8111, 768), a `.SYS` driver for x86 only. 48000 Hz, other rates where the codec has variable rate audio. Records from the microphone jack or line in. Polled like HDA.

### ACP.SYS

The microphones built into many Ryzen laptops (AMD Audio Coprocessor), a `.SYS` driver for metal and BIOS that only records. On a laptop without them it may record silence. Polled at 10 ms while a program records.

### SB16.SYS

The ISA Sound Blaster 16 at port 0x220 or 0x240, a `.SYS` driver for the BIOS edition only (it looks for the card itself). 16-bit stereo by DMA, 5000 to 44100 Hz. Plays, or records from the microphone jack or line in, not both at once. Polled like HDA.

### PC speaker

The PC's speaker, built into the kernel, the x86 editions (BIOS, UEFI, metal): tones and beeps (PIT channel 2), for programs without a sound card.
