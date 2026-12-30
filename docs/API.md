# Program API reference

The functions of the program interface. Writing programs: [DEVELOPER.md](DEVELOPER.md).

The API's version is 2 (ZDOS 0.3; 1 was 0.2's): a program declares the one it needs ([DEVELOPER.md](DEVELOPER.md#the-app-program-format)), 1 by default. All functions are reached through their groups (`src/kernel/abi.zig`, mirrored by `sdk/src/zdos.h`). Names below are the Zig wrappers of `apps/zdos/zdos.zig`, with the C form written with its group: `files->open(...)` is `zdos->files->open(...)`.

## Console and keyboard

- `print(str)` (C: `console->print(str, len)`): print text; `\n` starts a new line.
- `printf(fmt, args)` (Zig only, Zig's `{d}` / `{s}` format, up to 256 bytes): formatted print. ZDOS has no formatting function: C programs use the standard `printf` of the [SDK](../sdk/README.md)'s C library, which prints through `print`.
- `readKey()` -> `Key` (C: `console->read_key()` -> `zdos_key`): wait for a key press.
- `pollKey()` -> `?Key` (C: `console->poll_key(&key)`): a key press if one is waiting, else return at once.
- `setCtrlC(as_key)` (C: `programs->set_ctrl_c(as_key)`): `true` makes Ctrl+C an ordinary key for this program; `false`, the default, lets it end the program.
- `editLine(row)` (C: `console->edit_line(row)`): a line editor's line starts at screen row `row` (null / -1: done). Other tasks' output then goes there and `readKey` gives `Scan.redraw`: print the prompt and the line again. On a terminal resized with `termResizeAt`, `readKey` gives `Scan.resized`: the terminal rewrapped the line, the cursor is where it put it.

**Ctrl+C** ends a program (exit code 255) at its next `print`, `read_key`, `poll_key`, `read_input` or `sleep`, or while it waits in `poll`. After `setCtrlC(true)` `read_key` returns it as character 3, until the program ends (C: `signal(SIGINT, ...)`).

A key press has a **character** (`char`; Enter `'\r'`, Backspace `0x08`, Tab `'\t'`) or, for keys without one, a **scan code** (`scan`): Up `0x01`, Down `0x02`, Right `0x03`, Left `0x04`, Home `0x05`, End `0x06`, Insert `0x07`, Delete `0x08`, Page Up `0x09`, Page Down `0x0A`, F1–F10 `0x0B`–`0x14`, F11 `0x15`, F12 `0x16`, Esc `0x17`.

**Ctrl with a letter** gives the control character, as in DOS: Ctrl+A is 1, Ctrl+C 3 … Ctrl+Z 26, with the Ctrl bit set; Ctrl+S is `char == 0x13`. With Alt held too (AltGr) the character stays as typed.

**Modifier bits** (`mods`; `zdos.Mod.*` in Zig, `ZDOS_MOD_*` in C):

- Shift: `left_shift` `0x0001`, `right_shift` `0x0002`.
- Ctrl: `left_ctrl` `0x0004`, `right_ctrl` `0x0008`.
- Alt: `left_alt` `0x0010`, `right_alt` `0x0020` (AltGr on many keyboards).
- Windows / Cmd: `left_logo` `0x0040`, `right_logo` `0x0080`.
- Menu: `menu` `0x0100`.
- Locks, while on: `caps_lock` `0x1000`, `num_lock` `0x2000`, `scroll_lock` `0x4000`.

`shift`, `ctrl`, `alt` and `logo` combine left and right; in Zig `k.ctrl()`, `k.alt()`, `k.shift()`, `k.logo()` test them:

```zig
const k = zdos.readKey();
if (k.ctrl() and k.char == 's') save();
if (k.alt() and k.scan == zdos.Scan.f10) quit();
```

On UEFI the firmware decides what is reported:

- [x] Ctrl, Alt, Windows / Cmd and Menu with every key; Shift with keys without a character. With letters and symbols Shift is already in the character (`'A'`, `'!'`) and its bit isn't set.
- [ ] Modifier keys pressed on their own.
- [ ] Key releases.

On the BIOS and metal editions `keyEvent` sees all of them. `DEMO`, menu item "Keyboard", shows every key with its modifiers.

## Memory

- `alloc(size)` (C: `memory->alloc(size)`): a 16-byte aligned block; null if out of memory.
- `free(ptr)` (C: `memory->free(ptr)`): free a block; null is ignored.
- `allocator` (Zig only): a `std.mem.Allocator` on the above, alignment up to 16.

Blocks still allocated when the program ends are freed by zdos.

## Files

- `open(path, mode)` -> `Error!File` (C: `files->open(path, len, mode)` -> handle or -1): open a file. Modes: **read** (an existing file), **write** (create, or empty an existing file), **update** (create if missing, keep the contents, read and write; seek to the end to append). A file can be open several times, also by several programs; on ZFS not while one of them writes (`AccessDenied`).
- `file.read(buf)` -> `Error!usize` (C: `files->read(h, buf, len)`): the bytes read, 0 at the end.
- `file.write(data)` -> `Error!usize` (C: `files->write(h, buf, len)`): the bytes written, fewer when the disk fills up. `file.writeAll(data)` writes everything or fails.
- `file.seek(pos)` (C: `files->seek(h, pos)`): set the position; `seek_end` / `ZDOS_SEEK_END` is the end.
- `file.size()` -> `Error!u64` (C: `files->size(h)`): the size in bytes.
- `file.setSize(n)` (C: `files->set_size(h, n)`): set the length like `ftruncate`: shorter cuts, longer adds zeros (written, FAT has no holes). The position stays. Needs a file open for writing (`AccessDenied`); at most 4 GB (`DiskFull`).
- `file.commit()` (C: `files->commit(h)`): write the size and date to the disk now, as closing does, and empty the drive's write cache, so the data survives a reset while the file stays open (`fsync`); an ext2 or Minix volume is marked clean too. Files only (`InvalidHandle` for pipes and folders).
- `file.close()` (C: `files->close(h)`): close; also for directories. Closing a written file writes its size and date; `file.closeChecked()` / `last_error` say whether that worked.
- `delete(path)` (C: `files->delete_file(path, len)`): delete a file (a folder: `IsADirectory`, see `deleteTree`). A file still open loses its name; programs that have it open can use it until they close it. Win32 programs follow Windows: `DeleteFile` and `MoveFile` fail with `ERROR_SHARING_VIOLATION` while a Win32 program has the file open without `FILE_SHARE_DELETE` (`files->guard`, `files->guarded`).
- `files->changes()` -> pointer to a counter (C and the API table; null from an older ZDOS): grows with every change to a file or folder on any drive (made, written, resized, deleted, renamed, attributes, times, mode, owner). Wait on it with `futex_wait` while it holds the value read, then look again. `KERNEL.ZDL`'s folder watches and change notifications use it.

Paths work as in the shell, with `/` or `\`, also as `/E:/DOCS/X.TXT`: up to 1024 bytes of UTF-8, names up to 255 characters. Up to 256 files, directories, and sockets can be open at once.

**COM ports** (x86 BIOS and metal): `open("COM1")` ... `"COM9"` (also `/dev/ttyS0` ...) opens the port, one program's at a time (`AccessDenied` for a second open). COM1 to COM4 are the PC's 16550s. COM1 is free only with `SERIAL=off`, otherwise the serial console keeps it ([CONFIG.md](CONFIG.md)). Reads and writes go through 4 KiB buffers, moved by the port's interrupt.

On metal, USB serial adapters take the lowest COM numbers no 16550 has (COM3 on most PCs, COM1 on ARM64 and RISC-V) and get the same number when plugged in again ([DRIVERS.md](DRIVERS.md#usb-serial)). `/dev/ttyUSB0` and `/dev/ttyACM0` are the first adapter. A write to an adapter returns once its bytes are sent; a read on one that was pulled out returns what came before.
- `file.serial()` -> `Error!SerialConfig` (C: `files->serial(h, ZDOS_SERIAL_GET, &cfg)`): the speed (50 to 115200 baud, to 3000000 on adapters), data bits, parity, stop bits, the lines (DTR, RTS out; CTS, DSR, RI, DCD in), the bytes waiting either way.
- `file.setSerial(cfg)` (C: `ZDOS_SERIAL_SET`): sets them, with when a read returns: once `len` bytes came, after `read_total_ms` (0: what is there now), `read_interval_ms` after a byte without another, or with `read_any` as soon as one is there.
- `file.serialOp(op)` (C: `ZDOS_SERIAL_PURGE_RX`, `PURGE_TX`, `BREAK_ON`, `BREAK_OFF`): drops what is buffered, or holds a break on the line.

The C library maps `termios` onto them (`cfsetospeed`, `CSIZE`, `PARENB`, `CSTOPB`, `VMIN`, `VTIME`, `tcflush`, `tcdrain`, `tcsendbreak`, `TIOCMGET` ...), `KERNEL.ZDL` Windows' comm calls (`SetCommState`, `SetCommTimeouts`, `PurgeComm`, `WaitCommEvent` ...). No hardware or XON/XOFF handshake.

## Directories and drives

- `openDir(path)` -> `Error!Dir` (C: `files->open_dir(path, len)` -> handle or -1): open a directory for listing; `""` is the current one.
- `dir.next(&entry)` -> `Error!bool` (C: `files->read_dir(h, &entry)`): the next entry, false at the end. In C, false with `last_error() == ZDOS_ERROR_NONE` is the end, anything else a read error.
- `getCwd(buf)` (C: `files->get_cwd(buf, len)`): the current location, e.g. `D:\DOCS`.
- `setCwd(path)` (C: `files->set_cwd(path, len)`): change directory like `CD`, with a drive (`E:`, `E:\X`) also the drive. Stays after the program ends.
- `getDrives(&buf)` (C: `drives->letters(buf, len)`): the drive letters, e.g. `CDE`.
- `driveInfo(letter)` -> `Error!DriveInfo` (C: `drives->info`): label, size, free space, `block_size`, serial, `file_system` (`zdos.fileSystemName` names it), whether it is the boot volume, an ESP, hidden, a floppy, `ready`, or `unreadable` (no driver reads it).
- `makeDir(path)` (C: `files->make_dir(path, len)`): create a directory; fails if the name exists.
- `stat(path)` -> `Error!DirEntry` (C: `files->stat(path, len, &entry)`): name (on-disk spelling), `is_dir`, `attrs`, size and dates of a file or directory.
- `fullPath(path, buf)` (C: `files->full_path(path, len, buf, buf_len)`): the full form of a path, with existing names in their on-disk spelling (`docs\..\notes\report.txt` -> `C:\NOTES\Report.txt`). The folders must exist, the last part needn't. Buffer too small: `InvalidArgument` (C: 0).
- `setAttributes(path, attrs)` (C: `files->set_attributes(path, len, attrs)`): set all four attribute bits of a file or directory, like `ATTRIB` (read them with `stat` first to change one). The root has none. A read-only file can't be written or deleted.
- `permissions(path)` -> `Error!Permissions` (C: `files->permissions(path, len, &p)`): `mode` (type and permission bits, as `st_mode`), `uid`, `gid`, and `unix`: false where the file system has none (FAT), then made up from the read-only attribute with owner 0.
- `statEx(path)`, `file.statEx()`, `dir.nextEx(&info, name_buf)` (C: `files->stat_ex`, `fstat_ex`, `read_dir_ex`): `stat`'s information plus mode, owner, inode, links, blocks and the last status change; `valid` says which the file system has. In C set `size = sizeof(zdos_stat_ex)` first.
- `setMode(path, mode)` (C: `files->set_mode(path, len, mode)`, `chmod`): the permission bits, 0o7777 at most. Without Unix permissions only the write bits count: none makes it read only.
- `setOwner(path, uid, gid)` (C: `files->set_owner(path, len, uid, gid)`, `chown`): null (C: `ZDOS_KEEP_ID`) leaves one as it is; root only (`AccessDenied`), `NotSupported` without Unix permissions.

Programs see only drives with a letter: EFI System Partitions and hidden partitions appear after `DISKLET`. `getDrives` plus `driveInfo` gives the `DRIVES` list without the `--` lines (`sys.driveAt` has those too).

A directory entry has `name`, `is_dir`, `attrs` (`zdos.Attr.read_only`, `.hidden`, `.system`, `.archive`), `size` and the dates `modified`, `created`, `accessed` (year 0: unknown). Hidden and system entries are listed too.

## Copying, moving and deleting folders

- `deleteTree(path)` (C: `files->delete_tree(path, len)`): delete a file, or a folder with everything in it. The root is refused. A drive's current directory inside it moves to the parent.
- `copy(from, to)` (C: `files->copy`): a file, or a folder with everything in it, to exactly `to` (which must not exist), also to another drive. Modification dates and, between Unix file systems, permission bits are kept; `zdos.copyMode(from, to)` does the same for a program's own copy.
- `move(from, to)` (C: `files->move(from, from_len, to, to_len)`): rename or move a file or directory, also to another drive (there: copy, then delete). `to` must not exist, except when only the capitalization changes (`Readme.txt` -> `README.TXT`).

They ask and print nothing: conflicts are left to the program (check with `stat`, ask, then delete or skip). When they fail part way, what was done stays done, and the error is the first failure's.

## Time

- `millis()` (C: `time->millis()`): milliseconds since ZDOS started.
- `nanos()` (C: `time->nanos()`): monotonic nanoseconds since ZDOS started, from the CPU's counter; `clockResolution()` its step.
- `sleep(ms)` (C: `time->sleep(ms)`): wait.
- `getTime()` (C: `time->get(&t)`): year, month, day, hour, minute, second.

## Screen

- `clearScreen()` (C: `console->clear_screen()`): clear; the cursor goes to the top left.
- `setCursor(col, row)` (C: `console->set_cursor(col, row)`): move the cursor (0-based).
- `getCursor()` -> `Pos` (C: `console->get_cursor()` -> `zdos_pos`): where the cursor is.
- `screenSize()` -> `Pos` (C: `console->screen_size()` -> `zdos_pos`): columns and rows.
- `setColor(fg, bg)` (C: `console->set_color(fg, bg)`): colors for what is printed next.
- `showCursor(visible)` (C: `console->show_cursor(visible)`): show or hide the cursor.

The 16 DOS colors: `zdos.Color.black` … `.white` (C: `ZDOS_BLACK` … `ZDOS_WHITE`); backgrounds only the first 8. When a program ends, the command interpreter resets the colors and shows the cursor.

Printed text can set colors with ANSI sequences, and with `TERM=vt100` move the cursor and erase ([COMMAND.md](COMMAND.md#ansi-colors)); sequences stay as they are in files and pipes.

## Running other programs

`exec(path, args)` -> `Error!u8` (C: `programs->exec(path, len, args, args_len)` -> exit code or -1) runs a program and waits for it.

The path works as in the shell (`.APP` added, `PATH` searched without a folder). The result is the exit code, or why it couldn't start: `NotFound`, `NotSupported` (not a ZDOS program, or a batch file: use `runCommand`), `InvalidArgument`, `OutOfMemory`. Programs nest up to 10 levels deep.

## Standard input, redirection and variables

A program in a pipe (`TYPE NOTES.TXT | MYPROG`, `MYPROG < NOTES.TXT`) can read its input; with its output redirected (`MYPROG > OUT.TXT`, `MYPROG | MORE`) everything it prints goes there.

- `readInput(buf)` -> bytes (C: `console->read_input(buf, len)`): read the standard input, 0 at the end; always 0 when the input isn't redirected (read the keyboard then).
- `inputRedirected()` (C: `console->input_redirected()`): whether there is such input.
- `outputRedirected()` (C: `console->output_redirected()`): whether `print` goes to a file or the next command. The screen functions then do nothing, so a program can skip drawing.
- `getVar(name, buf)` -> `?value` (C: `programs->get_var(name, name_len, buf, len)`): a variable (`SET`, `PATH`, `COMSPEC`) as seen where the program was started: a batch file's own, then its caller's, then the global ones. Returns the length (`-1` / `null` if not set). `ERRORLEVEL` isn't one, as in DOS.
- `varAt(index, buf)` -> `?"NAME=value"` (C: `programs->var_at(index, buf, len)`): the variables one at a time, as `SET` lists them; `-1` / `null` past the last.

A filter, as `DEMO UPPER` does it:

```zig
var buf: [1024]u8 = undefined;
while (true) {
    const n = zdos.readInput(&buf);
    if (n == 0) break;
    for (buf[0..n]) |*c| c.* = std.ascii.toUpper(c.*);
    zdos.print(buf[0..n]);
}
```

The commands of a pipe run one after another, so the input is complete when the program starts. The keyboard still works meanwhile.

## Program arguments and exit code

- The text after the program name comes as UTF-8: `main(args)` in Zig, `start->args` / `start->args_len` in C; at most 4096 bytes (longer text from `exec` is cut).
- Zig programs get it as typed and split it themselves. Remove every `"` from a name, since Tab completion quotes parts of paths (`"My Folder"\Sub`). C programs get `argv` with the quotes removed.
- The value returned from `main` / `zdos_entry` is the exit code; 0 means success.

## System, variables and ending the program

- `systemInfo()` -> `SystemInfo` (C: `programs->system_info(&info)`): ZDOS's version (4 bytes, as `VER` shows it), total and free memory, the largest free block, the CPU's name and speed in MHz (0 if unknown), as `MEM` shows them.
- `programPath(buf)` (C: `programs->program_path(buf, len)`): the program's own file, `C:\APPS\DEMO.APP`; `""` / 0 if the buffer is too small.
- `setFileTime(path, time)`, `file.setTime(time)` (C: `files->set_time`, `fset_time`): a file's or folder's modification time. Closing a written file stamps the current time, so set it afterwards or through the open file.
- `setVar(name, value)` (C: `programs->set_var`): in the batch file the program runs from, else globally; global variables only for admins (`AccessDenied`). An empty value removes it. Names up to 32 characters, values up to 512 bytes.
- `runCommand(line)` -> `Error!u8` (C: `programs->run_command(line, len)` -> ERRORLEVEL or -1): run a line as typed at the prompt, with built-in commands, batch files, pipes, `IF`, `FOR`, `%NAME%`. ZDOS starts `COMSPEC` (normally `C:\APPS\COMMAND.APP`; `SHELL` is the same in POSIX form) as `COMMAND -c line`; its output goes where the program's does.
- `exit(code)` (C: `programs->exit(code)`): end the program at once, from anywhere, as when `main` returns.
- `getIds()`, `setIds(ids)` (C: `programs->get_ids`, `set_ids`): `real`, `uid`, `saved`, `gid` and up to 16 `groups`, inherited from the starter. Root may set anything, others only switch among their real, effective and saved user; `keep_id` / `keep_groups` leave a value.
- `randomBytes(buf)` (C: `system->random(buf, len)`, `getentropy`): random bytes for salts and keys. ZDOS mixes the random generators of firmware and CPU, the moments of interrupts, and a seed kept in `\SYSTEM\RANDOM.BIN` from one start to the next.
- `cpuFeatures()` (C: `system->cpu_features()`): what a program may use beyond the CPU it is built for: `CpuFeature.riscv_v` (`ZDOS_CPU_RISCV_V`), vector registers.

`runCommand` returns ERRORLEVEL: a program's exit code, a batch file's `EXIT n`, 0 after most built-in commands (they print their errors). What the line changes stays: `CD` and `D:` change the program's directory and drive, `SET` sets variables as `setVar` does, `SHUTDOWN` turns the computer off.

## System functions (system.zig)

For command interpreters and system tools. Zig programs import `apps/zdos/system.zig` next to `zdos.zig`; in C they are in the groups `system`, `disks`, `drives` and `keyb`.

- `redirect(.input / .output, handle)` (C: `system->redirect(stream, handle)`): the standard input or output to an open file or pipe, for the program and those it starts; `sys.inherited`, `sys.console`, `sys.nul`. Undone when the program ends.
- `createPipe()` -> `Error!File` (C: `system->create_pipe()` -> handle or -1): a pipe in memory, written like a file, then read from its start. `a | b` runs `a` into a pipe, then `b` from it. Closing frees it; `OutOfMemory` if output had to be dropped.
- `catchCtrlC(on)` (C: `system->catch_ctrl_c(on)`): Ctrl+C neither ends the program nor is a key; ZDOS shows `^C` and remembers it. Programs started meanwhile end on Ctrl+C as usual. `read_key` still returns it when it is the key waited for.
- `ctrlCPressed(clear)` (C: `system->ctrl_c_pressed(clear)`): whether Ctrl+C was pressed (while caught, or ending a program this one started); `clear` forgets it.
- `pushVars()`, `popVars()` (C: `system->push_vars()`, `pop_vars()`): variable scopes, as batch files have: `setVar` sets in the top one, `getVar` looks there first. A program drops only scopes it pushed; at most 16.
- `termCreate(cols, rows)` -> `Error!File` (C: `system->term_create`): a remote console, as SSHD's sessions: reading gives what its tasks print as VT100, writing types keys; tasks started with `SpawnOptions.term` live there. Closing it sends them SIGHUP; `termResize` sends SIGWINCH; `termResizeAt(cols, rows, col, row)` (C: `system->term_resize_at`) too, from a terminal that rewrapped its lines, with its cursor's new place (a line editor gets `Scan.resized`).
- `driveAt(index)` -> `?DriveInfo` (C: `drives->at(index, &info)`): every drive, also those without a letter (letter 0), as `DRIVES` shows them.
- `assignLetters()` (C: `drives->assign_letters()`): give the drives without a letter one, until restart (`DISKLET`); returns how many. Root only (0 and `AccessDenied`).
- `eject(letter)` (C: `drives->eject`): writes the drive's disk out and lets it go (metal USB disks); `AccessDenied` for the boot disk or with a file open for writing.
- `updateNetworkDrives()` (C: `drives->update_network()`): the network drives as `\CONF` has them now; new ones appear, removed ones go, and files open on those fail. Admins only.
- `setLabel(letter, label)` (C: `drives->set_label(letter, label, len)`): set a drive's label like `LABEL`; `""` removes it. DOS's rules apply (11 characters, none of `* ? . , ; : / \ | + = < > [ ] "`, stored in capitals; `InvalidName`). UEFI firmware drops spaces. Root only.
- `setTime(time)` (C: `time->set(&time)`): set the local date and time; admins only (`AccessDenied`), `InvalidArgument` for an invalid one, `NotSupported` if the clock refuses (the BIOS clock: 1980–2079 without ACPI's century register).
- `shutdown()`, `restart()` (C: `system->shutdown()`, `system->restart()`): turn the computer off; restart it (CHKDSK does after a repair). Admins only: they don't return, so for anyone else the program ends with exit code 1 and a message on the error output.
- `bootFile(buf)` (C: `system->boot_file(buf, len)`): the file ZDOS was started from, on the boot drive (`\EFI\BOOT\BOOTX64.EFI`, BIOS `\ZIGDOS.SYS`); null / 0 if the firmware didn't say. `addBootEntry(letter, path)` (C: `system->add_boot_entry(letter, path, len)`): a UEFI boot entry for that file, first in the boot order (BIOS: `NotSupported`).
- `diskCount()` -> `u32` (C: `disks->count()`): whole disks and floppy drives. Partitions aren't listed: a tool reads them from the sectors.
- `diskInfo(index)` -> `?DiskInfo` (C: `disks->info(index, &info)`): sectors (0 without a disk), sector size, removable and read-only.
- `readSectors(index, lba, buf)` (C: `disks->read(index, lba, count, buf)`): read whole sectors from the disk's start; `device_error` past the end or on a read error.
- `writeSectors(index, lba, data)` (C: `disks->write(index, lba, count, data)`): write whole sectors; `write_protected` on a protected disk. Nothing stops a program from writing the disk ZDOS started from: it has to ask first.
- Raw sectors pass by every file's permissions, so `disks->read` and `write` are root only (`AccessDenied`).
- `diskChanged(index)` (C: `disks->changed(index)`): after raw writes, the disk's volumes are read again, so the drives don't use what was there before.
- `driveLocation`, `driveSectors`, `driveRead`, `driveWrite`, `driveChanged` (C: `drives->location`, `sectors`, `read`, `write`, `changed`): a drive's volume by sector, counted from its start, for the disk tools (root only).
- `syncDrive(letter)`, `syncDisk(index)` (C: `drives->sync`, `disks->sync`): write out what ZDOS still holds for it in memory, before a tool reads or writes its sectors itself (CHKDSK, CHKMFS, CHKEXT2, FORMAT).
- Keyboard layouts (C: group `keyb`): `keybCount()`, `keybName(index, buf)` (two letters), `keybActive()`, `keybSetActive(index)` (it must be loaded), `keybLoaded(buf)` (`EN,ES,FR` in switching order), `keybSetLoaded(list)`, as `KEYB` uses them.
- Gamepads (C: group `keyb`): `gamepad(index)` gives the index-th pad plugged in as it is now: axes, buttons, hat, which ones it has, USB IDs, and name; null past the last; metal editions only. Xbox pads: left stick X and Y, triggers Z and RZ, right stick RX and RY.

`zdos.zig` also gives the raw groups (`zdos.table()`, e.g. `zdos.table().gfx.begin`), `zdos.check(ok)` and `zdos.lastError()`, which `system.zig` and `gfx.zig` build on.

## Tasks (system.zig)

Programs running at the same time, as tasks (group `tasks`), on every edition; a task's number is its POSIX process ID, the first is 1. Scheduling, preemption, timers and locking: [REALTIME.md](REALTIME.md#how-it-works). Only task 1 reads the keyboard; a started task has no standard input, the screen as output, and the global variables.

- `taskSpawn(path, args)` -> `Error!u32` (C: `tasks->spawn`): a program, found as `exec` finds it, as a new task at the caller's priority.
- `taskSpawnWith(path, args, options)` (C: `spawn_ex`): with standard streams (`SpawnOptions`), a priority and a remote console (`term`).
- `taskSpawnEnv(path, args, options, env)` (C: `spawn_env`): with variables of its own, `NAME=value` entries each ended by a 0 byte (up to 48, values up to 512 bytes). `sys.spawnEnvWorks()` tells whether this ZDOS has it.
- `taskWait(id)` -> `Error!u8`, `taskEnded(id)` -> `?u8`, `taskWaitAny(hang)` -> `Error!?TaskEnd` (C: `wait`, `ended`, `wait_any`, `wait_end`): the exit code of a task this one started. Ended tasks are freed at once; the last 64 exit codes are kept for their starters, none with `SA_NOCLDWAIT`.
- `taskId()`, `taskYield()`, `taskSetPriority(id, p)`, `taskPriority(id)`; `taskSetPolicy`, `taskSetDeadline`, `taskSetAffinity` (C: `set_policy`, `set_deadline`, `cores->set_affinity`): others' tasks only as root.
- `cpuTimes()`, `taskList()`, `taskInfo(index)` (C: `times`, `list_all`, `info`): the CPU load and the task list, for TOP and PS. `list_all` fills a buffer with every task in one pass and returns how many there are; a buffer too small gets the first ones, and the caller retries with room for that many.
- `Mutex.create()`, `lock()`, `tryLock()`, `unlock()`, `destroy()` (C: `tasks->mutex_create()` …): with priority inheritance; a program's mutexes go when it ends.

**Threads** (group `threads`): `threadCreate(entry, arg, stack_size, priority)` runs a function of the program as a task of its own; `threadJoin`, `threadDetach`, `threadExit`; `set_local` / `local` keep a value per thread. `Cond` and `Semaphore`, both with an optional timeout. Futexes (C: `threads->futex_wait`, `futex_wake`, `futex_requeue`; Zig `sys.futexWait`, `sys.futexWake`) as Linux's `FUTEX_WAIT_BITSET`, `WAKE_BITSET`, `CMP_REQUEUE`; `futex_wait` returns its error code (and sets the thread's `last_error`). The C library's pthreads and `syscall(SYS_futex)` are built on them. `exit` in a thread ends the program. `threads->set_windows_block(teb)`: the calling thread's Windows thread block for `KERNEL.ZDL` (x86's FS base, x86-64's GS base; 0 none; false on ARM64, RISC-V, and UEFI); new threads and programs start without one.

**POSIX paths**: exactly `/dev/null`, `/dev/tty`, `/dev/stdin`, `/dev/stdout`, `/dev/stderr` are devices; `/tmp` is the `TEMP` folder. `/dev/latmode`, a ZDOS device, reads and sets how idle cores wait ([REALTIME.md](REALTIME.md#idle-modes)); `ls /dev` lists nothing, as `/dev` is no folder. Other paths starting with `/` are on the current drive, and `/C:/DOCS` is `C:\DOCS`.

**Error output**: the third standard stream, `printError` / `eprintf` (C: `console->print_error`, `stderr`), the screen unless redirected (`system->redirect(2, handle)`).

**Current directories**: each program has its own current drive and directories, from the program that started it; threads share their program's.

**CPU faults** (metal and BIOS): a fault in a program's code gives it the signal (SIGSEGV, SIGILL, SIGFPE, SIGBUS, SIGTRAP); without a handler it ends with 128 + the signal and a line on the error output. On metal address 0 and a guard page below every stack are unmapped. A fault in ZDOS's own code shows the crash screen and halts: a file system may be half updated.

**Locks** (group `files`): `lock(handle, offset, length, flags, timeout_ms)` / `unlock(handle, offset, length)`, byte ranges as Windows' `LockFileEx`: shared or `exclusive`, the handle's own (and its `dup` copies'), gone when they close; `length` 0 runs to the end, however far the file grows. Another handle's lock in the way: a wait up to `timeout_ms` (0: `WouldBlock` at once). Advisory: reads and writes don't look at them. C's `flock` is built on them.

**Pipes, dup, poll** (group `files`): `pipe()` gives two ends between tasks (64 KiB; `BrokenPipe` and SIGPIPE with no reader); `dup`, `poll`; `queue_create` / `queue_events`, event queues as epoll, over sockets, pipe ends and `threads->counter_create`'s counters (eventfd); `queue_watch` adds watches that aren't handles: a futex word (ready while it doesn't hold a value, told by `futex_wake`) and a task (ready once it has ended), so one wait covers them all (KERNEL.ZDL's `WaitForMultipleObjects` with processes, WS2.ZDL's event sockets). Nothing is inherited: `share(handle)` keeps a file, pipe or socket for a token, which `claim(token)` in another program turns into a handle there, once (C: `zdos_fd_share`, `zdos_fd_claim` in `unistd.h`); tokens not claimed go when the sharer ends.

**Local sockets** (group `files`, C's `AF_UNIX` streams): `local_socket`, `local_bind`, `local_listen`, `local_accept`, `local_connect`, `local_pair` (socketpair), `local_shutdown`, `local_name`, `local_nonblocking`, `local_send` / `local_recv` (`SocketFlags`). Names live in a kernel table, not in files (the C library also leaves an empty file at a bound path, for `chmod`, `stat` and `unlink`); a name is free again when its listener closes. A connection is two pipes, one each way: its handle reads, writes, polls, watches in event queues, dups, and goes to another program with `share` as a pipe end does.

**Signals** (group `signals`, POSIX numbers): `signalSend(task, sig)`, to tasks of the same user, any as root; `set_handler`, `mask`, `pending`, `alarm(ms)`, `wait(mask)`. Without a handler SIGCHLD, SIGURG, SIGWINCH and SIGCONT are ignored, SIGSTOP / SIGTSTP stop the task until SIGCONT, the rest end the program with 128 + the signal. A signal ends waits with `Interrupted`. A fault handler (`set_fault_handler`, metal editions) gets the registers of a CPU fault in program code (`FaultContext` in `abi.zig`) on a stack of its own for each thread (`set_fault_stack`), and may change them to resume elsewhere. Signals in `set_context_signals` reach it the same way, with the registers where the thread is next preempted in its code, within 10 ms. `set_timer(sig | timer_cpu, ...)` is a second timer per task, of its CPU time (`ITIMER_PROF`), in core ticks.

## Services (system.zig)

`SERVICES.CFG`'s programs (group `services`), run by ZDOS as root, apart from any session: started at boot when their line says `true`, or later by `serviceStart(name)` (C: `services->start`), stopped by `serviceStop(name)` (TERM to its task). Both are for admins (`AccessDenied`); a service running already, or not running, is no error; one not in `SERVICES.CFG` is `NotFound`. `serviceInfo(index)` (C: `services->info`) gives the index-th line's name, whether it starts at boot, and its task while it runs; null past the last. Settings' Services page uses them.

## Other CPU cores (system.zig)

Jobs on the other cores (group `cores`), sharing the program's memory. A job must not call ZDOS, not even to allocate or print; a program that ends waits for its jobs. Example: `apps/demo.zig` (`DEMO cores`).

- `coreCount()` (C: `cores->count()`): core 0 included; the network's own core too, but it refuses jobs (`AccessDenied`).
- `coreStart(n, job, arg)` (C: `cores->start`): `job(arg)` on core `n` (1 to count − 1); `AccessDenied` while it still runs one.
- `coreBusy(n)`, `coreWait(n)` (C: `cores->busy`, `wait`).

## Libraries (.ZDL)

`NAME.ZDL`, looked for in the program's folder, then in `\LIBS` on the boot drive (never the current folder). The program format with an export table instead of an entry point (`sdk/linkers/lib-*.ld`): `slots`, then function pointers, which only grow at the end.

- `loadLibrary(name)` -> `Error!*const anyopaque` (C: `programs->load_library`): the export table; `zdos.library(T, name)` gives it as the extern struct `T`, slots an older library lacks failing with `NotSupported`.
- C: `programs->load_library_at(path, len)`: the library at a path, any name; found again by its path alone (`dlopen`).
- **Shared** (`export const zdos_library_shared`): one copy for every program, so no changing global state; callers pass their memory. **Per program** (default): a copy each, for libraries with globals. A program may hold any number of either kind, as memory allows.
- `zdos_library_init(start)`, if exported, runs once per load.
- **Import stubs** let C programs call a library's functions by name: `sdk/bin/zdos-stubs`. Making a library, in C or Zig: [ZDL.md](ZDL.md).
- A C library has its own copy of the C library: its `FILE` streams and `atexit` are its own; `malloc` / `free` are the program's. Per program, descriptors, threads and `errno` are the program's too; a shared one opens files through ZDOS's handles, not `FILE` streams ([ZDL.md](ZDL.md)).

## Drivers (.SYS)

`\SYSTEM\DRIVERS\*.SYS`, loaded at startup for the devices their `zdos_driver_ids` name (on UEFI only for those the firmware leaves alone). `zdos_driver_init(api, device)` gets the driver interface (`src/kernel/drv.zig`): logging, time, DMA pages, register mapping, PCI configuration, device tree properties, firmware files, registering a network card, a sound card (to play, record, or both), a file system, or a drive without a disk, TCP for such drives, settings in `\CONF`, and interrupts: `attach_interrupt` (MSI-X or MSI on metal, the wired line on BIOS, shared) and, for network cards, `net_interrupts`, which lets ZDOS connect the card's interrupts where the network runs. Writing one: [SYS.md](SYS.md).

## Graphics, game keys and mouse (gfx.zig)

A picture over the whole screen in 256 colors or true color, key presses and releases, and the mouse: `apps/zdos/gfx.zig`, group `gfx`. C programs may also use SDL 2, the partial SDL 1.2 ([ports](../ports/README.md)) or `zdos_media.h` ([sdk/README.md](../sdk/README.md#display-input-and-sound-zdos_mediah)).

Each program in graphics has a tab: its own screen, mode, palette and last picture (up to 8). Alt+Tab or Win+Tab brings the next to the front, the text console first; only the front tab is shown and gets input, the others run on.

- `visible()` (C: `gfx->visible()`): whether this program's tab is in front; a game may pause while it isn't.
- `setTitle(name)` (C: `gfx->set_title(name, len)`): the tab's name (SDL's window title); its program's name until set.
- `textInput(buf)` (C: `gfx->text_input`): the characters typed since the last call, UTF-8 with the layout applied (SDL's text input).

- `begin(width, height)` (C: `gfx->begin`): graphics for a `width` x `height` picture, scaled up by a whole number and centered; BIOS: VGA mode 13h up to 320×200, a larger picture the smallest 256-color VESA mode it fits (without VESA mode 12h, 16 colors, up to 640×480). The palette starts black.
- `beginDosAspect(width, height)` (C: `gfx->begin_dos_aspect`): the same, shown 4:3 as a DOS screen showed 320×200 (UEFI; on BIOS the monitor does it).
- `palette(first, colors)` with `[N][3]u8` (C: `gfx->palette(first, count, rgb)`): set colors from `first` on, red, green, blue 0-255; takes effect at the next `draw` at the latest.
- `draw(pixels)` (C: `gfx->draw(pixels)`): show a picture, `width * height` palette indexes, row after row from the top left.
- `end()` (C: `gfx->end()`): back to the text screen as it was. ZDOS does it too when the program ends.
- `screen()` -> `Error!ScreenInfo` (C: `gfx->screen`): the screen's `width`, `height` and `true_color`; a picture that size is shown 1:1, one half as wide and high doubled. BIOS: the largest true-color VESA mode up to 1024×768 (without VESA 320×200, not true color).
- `beginRgb(width, height)`, `drawRgb(pixels)` (C: `begin_rgb`, `draw_rgb`): a true-color picture of `0x00RRGGBB` pixels; on BIOS in the smallest true-color VESA mode it fits (`NotSupported` without VESA).
- `drawRgbRect(pixels, x, y, w, h)` (C: `gfx->draw_rgb_rect`): as `drawRgb`, but only that rectangle of the picture goes to the screen (cut to the picture): double buffering with dirty rectangles.
- `waitInput(ms)` -> `Error!bool` (C: `gfx->wait_input(ms)`): waits until key events, typed characters or the mouse may wait for this program, at most `ms` (`wait_forever`, C `ZDOS_WAIT_FOREVER`: no limit); false when the time ran out. Unread input wakes it again at once. Where the platform can't tell (UEFI, BIOS), it returns after about 10 ms.
- `modes(buf)` (C: `gfx->modes(sizes, max)`): the screen modes the GPU driver or the firmware offers (`ScreenSize`: width, height), smallest first, as many as fit; C returns how many there are. BIOS: 320 x 200, 640 x 480, and the VESA modes. `SCREEN` lists them.
- `setMode(width, height)` (C: `gfx->set_mode`): switches to one of them at once with a GPU driver that can, else `NotSupported`. `canSetMode()` (C: 0 x 0) only asks. The server gets `screen_changed`.
- `keyEvent()` -> `Error!?KeyEvent` (C: `gfx->key_event`): the next key going down or up: its set 1 scan code (E0 keys as `0xE000 | code`, the same on every layout), `pressed`, `repeat`, `mods`. Keys read this way no longer reach `readKey`.
- `mouse()` -> `Error!Mouse` (C: `gfx->mouse`): the movement since the last call (`dx`, `dy`), `wheel` and `buttons`; `NotSupported` without a mouse.
- `arrow`, `drawArrow(...)`, `small_arrow`, `drawSmallArrow(...)` (Zig): the arrow cursors from `icons/`, drawn into a picture; `handOf(size)`, `ibeamOf(size)` the hand (links) and the I-beam (text) as rows with their point; ZDOS draws no pointer itself.

```zig
const gfx = @import("zdos/gfx.zig");

try gfx.begin(320, 200);
defer gfx.end();
gfx.palette(0, &colors); // colors: [256][3]u8
gfx.draw(&picture);      // picture: [320 * 200]u8
```

|                        | BIOS               | UEFI                    |
| ---------------------- | ------------------ | ----------------------- |
| Screen                 | VESA, VGA 13h (12h without VESA) | firmware's (GOP, `Blt`) |
| Picture too large      | `NotSupported`     | `NotSupported`          |
| Text printed meanwhile | shown afterwards   | lost                    |
| `keyEvent`             | yes                | `NotSupported`          |
| `mouse`                | PS/2, USB via BIOS | firmware USB, 2 buttons |

### The window server (display.zig)

Group `display`, for the window server (ZWIN): one root program claims it until it ends. Graphics programs' tabs become its spaces.

- `claim()`: this program becomes the window server (`AccessDenied` if not root, `AlreadyExists` if another is). From then on Alt+Tab and Win+Tab bring its tab to the front and send it `switch_key`, or reach it as key events while its tab is in front; Ctrl+Alt+F12 shows the text console; a tab closing in front gives the screen to the server's.
- `setHold(on)`: while on (locked, logon screen), programs starting graphics stay behind.
- `publish(data)`: the server's memory for its clients (cleared when it ends); `server()`: what it published, for any program (null: no server); `notify()`: wakes the server's `waitInput`, for any program (a request waits).
- `tabCount()`, `tabInfo(index)` -> `TabInfo` (`id`, `task`, `width`, `height`, `kind`, `front`, `server`, `title()`): the tabs, in the order they came.
- `showTab(id)`: a tab to the front; 0 the text console.
- `tabPicture(id, pixels, width, height)`: a tab's last picture, scaled to `width` x `height` (nearest pixel), for previews.
- `nextEvent()` -> `?Event` (`kind`, `id`, `arg`): `tab_added`, `tab_removed`, `tab_changed` (title or size), `front_changed` (0: the console), `switch_key` (`arg`: modifiers), `start_key` (Win pressed alone in another tab), `screen_changed`, `task_ended`, `program_ended` (`id`: its `programId`, `arg`: its task), `lost` (more than 64 waited). They wake `gfx.waitInput`.
- `programId()`: the calling program's id, never 0 nor reused; any program may ask.

### GPUs (system.zig)

Group `gpu`: `count()`, and `get(index)`, the function table of a GPU driver (`src/kernel/gpu.zig`), called directly. `open(index)` gives a client, whose textures, buffers, and programs go when the program ends. `show(...)` copies a texture to the program tab. `openGpu()` takes the first GPU. Direct3D and OpenGL are easier to use ([GUI.md](GUI.md)); for drivers see [GPUS.md](GPUS.md#writing-a-driver).

`Refresh.wait(n)` waits for n refreshes of the display, `waitUnseen(top, bottom)` until rows of the screen can change without tearing; `refreshRate()` is in Hz; `refreshRates(buf)` lists those the GPU driver can switch to, `setRefreshRate(hz)` picks one. Without a GPU driver that tells where the display is (`Feature.beam`), a refresh is 1/60 s and `waitUnseen` returns at once.

## Network (net.zig)

TCP/IP over IPv4 (lwIP in the kernel), group `net`, when `SYSTEM.CFG` has `NETWORK=true` ([Network](NETWORK.md)); without it the calls fail with `NetworkDown`. Zig programs import `apps/zdos/net.zig`; C programs use the usual socket functions (`sys/socket.h`, `netdb.h`), or the group directly. Addresses are `NetAddress`: `addr` as written (`.{ 192, 168, 0, 1 }`) and `port`.

- `info()`, `interface(i)`, `route(i)` (C: `net->info`, `interface`, `route`): the interfaces (card, MAC, flags, addresses, DNS, DHCP lease, counters) and routes. `renew(ms)`, `release()`: DHCP again, or give the addresses up. `setAddress(n, dhcp, address, mask, gateway)`, `setDns(servers)` (C: `set_address`, `set_dns`; admins): card n's interface and the DNS servers until the next start.
- `resolve(name)` -> `[4]u8` (C: `net->resolve(name, len, out)`): an address written out, `localhost`, `HOSTS.CFG`, then DNS; `HostNotFound`.
- `ping(addr, seq, size, ttl, timeout_ms)` -> `PingReply`: one echo request; `result` reply, unreachable or TTL expired, `rtt_ms`, `ttl`, `from`; `TimedOut` without an answer.
- `arpEntry(i)`, `arpAdd(addr, mac)`, `arpRemove(addr or null for all)`; `connection(i)`: the ARP table and the TCP/UDP sockets (for `ARP`, `NETSTAT`). Adding and removing ARP entries is for admins.
- Sockets (`Socket`; C: `net->socket` and the rest, or `sys/socket.h`): `open`, `bind`, `listen`, `accept`, `connect`, `send`, `recv`, `sendTo`, `recvFrom`, `sendVia` / `recvVia` (with the card and addresses; in C also `recvmsg` / `sendmsg` with `IP_PKTINFO`), `shutdown` (C), `address`, options. A socket is a handle: `read`, `write`, `poll`, `dup`, `close` work on it. Ports below 1024 are admins'.

## Sound (sound.zig)

Group `sound`. Zig programs import `apps/zdos/sound.zig`; C programs use `zdos->sound`.

- `tone(hz)`, `softTone(hz)`, `beep(hz, ms)`: the PC speaker (x86), a square wave of 20-20000 Hz until the next call (0: silence); `softTone` a quieter pulse.
- `open(rate, channels, bits)` -> `Output` (`write`, `queued`, `setVolume` of its own, `close(drop)`), `setVolume` of the card: samples to the output set (`SNDOUTPUT=`), 8000-192000 Hz, mono or stereo, 8 or 16 bits, converted for the card and mixed with other streams (`AccessDenied` while 16 are open, or with `MIXER=false` while another program plays); `NotSupported` without a card.
- `configure(mixer, rate)`: `MIXER=` and `SOUNDRATE=` until the next start, for admins (`AccessDenied` for others): mixing for the next `open`, the rate once no program plays.
- `outputInfo(index)`: every output, with its ID, kind, and card name. `setOutput(id)`, `output(buf)`: `SNDOUTPUT=` until the next start, set by admins, at once for what plays; `output` is null without a card. When the output changes, `write` waits a moment; programs do nothing about it.
- `openInput(id, rate, channels, bits)` -> `Input` (`read`, `available`, `info`, `close`): records an input (null: the one set) in the same formats as `open`. Up to 8 recordings at once, one input per card. `NotSupported` without a card that records, `NotConnected` without such an input. `read` waits for at least a frame; what is not read for half a second may be lost. Once the device was pulled out, `read` and `available` fail with `NotConnected`.
- `inputInfo(index)`: every input, with its ID, kind, card name, and whether something is plugged in; `info()` on an `Input` gives the same for the one it records.
- `setInput(id)`, `input(buf)`: `SNDINPUT=` until the next start, set by admins. `setInputVolume(percent)`, `inputVolume()`: the recording volume.

## Errors

Every call that can fail records why, *none* when it works; calls that can't fail leave it alone. Each program has its own code.

- Zig: failed calls return a `zdos.Error`; `zdos.lastErrorCode()` gives the raw code.
- C: `programs->last_error()` -> `zdos_error`, the calling thread's, read right after the failed call, before anything else that can fail (`close` too).
- `zdos.message(err)` (C: `zdos_error_message(code)`): the text the shell shows, `Access denied`, `Disk full` ...

The codes, with their C name, number and the `errno` the SDK and MicroPython translate them into:

- `NotFound` (`ZDOS_ERROR_NOT_FOUND`, 1, `ENOENT`): the file or folder doesn't exist.
- `PathNotFound` (`ZDOS_ERROR_PATH_NOT_FOUND`, 2, `ENOENT`): a folder on the way, or the drive, doesn't exist.
- `AlreadyExists` (`ZDOS_ERROR_ALREADY_EXISTS`, 3, `EEXIST`): `make_dir`, `copy`, `move` to a name that is taken.
- `AccessDenied` (`ZDOS_ERROR_ACCESS_DENIED`, 4, `EACCES`): a read-only or system entry, the root, writing a file opened for reading, the file's permissions, or something only root or admins may do.
- `WriteProtected` (`ZDOS_ERROR_WRITE_PROTECTED`, 5, `EROFS`): the disk is write-protected.
- `DiskFull` (`ZDOS_ERROR_DISK_FULL`, 6, `ENOSPC`): no free space, a full FAT12/16 root folder, or FAT's 4 GB file limit.
- `TooManyOpen` (`ZDOS_ERROR_TOO_MANY_OPEN`, 7, `EMFILE`): no free handle.
- `InvalidHandle` (`ZDOS_ERROR_INVALID_HANDLE`, 8, `EBADF`): not open, a directory handle used as a file or the other way, or its floppy was changed.
- `OutOfMemory` (`ZDOS_ERROR_OUT_OF_MEMORY`, 9, `ENOMEM`).
- `InvalidName` (`ZDOS_ERROR_INVALID_NAME`, 10, `EINVAL`): a name with `" * / : < > ? \ |` or control characters, too long, or an invalid label.
- `DeviceError` (`ZDOS_ERROR_DEVICE_ERROR`, 11, `EIO`): read or write error, no disk in the drive, damaged file system.
- `NotSupported` (`ZDOS_ERROR_NOT_SUPPORTED`, 12, `EOPNOTSUPP`): the platform can't do it.
- `NotADirectory` (`ZDOS_ERROR_NOT_A_DIRECTORY`, 13, `ENOTDIR`): a file where a folder is needed (`open_dir`, `NOTE.TXT\X`).
- `IsADirectory` (`ZDOS_ERROR_IS_A_DIRECTORY`, 14, `EISDIR`): a folder where a file is needed (`open`, `delete_file`).
- `DirNotEmpty` (`ZDOS_ERROR_DIR_NOT_EMPTY`, 15, `ENOTEMPTY`).
- `InvalidArgument` (`ZDOS_ERROR_INVALID_ARGUMENT`, 16, `EINVAL`): an invalid open mode or date, a folder copied into itself, a buffer too small.
- `Interrupted` (`ZDOS_ERROR_INTERRUPTED`, 17, `EINTR`): a signal ended the wait.
- `TimedOut` (`ZDOS_ERROR_TIMED_OUT`, 18, `ETIMEDOUT`): a condition or semaphore wait's time ran out.
- `WouldBlock` (`ZDOS_ERROR_WOULD_BLOCK`, 19, `EAGAIN`): it would have to wait, and wasn't to (`tryLock`, a semaphore with timeout 0).
- `BrokenPipe` (`ZDOS_ERROR_BROKEN_PIPE`, 20, `EPIPE`): writing a pipe nobody reads any more.
- `NoChild` (`ZDOS_ERROR_NO_CHILD`, 21, `ECHILD`): no task of this one's to wait for.
- The network's (22-34): `NetworkDown` (`ENETDOWN`), `InProgress` (`EINPROGRESS`), `Already` (`EALREADY`), `AddressInUse` (`EADDRINUSE`), `HostUnreachable` (`EHOSTUNREACH`), `IsConnected` (`EISCONN`), `NotConnected` (`ENOTCONN`), `ConnectionRefused` (`ECONNREFUSED`), `ConnectionReset` (`ECONNRESET`), `ConnectionAborted` (`ECONNABORTED`), `MessageTooLong` (`EMSGSIZE`), `HostNotFound` (C: `getaddrinfo`'s `EAI_NONAME`), `NotASocket` (`ENOTSOCK`).

BIOS and UEFI report the same codes, since the kernel checks paths and names itself. For failures of the disk itself, the BIOS only tells write protection apart; everything else is `DeviceError`.
