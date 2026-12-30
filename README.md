# ZIG-DOS (ZDOS)

A real-time operating system in the spirit of DOS with GUI. For 64-bit PCs, and 64-bit ARM and RISC-V machines with UEFI firmware; written in Zig. It implements partial POSIX support and partial Win32 API. It also has an edition for old 32-bit BIOS PCs.

```
ZDOS version 0.4 METAL

Drives:
  C:              minix     1,841 MB

Type HELP for a list of commands

C:\>DIR
 Volume in drive C has no label
 Directory of C:\
2026-11-09  23:20  <DIR> APPS
2026-11-09  23:20  <DIR> CONF
2026-11-09  23:20  <DIR> DATA
...
 10 Dir(s), 60,420,096 bytes free
```

---

## Contents

1. [About](#about)
2. [Installation](#installation)
3. [Running programs](#running-programs)
4. [Usage](#usage)
5. [Feature matrix](#feature-matrix)
6. [Further documentation](#further-documentation)

The commands and batch files are described in [docs/COMMAND.md](docs/COMMAND.md).

---

## About

ZIG-DOS or ZDOS is an operating system with graphical and command-line interfaces in the spirit of Windows or DOS: drive letters, a current directory per drive, the familiar commands (`DIR`, `CD`, `COPY` ..., plus Unix-style aliases `LS`, `CP` ...), batch files, and its own `.APP` programs written in Zig, C, C++, Rust. The shell is a program too, `COMMAND.APP`, like DOS's `COMMAND.COM`. Beyond that it has [users](docs/USERS.md) with Unix-style file permissions, a [network](docs/NETWORK.md), hardware drivers, libraries, and various apps and servers: supplied with the OS and ported. Programs can run at the same time, as tasks.

The editions share the kernel, the shell and the program API:

- **x86-64, ARM64, and RISC-V Metal**: started by the UEFI firmware, ZDOS then leaves it and drives the hardware itself: NVMe, SATA, virtio-blk, and USB disks, SD cards, network cards, USB (and on x86-64 PS/2) keyboards and mice, USB gamepads, the framebuffer. They add preemptive tasks on all CPU cores (on UEFI, tasks switch only inside ZDOS) and their own page tables.
- **x86-64, ARM64, and RISC-V UEFI**: runs on top of the firmware, which drives devices, the way MS-DOS used the BIOS. The kernel reaches the machine through a small platform layer.
- **x86 BIOS**: for old 32-bit PCs, with its own boot loader and drivers ([docs/BIOS.md](docs/BIOS.md)).
- **RISC-V boards** (Banana Pi F3, Milk-V Jupiter and Mars, VisionFive 2, and others): written, not tested yet ([docs/RISCV64.md](docs/RISCV64.md#boards)).
- **Raspberry Pi 4** (also Pi 400, CM4): the ARM64 edition with the Pi's UEFI firmware on an SD card ([docs/ARM64.md](docs/ARM64.md#raspberry-pi-4-also-pi-400-cm4)).


---

## Installation

### System requirements
- **CPU:** BIOS edition: Pentium Pro or later (i686). Metal and UEFI: an x86-64, 64-bit ARM (ARMv8-A), or 64-bit RISC-V (RV64GC) CPU; machine with UEFI firmware.
- **Cores:** up to 64 (BIOS edition: up to 16); tasks and threads as many as memory allows (up to 65,536).
- **RAM:** 32 MB or more for the BIOS edition; 64 MB or more for the others.
- **Disk:** 256 MB or more (hard disk, SSD, USB stick, CompactFlash or SD card); the BIOS edition also boots from a 1.44 MB floppy.

### QEMU images

Ready-to-use releases are provided for every edition, either as QEMU images or as installation packages for a USB stick or SD card (see [Releases](#releases)). To try ZDOS, unzip a QEMU image and start its run script, e.g. `./run-uefi-x86_64.sh`; only QEMU is needed.

### Prerequisites

To build ZDOS and its disk images you need Linux (macOS should work with the Homebrew packages) and:
- **Zig 0.14**, from [ziglang.org](https://ziglang.org) (Homebrew: `zig@0.14`).
- **dosfstools** (`mkfs.fat`) and **mtools**, to make the disk images and copy files into them; **e2fsprogs** (`mke2fs`) for the test disks.
- **binutils** (`as`, `ld`, `objcopy`), for the BIOS/x86 edition's boot loader only. On macOS that is `x86_64-elf-binutils`, used as `x86_64-elf-as` ... (`-Dbinutils-prefix=` changes the prefix).
- **zip**, for the release zips only.

```sh
sudo dnf install dosfstools mtools e2fsprogs binutils zip             # Fedora / Centos
sudo apt install dosfstools mtools e2fsprogs binutils zip             # Debian / Ubuntu
brew install zig@0.14 dosfstools mtools e2fsprogs x86_64-elf-binutils # macOS
```

`zig build` writes the partition tables and boot sectors itself (`tools/build/`), so it needs no `sfdisk`, `dd` or `truncate` and works on macOS.

To run ZDOS in an emulator you need QEMU and the UEFI firmware for it (OVMF for x86-64, edk2 for ARM64 and RISC-V); the BIOS/x86 edition needs only QEMU:

```sh
sudo dnf install qemu-system-x86 edk2-ovmf qemu-system-aarch64 edk2-aarch64 # Fedora / Centos
sudo apt install qemu-system-x86 ovmf qemu-system-arm qemu-efi-aarch64      # Debian / Ubuntu
sudo pacman -S qemu-full edk2-ovmf edk2-aarch64                             # Arch
brew install qemu                                                           # macOS
```

The RISC-V editions need `qemu-system-riscv edk2-riscv64` (Fedora) or `qemu-system-misc qemu-efi-riscv64` (Debian / Ubuntu).

### Building

```sh
zig build               # all editions
zig build uefi-x86_64   # one edition: uefi-x86_64, uefi-arm64, uefi-riscv64, x86 (BIOS); x86_64, arm64, riscv64: metal
zig build test-disks    # extra disks for testing in QEMU
zig build test          # the Win32 libraries' tests on the host (no QEMU)
```
The OS building does not include ports.
To build all ports, download their code and set up [the environment](ports/README.md).
```sh
ports/category/name/build.sh # one port
for b in ports/*/*/build.sh; do $b || { echo "FAILED: $b"; break; }; done # all ports
```

`build.zig` only compiles; `tools/build/disks.zig` then makes the images, step by step. Its `fillSystem()` says what goes onto drive C:.

Each edition has its folder in `build/`: `uefi-x86_64`, `bios-x86`, `uefi-arm64`, `uefi-riscv64`, `metal-x86_64`, `metal-arm64`, `metal-riscv64` (the Raspberry Pi 4 uses the ARM64 one: [ARM64.md](docs/ARM64.md#raspberry-pi-4-also-pi-400-cm4)). In `build/uefi-x86_64/`:

- `BOOTX64.EFI`: ZDOS itself, a UEFI application.
- `system.img`: the system disk, 2,000,000,000 bytes (it fits on a Minix drive as a file): the EFI System Partition (FAT32) with ZDOS (no letter) and the ZDOS partition, C:, a Minix V3 file system (UEFI and metal editions) or FAT32 (the BIOS edition). `disks.zig` formats it with `tools/disk/mkmfs3-host.zig` and fills it through ZDOS's own Minix driver (`tools/build/minix.zig`), so it needs no `mkfs.minix` or root; everything on it is root's, folders and programs mode 0755, other files 0644, `\TEMP` 1777 (see [Users](docs/USERS.md)).

`zig build test-disks` makes disks for testing file systems in `build/test-disks/`, the same for all editions:

- `gpt.img` (UEFI and metal), `mbr.img` (BIOS): an empty ext2 partition (D:) and a hidden FAT one (no letter, like a Windows recovery partition).
- `usb.img` (x86-64): a USB stick with one FAT16 partition.

The disks are filled as follows. `\EFI\BOOT\BOOTX64.EFI`: ZDOS (on the EFI System Partition). Then drive C: is filled from build folders and the sources, wherever it is written: the system image, a stick (`install.sh`), a release's `files/`. It gets:
- `\APPS`: ZDOS's programs from `build/<edition>/APPS/` (rebuilt every time) and the [ports](ports/README.md)' from `build/<edition>/APPS_3RD/` (kept).
- `\GAMES`: from `build/<edition>/GAMES/` (kept), and the files of big games from `build/GAMES/`, the same for all editions (kept).
- `\PROGRAMS`: from `build/<edition>/PROGRAMS/` (kept): programs with many their own files, each in a folder (Win32 and others).
- `\LIBS`: libraries from `build/<edition>/LIBS/` and `LIBS_3RD/`.
- `\DATA`: from `build/DATA/` and `data/`, the programs' data, the same for all editions (kept).
- `\SYSTEM`: ZDOS's own files: the fonts from `fonts/terminal/` and codepage maps from `fonts/codepages/` in `\SYSTEM\FONTS`, `keyb/` (keyboard layouts) in `\SYSTEM\KEYB`, drivers in `\SYSTEM\DRIVERS`. `\SYSTEM\TTF` holds TrueType and OpenType fonts for graphical programs: the static ones (not variable) from `fonts/TTF/` and `$ZDOS_PORTS_SRC/TTF/` (unset: `../TTF/`), at any depth; more can be copied there.
- `\SCRIPTS`, `\CONF`: from `scripts/` (batch files, Python scripts) and `conf/` (`SYSTEM.CFG`).
- `\TEMP`: empty, for temporary files (`TEMP=` in `SYSTEM.CFG`).
- `\DOCS`: this `README.md` and `docs/` that contains system manuals and `COPYING` that holds related copyright notices and licenses.

`./clean.sh` shows what takes space in `build/` and removes it by level:

```sh
./clean.sh                # the sizes; nothing is removed
./clean.sh tests          # what the tests left
./clean.sh ports          # sources and objects of ports; the installed ports stay
./clean.sh ports git      # those of one port
./clean.sh images         # the disk images
./clean.sh cache          # the Zig cache
./clean.sh all            # all of these, and dist/
./clean.sh everything     # build/ with the installed ports too; asks first
```

A cleaned port is compiled from the start next time.

### Running in QEMU

Each edition has its own run script, one plain QEMU command:

- `./run-metal-x86_64.sh`, `./run-metal-arm64.sh`: q35 PC or QEMU's "virt" ARM machine (see [docs/ARM64.md](docs/ARM64.md)) with the system disk as an NVMe SSD.
- `./run-uefi-x86_64.sh`: same q35 PC.
- `./run-uefi-arm64.sh`: the same "virt" ARM machine.
- `./run-metal-riscv64.sh`, `./run-uefi-riscv64.sh`: QEMU's "virt" RISC-V machine (see [docs/RISCV64.md](docs/RISCV64.md)), always emulated, with the system disk as an NVMe SSD.
- `./run-bios-x86.sh`: an old PC (see [docs/BIOS.md](docs/BIOS.md)); `./run-bios-x86.sh floppy` starts from the boot floppy.

ZDOS starts with C: only (and A:, the floppy, in the BIOS edition); `ZDOS_TEST_DISKS=1 ./run-metal-x86_64.sh` attaches the test disks too. `PLAN9=FOLDER` shows a folder of the host as a drive ([P9.SYS](docs/DRIVERS.md#p9sys)), `ZDOS_GAMES="NAME ..."` folders of `build/GAMES`. They are read-only unless `PLAN9_WRITE=1` or `ZDOS_GAMES_WRITE=1` is set. Extra arguments go to QEMU: `./run-uefi-x86_64.sh -m 512M`. Where this machine's CPU runs the edition's natively (x86-64 for the x86 and x86-64 editions, ARM64 for the ARM64 ones), they use KVM on Linux and HVF on macOS, else QEMU emulates the CPU; `ZDOS_ACCEL=tcg` (or `kvm`, `hvf`) chooses, as does an `-accel` of your own.

- The firmware's settings are kept in `build/uefi-x86_64/OVMF_VARS.fd`, so changes made in the firmware setup survive between runs. Delete that file to reset them.
- **Screen resolution / text size**: press **Esc** while QEMU boots, then go to *Device Manager -> OVMF Platform Configuration* and pick a resolution.
- The clock follows your local time (`-rtc base=localtime` in the run scripts).

### Tests

ZDOS's test suites are in `tests/`; each script's header gives its usage. They type at the text console, so they need `GUI=false` in `conf/SYSTEM.CFG`.

### Releases

```sh
zig build dist -Dversion=0.1     # dist/: the zips and SHA256SUMS-0.1-ZDOS
```

- `zdos-<version>-<platform>-<arch>.zip`: the metal or uefi platform images (`zdos-metal-*.img`, `zdos-uefi-*.img`) for x86_64, arm64, and riscv64 arch, run scripts for QEMU and QEMU's firmware.
- `zdos-<version>-bios-x86.zip`: `zdos-bios-x86.img` and `run-bios-x86.sh`, for QEMU or for writing to a disk.
- `zdos-<version>-usb-<platform>-<arch>.zip`: the metal or uefi editions for a USB stick or the Pi's SD card. when `rpi4u` is used as arch, it is the arm64 arch that comes with the RPi4's firmware.

The Raspberry Pi 4 firmware (https://github.com/pftf/RPi4) is taken from `../RPi4_UEFI_Firmware`, `$ZDOS_PORTS_SRC/RPi4_UEFI_Firmware` or `build/rpi4u-arm64` (or `zig build dist -Drpi4-firmware=<folder>`). Each stick folder has an `edition.txt` that tells `install.sh` what it holds.

In a release folder the run script runs the image beside it, and `install.sh` installs the files beside it without the edition named. The Metal and UEFI run scripts use the firmware installed with QEMU when there is one, else the copy in `firmware/`, which is copied from the machine that builds the release (`edk2-ovmf`, `edk2-aarch64`, `edk2-riscv64`). The folders the zips are made from are removed once zipped.

The files of big games are in neither the images nor the releases ([ports/README.md](ports/README.md#big-games)).

### Running on bare metal

ZDOS boots from a FAT32 USB stick or partition; drive C: may be FAT or Minix (V3). Drive C: can be on that USB or disk. To create the boot media:
1. Format a USB stick as FAT32 and mount it. Or, to have C: on its own partition, make two: a FAT32 one (a few MB are enough for the boot files) and one with FAT or Minix (`mkfs.minix -3`, or `build/host/mkmfs3` from `zig build mkmfs3`), and mount both.
2. Build the edition (`zig build x86_64`), then run `./install.sh metal-x86_64 /run/media/$USER/ZDOS` (example of a folder where the stick is mounted - use your correct path), or with C: apart `sudo ./install.sh metal-x86_64 /run/media/$USER/EFI /run/media/$USER/ZDOS`. It copies the system files and drive C: as the last build left them, from `build/` and the sources, skipping files already there with the same size and time, and shows its progress. It refuses a boot folder that is not on FAT or is this PC's own EFI System Partition. On Minix it makes everything root's, with the modes of the images (it must run as root then); macOS can write FAT only.
3. In the PC's firmware setup, **disable Secure Boot** (ZDOS is not signed), then boot from the stick, usually via the boot menu key (F12, F11, Esc or F8 depending on the manufacturer).
4. You can install ZDOS onto an SSD or HDD by calling `SYS` command and copying applications and all other system files of the ZDOS release to the first Minix V3 or FAT (non-ESP) partition, which will become drive C:.

For a Raspberry Pi 4, use `./install.sh uefi-rpi4u <card>`; see [docs/ARM64.md](docs/ARM64.md#raspberry-pi-4-also-pi-400-cm4).

---

## Running programs

Type the program's name, optionally with a path and arguments:

```
D:\>demo                       runs DEMO from the current directory, or from a PATH folder
D:\>demo.app                   same
D:\>demo api                   with the argument "api"
D:\>tools\myprog a b           runs D:\TOOLS\MYPROG.APP with arguments "a b"
C:\>d:\tools\myprog            from another drive
D:\TOOLS>..\myprog             relative path
```

- Without an extension, ZDOS tries `.APP`, then `.CMD` and `.BAT`.
- Program names are found in any letter case, even on Unix file systems (Minix, ext2, ZFS), where names are case-sensitive: `posixtest` runs `POSIXTEST.APP`.
- A program given **by name only** (no drive, no folder) is looked for in the current directory first, then in each folder of `PATH` (`C:\APPS` unless changed). Put your programs there to run them from anywhere. With a drive or folder in the name, only that place is searched.
- If a program returns a non-zero exit code, ZDOS shows `Program exited with code N`.
- Files a program left open and memory it did not free are released automatically.
- Each program has its own current drive and directories, starting from those of the program that ran it, as each process has on Unix: a change it makes ends with it (in DOS it stayed). See [CD](docs/COMMAND.md#cd).

### Multitasking
ZDOS provides virtual tabs. These tabs are screens each of which shows a running program.
You can run a program with `&`, e.g. `APP.APP &` and it will be rendered into a new tab. To switch to that tab use **Alt+Tab** or **Win/Cmd+Tab**.
This way you can run multiple programs and switch between them with these keys.

### Preinstalled programs

They are in `\APPS`, which is on the `PATH`, so they run from any directory; see [docs/APPS.md](docs/APPS.md).

Programs from other projects are [ports](ports/README.md), built by their own scripts; each port's README says how to use it.

To write your own programs, see [docs/DEVELOPER.md](docs/DEVELOPER.md).

---

## Usage

### Drives

At startup ZDOS finds FAT12/16/32 and Minix V3 partitions, and those of the file systems in `\SYSTEM\DRIVERS` (ext2, ZFS), and gives them letters:

- **A:, B:** are floppy drives (BIOS/x86 version), as in DOS. Booted from a floppy, ZDOS starts on A: and runs command interpreter from there.
- **C:** is the first non-ESP partition that holds `\APPS` and other system files or the USB stick when ZDOS is booted from one. A boot partition that holds only the boot files, with the system on a second partition gives C: to the partition that has `\APPS`, and gets D: itself. Only if there is no normal partition at all does the ESP become C:.
- **D:, E:, ...** are the other normal partitions, in firmware order, and the folders a virtual machine shares.
- **No letter** (`--`): **EFI System Partitions** (other than C:), which hold the boot loaders, and partitions flagged "hidden" or "no drive letter", like Windows recovery partitions. This keeps them from being changed by accident. `DRIVES` lists them; `DISKLET` gives them letters when you need them.

The startup list shows the drives with a letter. `DRIVES` also shows the others and marks the partition ZDOS was started from with `(boot)`, ESPs with `(system)` and flagged partitions with `(hidden)`. Programs only see drives with a letter.

Partitions with other file systems (NTFS, ext4 ...) get no letter; `DRIVES` lists them as not readable.

The metal and BIOS editions read every file system, FAT included, with ZDOS's own drivers.

On UEFI the firmware's FAT driver serves FAT partitions and ZDOS's own drivers the others, through their Block I/O (512-byte sectors). On firmware without the Partition Info protocol (older than UEFI 2.7) ESPs and hidden partitions can not be recognized and get ordinary letters.

USB sticks can be plugged in while ZDOS runs: they get the next free letters (on UEFI at the next look at the drives, on the metal editions at once). A stick pulled out keeps its letters, not ready, and gets them back when plugged in again. On the metal editions `EJECT E:` writes out a stick's data first, so it can be pulled out safely.

An ext2 or Minix drive left in the middle of a change (a crash or power cut while ZDOS was writing, or a disk last used by Linux or Minix and not unmounted) is mounted read only; the startup list says so and names the check: `CHKEXT2 D: -F` or `CHKMFS D: -F` repairs it, and after a restart it's writable again. FAT drives are always writable: run `CHKDSK D:` after a crash.

A ZFS pool on one disk is writable when it has no feature flags in use, no snapshots, and an empty intent log (as `tools/zfs/make-image.sh` makes one); others are read only.

Type a drive letter and a colon to switch drives: `D:`. Each drive remembers its own current directory, as in DOS.

### Paths

- Both `\` and `/` work as separators: `DOCS\WORK` and `DOCS/WORK` are the same.
- `.` is the current directory, `..` the parent, a leading `\` the root of the drive.
- A path can start with a drive: `E:\OLD.TXT`, or `D:REPORT.TXT` (in D:'s current directory). For POSIX compatibility: `/E:/OLD.TXT` works as `E:\OLD.TXT`.
- On FAT drives names are not case-sensitive: `readme.txt` finds `README.TXT`. On Unix file systems letter case counts, as on Linux: `readme.txt` and `README.TXT` are two files.
- Names on Unix file systems may hold any character but `\`, `/` and the 0 byte; names on FAT drives can not hold `" * : < > ? |`. A name that starts with one letter and `:` reads as a drive: write `.\a:b`.
- For programs ported from Unix, `/dev/null` is `NUL`, `/dev/tty` the keyboard and screen, `/dev/stdin`, `/dev/stdout` and `/dev/stderr` the program's standard streams, and `/tmp` (and what is in it) the `TEMP` folder (`C:\TEMP` if other `TEMP` is not set).
- **Quotes are optional.** Everything after a command is taken as the name, so `cd My Folder` works. `COPY` and `MOVE` work with two names as well. Quotes may stand anywhere in a name and are simply left out, as in Windows: `"My Folder"\Sub`, `"C:\My Folder"` and `C:\"My Folder"` are the same.

### The command line

Commands are not case-sensitive; a line can be up to 1023 characters.

- **Left** / **Right** arrow keys move the cursor within the line, **Home** / **End** jump to its start / end.
- **Backspace** / **Delete** delete the character before / at the cursor.
- **Up** / **Down** go through the history (the last 32 commands).
- **Tab** completes the command, program, file or folder name being typed (see below).

Typing inserts at the cursor. Going down past the newest command brings back the line you were typing.

**Tab** completion simply takes the alphabetically first match without alternatives. See more on how it works in the [command reference](docs/COMMAND.md#tab-completion).

### Graphical User Interface

The operating system has a windows-like grapical interface that consists of a window server; libraies: drawing, messaging, controls; and an explorer-like shell with a set of desktop applications. The GUI is based on double buffering with changed rectangles.
See the [GUI](docs/GUI.md) doc for more details.

### Text and encodings

ZDOS works in UTF-8: the shell, the programs and the file names. File contents are never converted: a file holds the bytes its program wrote.

The editions differ in how text reaches the screen:

- **Metal and UEFI** draw the text themselves with the font (`FONT=`), by Unicode code point, so every character the font has shows; `CODEPAGE=` is ignored.
- **BIOS** shows one byte per character, so the characters are converted with the codepage (`CODEPAGE=`, which also sets the bytes typed and shown). A character the codepage lacks shows as `?`. With `FONT=firmware` the screen is CP437 whatever `CODEPAGE=` says.

Typed text is UTF-8 too, so `echo Текст > file.txt` writes UTF-8 on both. A file in another encoding (CP866 from an old DOS tool) shows `?` where its bytes are not valid UTF-8.

### SYSTEM.CFG

`\CONF\SYSTEM.CFG` on the boot drive holds the system settings: an INI file whose every `NAME=value` becomes a global variable. The settings are in [docs/CONFIG.md](docs/CONFIG.md). `\CONF` folder also contains other configurations files.

### Users

ZDOS has users, groups and Unix-style file permissions: [docs/USERS.md](docs/USERS.md).

### Ctrl+C

As in DOS, **Ctrl+C** stops what is running; `^C` is shown at once:

- **At the prompt** it drops the line being typed and shows a new prompt.
- **Commands** stop at their next step: `TYPE`, `DIR` (also `-s`), `COPY` / `MOVE` / `DEL` / `RD` of many files or of trees. What was done stays done: copied files stay copied, deleted ones deleted. A single big file is copied to the end.
- **A pipe** (`A | B | C`) stops as a whole: the commands after it do not run.
- **Programs** end with ERRORLEVEL 255, closing their files, at their next screen output, key read, input read or wait. A program that started another one ends too, unless it takes Ctrl+C as a key.
- **Programs that use Ctrl+C themselves** (an editor copying text) ask ZDOS for it as an ordinary key; then it does not end them.
- **Batch files** ask `Terminate batch job (Y/N)?`.
- A question (`Overwrite ...? (Y/N)`, `PAUSE`) answered with Ctrl+C counts as no and stops the command.

---

## Feature matrix

ZDOS has three editions: BIOS (x86-32), UEFI (x86-64, ARM64, RISC-V), and Metal (x86-64, ARM64, RISC-V). File systems: FAT12/16/32, Minix V3, ext2/ext3, and ZFS. Core features: C, C++ and Rust SDKs, networking, multitasking, multiprocessor support, real time, multiple users with permissions, graphics and sound. [•] indicates implemented features.

| Feature                 | BIOS | UEFI | Metal |
| ----------------------- | :-:  | :-:  |  :-:  |
| IDE disks               | [•]  | [•]  |   -   |
| SATA disks              | [•]  | [•]  |  [•]  |
| NVMe disks              |  -   | [•]  |  [•]  |
| USB disks               | [•]  | [•]  |  [•]  |
| USB hot-plug            |  -   | [•]  |  [•]  |
| CD/DVD-ROM              |  -   |  -   |   -   |
| Network                 | [•]  | [•]  |  [•]  |
| Keyboard and mouse      | [•]  | [•]  |  [•]  |
| Key releases            | [•]  |  -   |  [•]  |
| True color graphics     | [•]  | [•]  |  [•]  |
| Sound cards             | [•]  |  -   |  [•]  |
| Preemptive multitasking | [•]  |  -   |  [•]  |
| Real time               | [•]  |  -   |  [•]  |
| Tasks on all cores      | [•]  |  -   |  [•]  |
| Paging                  |  -   |  -   |  [•]  |
| CPU faults as signals   | [•]  |  -   |  [•]  |
| Memory protection       |  -   |  -   |   -   |

BIOS and UEFI reach some devices through the firmware rather than their own drivers.

---

## Further documentation

- [docs/COMMAND.md](docs/COMMAND.md): every command, and batch files.
- [docs/APPS.md](docs/APPS.md): the applications: editor, picture viewer, archivers, demos, scripts.
- [docs/DEVELOPER.md](docs/DEVELOPER.md): writing programs for ZDOS in Zig, C or C++, and how ZDOS is built inside.
- [docs/API.md](docs/API.md): the program API reference.
- [docs/BIOS.md](docs/BIOS.md): the 32-bit edition for old BIOS PCs, and how it boots and drives the hardware.
- [docs/ARM64.md](docs/ARM64.md): the ARM64 edition and the Raspberry Pi 4.
- [docs/RISCV64.md](docs/RISCV64.md): the RISC-V editions.
- [docs/ASH.md](docs/ASH.md): the optional Unix-style shell.
- [docs/CONFIG.md](docs/CONFIG.md): the settings in `SYSTEM.CFG`.
- [docs/DRIVERS.md](docs/DRIVERS.md): the hardware ZDOS drives: disks, USB, PS/2, network cards, sound.
- [docs/GUI](docs/GUI.md): the graphical user interface (`ZWIN`).
- [docs/GPUS.md](docs/GPUS.md): graphics cards: installing, testing, and writing drivers.
- [docs/USERS.md](docs/USERS.md): users, groups and permissions.
- [docs/NETWORK.md](docs/NETWORK.md), [docs/SSH.md](docs/SSH.md), [docs/HTTPZ.md](docs/HTTPZ.md): the network, routing and NAT, the DHCP and DNS servers; SSH; the web server.
- [sdk/README.md](sdk/README.md): the C and C++ SDK, its C library, Rust.
- [ports/README.md](ports/README.md): how ports are laid out and built; each port has its own README.
- [docs/DEVLOG.md](docs/DEVLOG.md): what each version has.
- [docs/TODO.md](docs/TODO.md): what is planned.
- [docs/REALTIME.md](docs/REALTIME.md): how the metal and BIOS editions are real-time, and what was measured.
