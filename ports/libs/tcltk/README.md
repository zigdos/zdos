# Tcl/Tk

Tcl and Tk 9.1 as `TCLSH.APP` (Tcl's shell, a text program) and `WISH.APP` (Tk's shell, a GUI program with Tk's console window), their script libraries in `C:\LIBS\TCL9.1` and `C:\LIBS\TK9.1`, and the static libraries `libtcl9.1.a` and `libtcl9tk9.1.a` (Tcl's own names) with `tcl.h`, `tk.h` and Tk's `X11/` headers in `build/sdk-ports` for other ports (CPython's `_tkinter`). A shortcut in the menu folder IDEs starts WISH.

```sh
ports/libs/tcltk/build.sh             # all CPUs
ports/libs/tcltk/build.sh x86_64      # one or more: x86, x86_64, arm64, riscv64
```

Sources: the Tcl and Tk 9.1.0 releases, unpacked unchanged into `$ZDOS_PORTS_SRC/tcltk/tcl/tcl9.1.0` and `$ZDOS_PORTS_SRC/tcltk/tk/tk9.1.0` (`TCL_SRC=...`, `TK_SRC=...`), only read. Objects: `build/tcltk/<arch>/`. The version for ZDOS is taken from `tcl.h` (`unix/version.c`) and `tk.h` (`win/wish.c`).

## How it is made

- Tcl: its UNIX build. `configure` runs with `zdos-cc` as a Linux compiler (`--disable-shared --disable-zipfs --disable-load`), `make` builds `libtcl9.1.a` and `tclAppInit.o`. Threads are on, packages are static only (`load` fails), `zlib` is ZLIB.ZDL's. `TCL_LIBRARY` is `/C:/LIBS/TCL9.1`, compiled in; `TCL_PACKAGE_PATH` is empty.
- Tk: its Windows code, the objects of `win/Makefile.in` (generic, ttk, `win/`, `xlib/`), compiled with `zdos-cc --win32` on Tcl's UNIX headers, with `ll` and `z` as `printf`'s sizes and Tcl's `struct stat`. The scripts' folder `/C:/LIBS/TK9.1` is compiled in (`tk::pkgconfig`).
- `win/tclWinPort.h`: `S_ISDIR` for `tkWinIco.c`.
- `win/tkzdos.c`:
  - Tcl's notifier for programs with Tk, installed before `main` (a constructor): it waits for the thread's KERNEL event and, once Tk runs in the thread, for its messages (`MsgWaitForMultipleObjectsEx`), dispatching one at a time. A watcher thread polls the file handlers' descriptors (`Tcl_CreateFileHandler`) and sets the event; `Tcl_AlertNotifier` sets it too. Modal loops get a hidden window for Tcl's timer and wake-ups, as in Tcl's Windows notifier.
  - The accessibility commands as Tk's own, without a screen reader.
- Uniscribe (`GDI.ZDL`), `SHGetImageList` and the taskbar list object (`SHELL.ZDL`) are the system ones.
- `console-zdos.patch`: the console's colours lighter on a dark background (applied to the copied `console.tcl`).
- WISH: `win/wish.c` (`WinMain`, Tk's console; no standard handles, so `stdin`, `stdout` and `stderr` are that console, as for a GUI program on Windows) and `win/wish.rc` (its icon and Tk's `tk_base.rc`).
- `tk_base.o` (in `sdk-ports/lib/<arch>`): Tk's resources (cursors, icon, the directory dialog) for other programs with Tk, linked in as an object.

## Programs with Tk

```sh
zdos-cc -c prog.c                                   # tcl.h, tk.h from sdk-ports
zdos-cc --win32-libs prog.o tk_base.o -ltcl9tk9.1 -ltcl9.1 -lz -o PROG.APP
```

`--win32-libs` links the Win32 libraries' stubs without WinMain's start: the program keeps its own `main`. The notifier comes with the library; Tk's windows are made by the thread that calls `Tk_Init`.

## Limits

- No dynamic loading: `load` fails, packages with C code must be linked in.
- No `zipfs`.
- No bidirectional text, no ligatures or shaping: every run left to right.
- Fonts: GDI has no `GetFontData`, so Tk takes each font as covering Latin-1 and looks for others for the rest.
- No themes (UxTheme opens none): ttk's `winnative` theme.
- No screen readers, no taskbar badges or progress.
- Windows' `registry` and `dde` packages are left out.
