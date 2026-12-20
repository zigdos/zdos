# Real-Time

ZDOS is real-time on the metal and BIOS editions: the highest-priority ready task runs within a bounded delay after its timer or device interrupt, whatever lower-priority tasks do.

The UEFI editions are cooperative, not real-time.

## Measured

Metal x86-64 on a real PC, RTLAT's (1 ms wake-ups, FIFO, priority 28, a thread per core) alone and under disk copies, DEMO graphics, HTTP over the loopback and all at once: two runs (6 and 14 threads) of five 10-minute phases, 60 million wake-ups, with poll idle mode ([rt-tests](rt-tests/)).

- Average: 1.7 µs late.
- Worst: 31 µs; 0 overruns.

How to measure: `ASH C:\SCRIPTS\realtime.sh [THREADS] [SECONDS] [PRIORITY] [FOLDER] [MODE...]`. Defaults: `2 60 28` and its JSON in `C:\RTLAT`; each MODE in turn, e.g. `hlt mwait poll`, else the mode set. In QEMU: `tests/rte/rt-tests.py`.

## Idle modes

How idle cores wait, in `/dev/latmode` (metal and BIOS; set by admins, until the next change or restart):

```
cat /dev/latmode            # the mode
echo poll > /dev/latmode    # from now on
```

- `hlt` (x86, default): the CPU may sleep deep, saving power; waking takes about 20 µs, up to about 1 ms.
- `mwait` (x86): a light sleep (C1), waking in a few µs; `hlt` where the CPU has no MONITOR/MWAIT.
- `wfi` (ARM64 and RISC-V, default): the core may stop its clock until an interrupt.
- `wfe` (ARM64): as `wfi`, also woken by events.
- `poll`: a busy wait, waking at once; idle cores run at full power.

UEFI: default only.

## How it works

- **Scheduling:** fixed priorities 0-31, FIFO and RR; earliest deadline first above every priority (a task out of its runtime waits for its next period; admission up to 95% of the cores). Affinity and isolated cores (`ISOLCPUS=`), which get no device interrupts and timer interrupts only for their own tasks. A task becoming ready wakes an idle core, else preempts the lowest priority below it. Nothing is paged to disk.
- **Preemptible kernel:** the timer or an interrupt switches tasks anywhere, in ZDOS's own code too, outside spinlock and interrupts-off sections. Each task has its own kernel state. Time, waits, mutexes, futexes, semaphores, signal masks, timers and `memory->alloc` don't take the kernel lock. File systems and disks have a lock of their own, so a task waiting for its disk doesn't hold up the console, the network or graphics. Lock holders inherit the priority of their waiters. A picture copied to the screen holds a screen lock, not the kernel lock (metal and BIOS; on UEFI the firmware copies it).
- **Timers:** tickless one-shot deadlines in nanoseconds (the local APIC, TSC-deadline mode where the CPU has it, on x86; the generic timer on ARM64; `stimecmp` or the SBI on RISC-V), armed after every switch for the earliest deadline, a time slice's end, and on core 0 every 1 ms for the network.
- **Threaded interrupts:** a handler acknowledges its device and leaves the rest to the task IRQ (FIFO, `IRQPRIO=`, default 30). The network runs on a core of its own (the last, or `NETCPU=`'s), or as the task NET with `NETCORE=false` (`NETPRIO=`, default 20; pinned with `NETCPU=`).
- **Sound:** the task SOUND (priority 20, never on isolated cores) mixes every 5 ms (10 ms while one program plays) under a sound lock, not the kernel lock; programs convert and resample their samples without the kernel lock too.
- **Memory:** `RTHEAP=16M` takes a pool at startup from which programs' memory comes first, in constant time.
- **Drivers:** every wait for NVMe, AHCI, xHCI, e1000 and IDE has a timeout; completion and receive loops are bounded by their rings. File systems, sound and the framebuffer run preemptible.
- **Interrupts-off sections** are short and bounded: the scheduler (work for the waiters and deadlines involved, never for every task; priority inheritance at most 64 deep), event queues, the real-time heap, the page allocator, device handlers; on BIOS also BIOS calls, which take the BIOS's own time.

## The BIOS edition

Preemptive on every core where the BIOS left the local APIC on, with its one-shot timer (else the PIT's). IDE and SATA (AHCI) disks go through ZDOS's own drivers, not int 13h. BIOS calls remain for floppies, other disks and video modes: they run on core 0 in real mode with interrupts in the BIOS's hands, and are the edition's limit.

## Settings

`CORES=`, `ISOLCPUS=`, `RTHEAP=`, `IRQPRIO=`, `NETCORE=`, `NETCPU=`, `NETPRIO=`, `NETPOLLED=` in `SYSTEM.CFG`; `/dev/latmode` ([Idle cores](#idle-modes)); RTPRIO (FIFO, RR, deadline) and CPUSET from the shell; on BIOS `own_ide`, `own_sata`, `lapic_timer` and `tasks_on_all_cores` in `platform/bios/config.zig`.

## Open

- BIOS: the local APIC timer's calibration fix is not yet measured.
- A lock per file system or volume (they share static caches and metal's bounce buffer); the console, the loader and the network's calls apart from the kernel lock.
