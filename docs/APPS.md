# Preinstalled Applications

The applications that come with ZDOS, in `C:\APPS`, and the scripts in `C:\SCRIPTS`. Shell commands and the system and disk tools are in [COMMAND.md](COMMAND.md).

## Contents

[ARP](NETWORK.md#tools)  
[ASH](ASH.md)  
[DEMO](#demo)  
[DEMOC](#democ)  
[DEVICES](#devices)  
[DHCPD](NETWORK.md#dhcp-server)  
[DNSD](NETWORK.md#dns-server)  
[DOCZ](#docz)  
[FETCH](NETWORK.md#tools)  
[GPUTEST](GPUS.md#gputest)  
[HTTPTEST](#httptest)  
[HTTPZ](HTTPZ.md)  
[IPCONFIG](NETWORK.md#tools)  
[IRCZ](#ircz)  
[KILO](#kilo)  
[NETSPEED](#netspeed)  
[NETSTAT](NETWORK.md#tools)  
[NETTEST](#nettest)  
[NSLOOKUP](NETWORK.md#tools)  
[NTP](NETWORK.md#time)  
[NUMZ](#numz)  
[Paintz](#paintz)  
[PICTVIEW](#pictview)  
[P9CLIENT](#p9client)  
[P9SRV](NETWORK.md#file-server)  
[PING](NETWORK.md#tools)  
[PLAY](#play)  
[POSIXTEST](#posixtest)  
[REC](#rec)  
[RTLAT](#rtlat)  
[SCP](SSH.md#client)  
[SFTP](#sftp)  
[SSH](SSH.md#client)  
[SSHD](SSH.md#server)  
[SSHKEY](SSH.md#client)  
[SSHTEST](#sshtest)  
[TAR](#tar)  
[TERM](#term)  
[VOLUME](#volume)  
[ZC](#zc)  
[ZDLTEST](#zdltest)  
[ZIP](#zip)  
[ZMATRIX](#zmatrix)  
[Scripts:](#scripts)  
 - [archives.sh](#archivessh)  
 - [colortest.cmd](#colortestcmd)  
 - [demoa.sh](#demoash)  
 - [DEMOB.CMD](#demobcmd)  
 - [gcstress.py](#gcstresspy)  
 - [jsdemo.js](#jsdemojs)  
 - [luademo.lua](#luademolua)  
 - [realtime.sh](#realtimesh)  
 - [stest.sh](#stestsh)  
 - [vttest.cmd](#vttestcmd)  

## DEMO

`DEMO [GROUP [ARGUMENTS]]` (`apps/demo.zig`) shows and tests the program API. Alone it opens a menu of its groups; with a group's name it runs that one. Each group works both ways:

- `DEMO API [SECTION...]` tests the API: time, memory, files, screen, programs, system, drives, keyb, tasks, cores, net, sound (all, or the sections named). The exit code is the number of failures. It works in a `DEMOTEST` folder of the current one.
- `DEMO COLORS` shows the 16 colors and the screen; `DEMO TREE` the current folder's tree.
- `DEMO KEYBOARD` shows each key typed (Esc twice ends); `DEMO KEYS` every press and release with its scan code (BIOS and metal editions; Esc ends).
- `DEMO MOUSE` moves the arrow cursor with the mouse in graphics (buttons color the background, the wheel moves a bar; Esc ends).
- `DEMO GFX` shows a 256-color picture until a key, then the frames per second; from the command line it ends without switching back (ZDOS brings the text back). `DEMO RGB` a moving true-color picture at half the screen's size, scaled up; `DEMO RGB 1` at the screen's own size (UEFI and metal editions).
- `DEMO SOUND` plays a tune on the PC speaker (x86), as a square wave, then soft, then as samples on a sound card if a driver found one.
- `DEMO TASKS` runs three counting tasks at once, then shows priority inheritance (the high task waits about as long as the low one's work, not the middle one's).
- `DEMO CORES [N]` computes the Mandelbrot set on one core, then on all (at most `N`), with both times and the picture; both results must be equal.

For its own tests: `DEMO UPPER` (a filter for pipes: input in capitals), `DEMO VAR NAME` (a variable as programs see it), `DEMO CHILD`, `DEMO EXIT` and `DEMO TASK ...`.


## DEMOC

`DEMOC` (`apps/democ.c`): the C side of the API without a C library: each group called at least once, its structs as `zdos.h` lays them out (`DEMO API` tests the behaviour). The exit code is the number of failures; it works in a `DEMOC.TMP` folder.

## DEVICES

`DEVICES`: the CPU (name, speed, cores), the disks and drives, and the network cards.

## DOCZ

`DOCZ [FILE]`: views and edits `.docx` and `.txt` documents in the console. Headings, lists, tables (drawn in boxes), bold, italic and underline as colors; pictures, charts and notes as `[picture: name]` markers. Typing, Enter, Shift+Enter (line break), Ctrl+Enter (page break), selection with Shift, Ctrl+C, Ctrl+X, Ctrl+V, Ctrl+Z, Ctrl+Y, Ctrl+B, Ctrl+I, Ctrl+U. F2 sets the paragraph style, Ctrl+F finds, Ctrl+G lists the headings, Ctrl+S saves, F12 saves as `.docx` or `.txt`, Ctrl+N starts a new document, Ctrl+Q quits. F1 lists the keys, F10 opens the menu.

Saving rewrites only the paragraphs that changed; everything else in the file stays as it was.

## HTTPTEST

`HTTPTEST SETUP` (as root): the ZDOS side of `tests/net/httpz-tests.py`, installs the test files from the drive labelled `NETLOG`. As a CGI program it prints its variables, user and request body (see [HTTPZ](HTTPZ.md)).

## IRCZ

`IRCZ [-k] [-p] [-n NICK] [-u USER] [-w PASSWORD] SERVER[:PORT] [#CHAN ...]`: an IRC client, TLS on port 6697; `-p` or port 6667: plain text. `-k`: the certificate isn't checked against `CACERT.PEM`; `-w`: the password for SASL PLAIN (account NICK) and PASS. Tabs: Alt+1..9, Alt+0, Ctrl+N, Ctrl+P or `/win N`; `/help` lists the commands.

## KILO

`KILO [FILE]`: a text editor (kilo, ported to Zig): Ctrl+S saves, Ctrl+Q quits, Ctrl+F finds, Ctrl+C, Ctrl+X, Ctrl+V copy, cut and paste, Ctrl+Z undoes. CRLF line ends are kept. C, C++, shell, Python, Zig, Java, JavaScript, Rust, Lua and batch files are colored by their extension.

## NETSPEED

`NETSPEED [host] [seconds] [send] [recv] [rr] [udp] [pause]`: measures the network against `tests/net/netspeed.py` on `host` (default `10.0.2.2`): TCP's speed both ways, round trips of one byte, and UDP datagrams lost; each test runs `seconds` (default 10); without test names all four run; `pause`: a second between tests. Results also go to `NETSPEED.LOG` on the drive labelled `NETLOG`.

## NETTEST

`NETTEST [host]`: the ZDOS side of `tests/net/net-tests.py`; results go to `NETTEST.LOG` on the drive labelled `NETLOG`, the exit code is the number of failures (see [Network](NETWORK.md#tools)).

## NUMZ

`NUMZ [FILE]`: views and edits `.xlsx` and `.csv` spreadsheets in the console. Sheets as tabs (Ctrl+PgUp, Ctrl+PgDn), number and date formats, merged cells and frozen panes from the file. Typing a value or `=formula` fills the cell, F2 edits it; F10 opens the menu (insert or delete rows and columns, column width), Ctrl+G goes to a cell (`B12`, `Sheet2!A1`), Ctrl+Z and Ctrl+Y undo and redo, Ctrl+S saves, Ctrl+Q quits. F1 lists the keys.

- Dates and times: typed in ISO order, `2026-1-1`, `2026-01-01 14:30`, `14:30` (seconds too), they become dates shown as `yyyy-mm-dd`, `yyyy-mm-dd hh:mm`, `hh:mm`; a formula on a date (`=A1+2`) gives a date. Other orders stay text.
- Formulas: recalculated after each change; a cycle shows `#REF!`. A function NUMZ lacks keeps the value saved in the file, shown in yellow.
- Saving: only the sheets that changed are rewritten. CSV keeps its delimiter (`,` `;` or tab) and saves the values of the current sheet.
- Inserting or deleting rows and columns: refused on sheets with tables or pivot tables; defined names, charts and conditional formats are not moved.

## Paintz

`PAINTZ [FILE]`: a paint program for the desktop, with layers.

- Tools: pencil, brush, airbrush, eraser, smudge, fill, two-color gradient (linear or radial), color picker, line, rectangle, ellipse, text, move, rectangle and ellipse selections. The right button paints in the second color.
- Layers: opacity, blend modes, hiding, merge down, flatten; text layers keep their words until made pixels; effects (drop shadow, bevel, stroke) for raised or pressed text and shapes.
- Filters: blur, pixelate, sharpen, brightness and contrast, hue and saturation, invert, grayscale, with a live preview.
- Image and layer: resize, crop to the selection, rotate, flip, scale.
- Zoom: 1/8 to 32 times; Ctrl+wheel at the pointer, Ctrl+= and Ctrl+-, Ctrl+0 fits, Ctrl+1 is actual size. Space or the middle button pans.
- Files: PSD with its layers (8-bit RGB); PNG, JPEG, BMP, and GIF (its first frame) opened as one layer, and exported (File, Export: the format by the name's ending). Pictures dropped on the canvas become new layers there. Files Edit on a picture opens it in Paintz.
- Undo: no limit; the history is kept in `%TEMP%\PAINTZ` and written to disk only when the picture is left alone a moment, at saving and at the end. After a crash the next start offers to recover the picture.

## PICTVIEW

`PICTVIEW file`: shows a BMP, GIF, PNG or JPEG picture over the whole screen, made smaller if it doesn't fit. Without true color (BIOS: 320 x 200, 256 colors) a fixed palette, dithered; GIFs and 8-bit BMPs keep their own. Animated GIFs play. Left and right arrows show the previous or next picture in the same folder, Esc ends.

## P9CLIENT

`P9CLIENT [9p://HOST[:PORT]/NAME/FOLDER]`: the folders of a [file server](NETWORK.md#file-server) in a window that works as that of [SFTP](#sftp), without making them drives. `9p://` addresses open in it, also from the path bar of Files. Servers and their keys are kept in `%HOME%\P9CLIENT.CFG`.

## PLAY

`PLAY file.wav [volume]`: plays a WAV file: PCM of 8 to 32 bits or float, mono or stereo, more channels as their first two (24 and 32 bits are played as 16). `volume` (0-100) is its own volume, under the card volume that VOLUME sets. Metal and BIOS editions, with a sound card or USB audio device.

## POSIXTEST

`POSIXTEST [net [HOST] | net -L [ADDRESS]]` (`apps/posix/posixtest.c`): tests the C SDK's POSIX layer: tasks, threads, signals, pipes, terminals; what an edition lacks is skipped. `net` (lowercase) tests the C library's sockets against `tests/net/net-tests.py`'s servers, `net -L` on the loopback. The exit code is the number of failures.

## REC

`REC [-y] file.wav [seconds] [rate] [mono] [input]`: records to a 16-bit WAV file, stereo at 48000 Hz unless told otherwise, for that many seconds or until Ctrl+C (0 or none). It asks before it overwrites a file, not with `-y`. Without a file it lists the inputs; the one used by default and the recording volume are set in Settings or `SYSTEM.CFG` ([CONFIG](CONFIG.md#sound)). Metal and BIOS editions, with a card or USB microphone that records.

## RTLAT

`RTLAT [-t THREADS] [-i US] [-l LOOPS] [-p PRIO] [-r] [-a CORE] [-h US] [-q] [-N]`: how late periodic wake-ups run, as Linux's cyclictest (see [Real-Time](REALTIME.md)). Times are in microseconds, with `-N` in nanoseconds.

- `-t`: threads (1).
- `-i`: the period (1000).
- `-l`: wake-ups per thread (10000; 0: until Ctrl+C).
- `-p`: the priority, 0-31 (28); `-r` RR instead of FIFO.
- `-a`: thread n on core CORE+n.
- `-h`: a histogram with buckets that wide.
- `-q`: only the summary.

## SFTP

`SFTP`: a graphical SFTP client, laid out like Files. Saved servers on the left, the remote folder on the right (details or icons). Uploads and downloads take whole folders, by drag and drop, Ctrl+V, or the context menus; one transfer at a time, with progress and Cancel. A file that exists already: Replace, Keep both, or Skip. Double-click downloads a file to `%TEMP%\SFTP` and opens it there (changes stay local). `SFTP sftp://USER@HOST/FOLDER` opens an address.

- Servers: `%HOME%\SFTP.CFG`; passwords and passphrases are asked each time, never stored.
- Keys and host keys: as [SSH](SSH.md#client), the server's key file, else `%HOME%\.SSH\ID_ED25519` then `ID_RSA`, and `KNOWN_HOSTS`; a changed host key is refused.
- Dragging files out works once their download has finished.

## SSHTEST

`SSHTEST SETUP | CLIENT`: the ZDOS side of `tests/net/ssh-tests.py`; files from and results to the drive labelled `NETLOG`, the exit code is the number of failures (see [SSH](SSH.md#server)).

## TAR

`TAR C [-gz] path`, `TAR X [-gz|-xz] archive`: `C` makes `path.tar`, with `-gz` a gzipped `path.tgz`; `X` unpacks `.tar`, `.tgz` / `.gz` and `.txz` / `.xz` into the current folder (chosen by the extension, or by `-gz` / `-xz`). xz is unpack only.

With wildcards (`TAR C -gz DOCS\*.MD`) the matching files go into one `ARCHIVE.TAR` or `ARCHIVE.TGZ` in their folder. Absolute names in an archive (`/home/...`) are unpacked under the current folder.

`TAR C [-gz] -o ARCHIVE PATH ...` puts several files and folders ("quoted" names with blanks) into one archive, its kind from its ending unless `-gz`; `TAR X -d FOLDER ARCHIVE` unpacks into that folder (made where missing). `-y` / `-n` overwrite / keep existing files without asking. `-P` writes the progress as lines instead (for EXPLORER): `T BYTES FILES` the total first, `F NAME` each file, `B BYTES` done (every 64 KiB and at each file's end), `E TEXT` an error; unpacking counts the archive's bytes read, its files' number unknown (0).

## TERM

`TERM [font]`: another console in a tab of its own, running the command interpreter (`COMSPEC`) as a VT terminal; Alt+Tab or Win+Tab switches tabs. `font` is one of ZDOS's fonts (`spleen-8x16`, `terminus-12x24` ...). On BIOS the screen's VESA mode in true color (without VESA 640 x 480 in 16 colors). See [API](API.md#graphics-game-keys-and-mouse-gfxzig).

## VOLUME

`VOLUME [-R] [0-100]`: shows or sets the output volume, for every program, or with `-R` the recording volume. Both last until the next start; Settings saves them.

## ZC

`ZC [FOLDER]`: a two-panel file manager in the manner of Norton Commander. Two folders side by side, files colored by type as in the shells; copying, moving and deleting files and whole folders (merged into ones that exist, with progress; Esc stops), a command line, and the screen of commands under the panels (Ctrl+O). F1 lists the keys. It has a text viewer and nothing else of its own: other files open with the programs `ZC.CFG` names.

`%HOME%\ZC.CFG` is made on the first start. Commands in it run in the panel's folder through the command interpreter; `%f` is the file at the cursor.

- `[options]`: `viewer=` (`internal` or a command, for F3), `editor=` (F4), `frames=` (`auto`, `double`, `single`, `ascii`; `auto` takes single lines or ASCII on BIOS codepages without the frame characters), `humansize=` (sizes in KB, MB, GB), `theme=` (`blue`, `dark`), `textfiles=` (extensions Enter opens in the viewer).
- `[open]`: `EXT,EXT=command`, what Enter runs for a file.
- `[menu]`: `title=command`, F2's entries.

## ZDLTEST

`ZDLTEST`: tests loading a `.ZDL` library with ZCRYPT, then each of its functions against Zig's own crypto; the exit code is the number of failures.

## ZIP

`ZIP C path`, `ZIP X archive.zip`: `C` makes `path.zip` from a file or a folder, `X` unpacks it into the current folder.

With wildcards (`ZIP C *.TXT`) the matching files go into one `ARCHIVE.ZIP` in their folder. Absolute names in an archive (`/home/...`) are unpacked under the current folder.

`ZIP C -o ARCHIVE PATH ...` puts several files and folders ("quoted" names with blanks) into one archive; `ZIP X -d FOLDER ARCHIVE` unpacks into that folder (made where missing). `-y`, `-n` and `-P` as [TAR](#tar)'s; unpacking's total is the files' unpacked size.

## ZMATRIX

`ZMATRIX [-u]`: fills the screen with falling green characters, as cmatrix; any key ends it. `-u` adds katakana, math and block characters, if the font has them.

## Scripts

The scripts in `C:\SCRIPTS` (from `scripts/`), besides `AUTOEXEC.CMD` ([Batch files](COMMAND.md#batch-files)) and `ashrc.sh` ([Ash](ASH.md)).

### archives.sh

ZIP and TAR (also `-gz`) round trips (`ash /C:/SCRIPTS/archives.sh`): a folder packed, unpacked elsewhere, its files compared. Exit code 1 if any failed.

### colortest.cmd

Shows all the ANSI colors, see [ANSI colors](COMMAND.md#ansi-colors).

### demoa.sh

A self test of ash, module by module (`ash /C:/SCRIPTS/demoa.sh`), exit code 1 if any failed, see [Ash](ASH.md#tests).

### DEMOB.CMD

A self test of the batch interpreter: prints `[OK]` or `[FAIL]` per test, the exit code is the number of failures. Don't press keys while it runs.

### gcstress.py

A MicroPython garbage collector stress test (`MICROPYTHON C:\SCRIPTS\GCSTRESS.PY [rounds]`), see [its README](../ports/coding/micropython/README.md).

### jsdemo.js

Checks the QuickJS port (`qjs C:\SCRIPTS\JSDEMO.JS`), see [its README](../ports/coding/quickjs/README.md).

### luademo.lua

Checks the Lua port (`LUA C:\SCRIPTS\LUADEMO.LUA`), see [its README](../ports/coding/lua/README.md).

### realtime.sh

The real-time measurement: RTLAT alone, then under disk copies, DEMO graphics, HTTP over the loopback and all at once (`ash realtime.sh [THREADS] [SECONDS] [PRIORITY] [FOLDER]`; RTLAT's priority, 28 by default), see [Real-Time](REALTIME.md).

### stest.sh

A small file system stress test (`ash stest.sh`): writes 1000 files into `bulk` in the current folder.

### vttest.cmd

Tests the VT100 cursor and erase sequences (needs `TERM=vt100`), see [ANSI colors](COMMAND.md#ansi-colors).
