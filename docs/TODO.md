# ZDOS TODO List

## Kernel and system
- [x] Improve real-time performance.
- [ ] Memory protection, simplified - under question.
- [ ] `fork` for forking servers (after memory protection).
- [ ] Per-task variables.
- [ ] Smaller stacks, for mcrocontroller editions.
- [x] Random bytes from ZDOS where the CPU has no RDRAND.
- [x] Time from the network (NTP).
- [ ] Timezones support.
- [ ] ACPI power off and restart on Metal and BIOS without APM.
- [x] Shared library code (partial).
- [ ] Virtual consoles and terminals (tty).
- [x] Serial ports for programs (`COM1`), with the UART's interrupt.
- [ ] Event queue filters - under question.
- [ ] BIOS: Run DOS programs and games on the real CPU - under question.
- [ ] Run programs compiled for some other OS.
- [x] `GROUPADD`, `GROUPDEL`.
- [ ] Real and retro hardware tests: Pentium II / III / IV; ARM64; RISC-V; network cards, HDA codecs, USB hubs.
- [ ] `/dev` as a folder (`ls /dev`).
- [ ] Power saving: CPU, screen, battery indicator, chips.

## Screen and input
- [x] Graphical user interface.
- [x] Freetype fonts.
- [x] VESA modes on BIOS.
- [ ] Keyboard layouts: Japanese (input method), Hebrew and Arabic (right-to-left).
- [ ] USB hubs and hot-plugging check on real hardware.

## Audio
- [x] Several programs mixing (music in a background tab).
- [x] Sound for Doom.
- [ ] virtio-sound (ARM64, RISC-V on QEMU); ES1370 / ES1371, Trident.
- [x] HDA on real machines: Realtek ALC, headphone jacks.
- [ ] HDA quirks: GPIO amplifiers, pin fixups.
- [x] Sound recording.

## Disks and file systems
- [ ] Cache sizes in SYSTEM.CFG - under consideration.
- [ ] Robust filesystem caching - under consideration.
- [ ] 4Kn disks (4096-byte logical sectors).
- [ ] exFAT, read and write.
- [ ] ISO 9660 with Joliet and Rock Ridge, read only, with ATAPI for real drives.
- [x] ZFS filesystem simplified support.
- [ ] GPT disk (partition) editor in FDISK (or GDISK).
- [x] SD cards and eMMC.
- [ ] SD cards: plugging in while ZDOS runs, faster modes.

## Network
- [ ] IPv6.
- [x] Ethernet of Raspberry Pi 4, JH7110, K1, and K3.
- [ ] Ethernet of TH1520 and Allwinner D1.
- [x] RTL8168 interrupts on real cards tests.
- [ ] Sockets as standard streams.
- [ ] Virtio and Amazon ENA driver tests on Cloud VMs and EC2 instance.
- [x] DHCP check for existing IP, IP_PKTINFO / `recvmsg` for C programs.
- [ ] DNS over TCP.
- [ ] NAT as a firewall, hairpin NAT.
- [x] The default router update on link change.
- [ ] Multiple default routers (`LWIP_HOOK_IP4_ROUTE_SRC`).
- [ ] IPCONFIG / NETSTAT showing NAT's table and the leases.
- [ ] ICMP redirects and network unreachable, a spanning tree.
- [ ] Improve speed and robustness of network stack.
- [ ] More cards: PCnet, Intel 8255x, 3c905, eepro100, etc.
- [ ] HTTPZ: RSA keys, HTTP/2, gzip on free cores, longer variables for CGI.
- [ ] Wi-Fi support.

## Apps and SDK
- [x] NetSurf: SVG; uploads and downloads - GUI Pickers.
- [x] File locks between programs (SQLite too).
- [ ] SQLite: WAL (shared memory).
- [x] `SDL2.ZDL` testing.
- [ ] TinyGL / PortableGL: several cores, a 16-bit TinyGL for BIOS, PortableGL demos: nuklear or models - under question.
- [x] FFmpeg: text subtitles in ffplay (libass, FreeType), encoders.
- [x] DOSBox: MIDI device.
- [ ] MicroPython build folder as for other ports; now builds inside its repo.
- [ ] Quake II (yquake2) - under question.
- [ ] From Minix / BSD: curses, terminfo, nvi, less, more; tr, tee, seq, paste, join, split, fold, fmt, column, comm, cmp, rev, nl ... as ash built-ins or programs; bzip2, xz, libarchive, libedit.
- [ ] C: file creation and access times.
- [ ] C library as a shared ZDL.
- [x] C++: `std::filesystem` with ZDOS paths.
- [ ] Console in event queues and `socketpair` (Rust terminal programs) - under question.
- [x] QuickJS-ng with web server and SQLite.
- [ ] QuickJS-ng: database clients (Mongo, Redis).
- [x] File manager: GUI; terminal implemented.
- [ ] MPlayer or other player.
- [x] Graphical text editors or word processors.
- [x] Spreadsheets app.
- [x] Picture editor.
- [x] PDF viewer.
- [ ] Antivirus.

## Platforms
- [x] RISC-V UEFI edition.
- [x] RISC-V Metal edition.
- [ ] ESP32 mini edition.
- [ ] STM32 mini edition.
