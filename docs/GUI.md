# Graphical User Interface (ZWIN)

ZDOS has a window system in the manner of Windows: programs make windows with `CreateWindowEx`, get messages and paint on `WM_PAINT`, so Win32 programs port with little change. The look is flat, dark by default with a light theme, and scales from 0.75× to 3.0×.

## Contents

1. [Parts](#parts)
   - [ZDOS programs](#zdos-programs)
   - [The Win32 libraries](#the-win32-libraries)
2. [Starting](#starting)
3. [Logon, sessions, lock](#logon-sessions-lock)
4. [Windows and ZWIN](#windows-and-zwin)
   - [Layers and frames](#layers-and-frames)
   - [The pointer](#the-pointer)
   - [Keys](#keys)
   - [The switcher and spaces](#the-switcher-and-spaces)
   - [The protocol](#the-protocol)
5. [USER and GDI](#user-and-gdi)
6. [Program flags](#program-flags)
7. [Drawing and scaling](#drawing-and-scaling)
8. [Look](#look)
9. [The shell: EXPLORER](#the-shell-explorer)
   - [Shortcuts: .LNT](#shortcuts-lnt)
   - [EXPLORER.CFG](#explorercfg)
10. [Settings](#settings)
11. [CONSOLE](#console)
12. [SDL programs](#sdl-programs)
13. [What ZDOS gives it](#what-zdos-gives-it)
14. [Not yet](#not-yet)

## Parts

```
ZDOS kernel: the program API
│
└─ ZWIN.APP: the window server
   │ windows, frames, input, composing,
   │ switcher, clipboard, drag and drop;
   │ its protocol: apps/zdos/zwin.zig
   │
   ├─ ZDOS programs:
   │  LOGON, EXPLORER, SETTINGS, CONSOLE
   │
   ├─ SDL and the SDK display glue:
   │  │ SDL2.ZDL, SDL 1.2, zdos_display.c
   │  │
   │  └─ SDL programs
   │
   └─ Win32 subsystem (ZDL files in C:\LIBS):
      │ USER, GDI, COMCTL, COMDLG, SHELL,
      │ UXTHEME, KERNEL, OLE, ADVAPI, WS2,
      │ SHLWAPI, VERSION, WINMM, LEGACY,
      │ OLEAUT, WININET, DSOUND, DDRAW,
      │ D3DXOF, DINPUT, XINPUT, GDIPLUS,
      │ OPENGL
      │
      └─ Win32 programs
```

The GUI of ZDOS is ZWIN and the ZDOS programs: `ZWIN.APP` and `LOGON.APP` in `C:\SYSTEM`, `EXPLORER.APP`, `SETTINGS.APP` and `CONSOLE.APP` in `C:\APPS`. Everything that draws has the GDI core built in (`apps/zdos/gdi/`: pictures, regions, drawing, themes, frames, fonts), with text through `FREETYPE.ZDL`, shaped by `HARFBUZZ.ZDL`. `GDI.ZDL` is Win32 drawing on that core, for Win32 programs only.

A Win32 program links to each library it calls by import stubs (`KERNEL.ZDL` nearly always, `WS2.ZDL` for sockets ...), and the libraries load one another as their calls need. Text programs need only those without windows, and no ZWIN. SDL and the display glue run without ZWIN too, in a tab of their own.

Programs share through ZWIN: windows, the clipboard, the data of a drag. Window procedures and classes, the queue, device contexts, fonts and the glyph cache stay in each program. The clipboard and drag data belong to the session and are wiped when another user logs on or off.

### ZDOS programs

ZWIN (`apps/zwin.zig`) is the window server: the screen, mouse and keyboard, windows and their frames, composing, the switcher, the clipboard and the secure layer for logon. LOGON (`apps/logon.zig`) is the logon and lock screen, EXPLORER (`apps/explorer.zig`, `apps/explorer/`) the desktop, panel, menu and file manager, SETTINGS (`apps/settings.zig`, `apps/settings/`) the settings, CONSOLE (`apps/console.zig`) text programs in a window.

They are Zig programs on the ZWIN protocol directly, with the widgets of `apps/zdos/ui.zig`: buttons, check boxes, radio groups, fields (selection, clipboard keys, undo, passwords), sliders, IPv4, date and time fields (with a month calendar), lists with columns, icons and check boxes, dropdowns, multi-line text, progress bars, tabs, number boxes, tooltips and a layout of rows; the I-beam shows over typed text, and the right button or the menu key gives the edit menu of Windows (Undo, Cut, Copy, Paste, Delete, Select All). Beside them come popup menus, a menu bar, a toolbar, a splitter, a tree, a scrolled and zoomed view, the Open / Save As and colour dialogs and an undo history.

### The Win32 libraries

Each is a ZDL in `C:\LIBS`, made from `libs/NAME.zig` (and `libs/NAME/`, its C files too). Each has what its Windows DLLs export, in brackets where it stands for more than one; the few others a DLL ZDOS has none for (`IMM32`, `MSIMG32` ...) are in the ZDL named with it.

- `USER.ZDL` (USER32, IMM32): windows and messages: classes, the queue, controls (rich edit and tree view too), menus, dialogs, `MessageBox`, the clipboard, icons and cursors, raw input; `FillRect`, `DrawText` and the system colors, drawn by `GDI.ZDL`.
- `GDI.ZDL` (GDI32, MSIMG32, WINSPOOL, USP10): drawing: device contexts, brushes, pens, fonts, text, shapes, paths, flood fills, and palettes, kept as tables (the screen stays true colour, so `RealizePalette` changes nothing on it); Uniscribe left to right, a glyph per character (no shaping); no printers.
- `COMCTL.ZDL`: the common controls: progress bar, status bar, toolbar, rebar, tooltips, `ComboBoxEx32`, `SysLink`, `SysIPAddress32`, image lists (also as `IImageList` and `IImageList2`), property sheets, `SetWindowSubclass`; the trackbar, up-down, tab control, list view and tree view are in `USER.ZDL`.
- `COMDLG.ZDL`: the common dialogs: open and save, font, color.
- `SHELL.ZDL` (SHELL32, MPR's `WNet*`, HHCTRL's `HtmlHelp`): the file dialogs as COM objects (`IFileOpenDialog`, `IFileSaveDialog`, `IFileDialogCustomize`), shell items, known folders, the system image lists, the taskbar list object (its progress and overlays not shown).
- `KERNEL.ZDL` (KERNEL32, a few of NTDLL and DBGHELP, AVRT): files, memory, threads and their synchronization, the thread pool (timer queues, work items, registered waits), I/O completion ports, INI files (a file the user may not write goes to `%LOCALAPPDATA%\VirtualStore`, as on Windows), code pages and strings, time, the console, folder watches (on `files->changes`), COM ports, and the Windows variables when unset (`USERPROFILE` is `HOME`, `APPDATA` `%HOME%\AppData`, `ProgramFiles` `C:\PROGRAMS` ...).
- `OLE.ZDL` (OLE32, COMBASE, RPCRT4's UUIDs, OLEACC with no accessibility server): COM start and memory, GUIDs, `PROPVARIANT`, drag and drop, streams on memory, compound files (structured storage), the OLE clipboard, the running object table and monikers, WinRT strings; no components.
- `OLEAUT.ZDL` (OLEAUT32): `BSTR`, `VARIANT` and its conversions, `SAFEARRAY`, error info, type libraries (read, no `Invoke`).
- `ADVAPI.ZDL` (ADVAPI32, BCRYPT's hashes, CRYPT32, USERENV, WTSAPI32, NETAPI32): the registry (`.reg` files: `C:\SYSTEM\REGISTRY.REG`, `%HOME%\REGISTRY.REG`), tokens, the user name, access control lists (built and read; files keep Unix permissions), random bytes, hashes, the old CryptoAPI's AES and RC4 keys, credentials, the services of ZDOS (`SERVICES.CFG`) as Windows services; Base64 and hex texts, `CryptProtectData` (AES-256-GCM with a key in the user registry, as strong as that file is private); profile folders and environment blocks; the one console session; the computer and its users as NETAPI tells them (no shares, no network drives).
- `WS2.ZDL` (WS2_32, IPHLPAPI, DNSAPI): Winsock and the IP Helper (adapters, interfaces, routes, ping, the TCP and UDP tables): IPv4 sockets on those of ZDOS, `select`, `WSAPoll`, event sockets (`WSAEventSelect`, `WSAAsyncSelect`, `WSAWaitForMultipleEvents` ...); `DnsQuery` for A records.
- `GDIPLUS.ZDL`: GDI+'s flat API (C++ programs use `gdiplus.h`'s classes over it): anti-aliased paths, pens, brushes and gradients, regions, matrices, text, bitmaps in any pixel format; PNG, JPEG, BMP, GIF and ICO read, PNG and BMP written; no metafiles or effects.
- `WININET.ZDL`: HTTP and HTTPS (TLS by `ZCRYPT.ZDL`), URLs, cookies for the program's run; no FTP, no URL cache.
- `SHLWAPI.ZDL` (SHLWAPI, SHCORE's DPI calls), `UXTHEME.ZDL` (UXTHEME with themes off, DWMAPI), `VERSION.ZDL`, `WINMM.ZDL` (also MSACM32, converting PCM only; MIDI out and the MCI sequencer on `MIDI.ZDL`): the basic calls of the Windows DLLs with these names.
- `DSOUND.ZDL`, `DDRAW.ZDL`, `D3DXOF.ZDL`, `DINPUT.ZDL` (DINPUT, DINPUT8), `XINPUT.ZDL` (all its versions): DirectSound with 3D sound, DirectDraw 1-7 (display modes emulated, scaled to the screen), Direct3D 7 drawn by the GPU or by all cores of the CPU, `.x` files, DirectInput keyboard, mouse, and gamepads (no rumble).
- `OPENGL.ZDL`: OpenGL 1.2 with most of 1.3 to 1.5 as extensions, drawn like Direct3D; no shaders or accumulation buffer.
- `LEGACY.ZDL`: rarely used and outdated calls, loaded only by the programs that use them: TAPI32 (no telephone lines, as a PC without a modem), DDE and WinHelp, the 16-bit era file calls (`OpenFile`, `_lopen` ...) and the old metafiles. Windows programs find them under USER32, KERNEL32 and GDI32 as on Windows.

## Starting

`SYSTEM.CFG` ([CONFIG.md](CONFIG.md)):

```ini
GUI=true                          ; ZWIN instead of the text shell
LOGIN=true                        ; the logon screen; without it the shell starts as root
GUISHELL=C:\APPS\EXPLORER.APP     ; the shell of the GUI (this is the default)
GUISCALE=1.0                      ; 0.75, 1.0, 1.25, 1.5, 2.0 or 3.0: until a user sets one
```

1. ZDOS starts as before: drives, `SYSTEM.CFG`, drivers, network, services.
2. With `GUI=true` and a true-color screen, ZDOS runs `AUTOEXEC.CMD` (with `LOGIN=true` LOGON does), then `\SYSTEM\ZWIN.APP` as root, again whenever it ends. Without a true-color screen or `ZWIN.APP`, or after three ends within 30 seconds, the shell of the text console starts instead.
3. ZWIN starts the programs on its command line (`ZWIN KILO;CONSOLE`, separated by `;`), else `LOGON.APP` (with `LOGIN=false` as `LOGON -a`: the first session for `USER`, unasked), else `GUISHELL`, else `C:\APPS\EXPLORER.APP`. Programs on the command line get the theme and scale of the user's `EXPLORER.CFG`. ZWIN shows a turning ZDOS disk until the first window is drawn, after each logon, and over a window that is not responding. If the programs of the command line end without a window, or can't be started, it says so instead.

ZWIN can be started by hand from the text console too, as root: `C:\SYSTEM\ZWIN`. Ctrl+Alt+End ends it; its client programs end with it (`SIGHUP`).

## Logon, sessions, lock

`LOGON.APP` shows a card on the **secure layer** of ZWIN: a window over all others that alone gets input; while one is shown, Alt+Tab does nothing and programs starting graphics stay behind (`display` `set_hold`).

- It checks the name and password as `LOGIN.APP` does (`USERS.CFG`, `SHADOW.CFG`), then starts itself again as `LOGON -u NAME`, which makes the home folder, sets `USER`, `LOGNAME`, `HOME`, becomes the user and runs the shell of the user: the shell field in `USERS.CFG` if it names a GUI program, else `GUISHELL`, else `EXPLORER.APP`.
- **The session** is that task and all started from it: LOGON follows the tree while it runs. When the shell ends (Log off in EXPLORER), the other tasks of the session are killed, the startup variables come back and the logon screen shows again.
- **Win+L** (or Lock in EXPLORER) starts `LOGON -l`: the lock screen for the user of the session, on the secure layer, until the password is given.
- Shut down and Restart are on the logon screen.

## Windows and ZWIN

### Layers and frames

ZWIN keeps the windows in layers: bottom (the desktop), normal, top (the panel, menus) and secure (logon, lock). It draws the frame of every window itself (`apps/zdos/gdi/frame.zig`): the border, the title bar and its buttons close, minimize and maximize on the left. It moves, resizes (by edges and corners), maximizes (by the button or a double click on the title) and minimizes windows itself, so the window of a hung program still moves, minimizes and closes. Windows without `WS_MINIMIZEBOX` / `WS_MAXIMIZEBOX` lack those buttons.

Each top-level window has a picture of its own, in ZWIN memory. Changed rectangles of the screen are composed from the top window down into a picture of the screen, the pointer drawn last, and only those rectangles are shown (`gfx` `draw_rgb_rect`).

A program that hasn't taken its events for 5 seconds gets "(not responding)" in its title and its window dimmed. Programs that know no DPI (their header says so) draw in 96 DPI pixels; above 1.0× ZWIN scales their picture (by repeating pixels) and the mouse coordinates to the scale of the screen.

### The pointer

ZWIN draws the pointer, white outlined black, as Windows does: 22 px at 0.75× and 1.0× (16 px on screens of 480 lines or fewer), 32 px from 1.25× to 2.0×, 32 px doubled at 3.0×. The arrow, the resizing ones and the hand are pictures from `icons/`; the I-beam is drawn (`apps/zdos/gfx.zig`). A program may give a picture of its own instead (up to 128 × 128, its point anywhere), doubled where ZWIN doubles its own.

Over frames ZWIN chooses: the arrow, or a resizing one over an edge and while sizing. Over a client area the program does, one shape for all its windows: the arrow, a resizing one, the hand (links), the I-beam (text), or none for a program drawing its own. Win32 programs set it by `SetCursor` (`IDC_HAND`, `IDC_IBEAM`, the I-beam of an edit control, or a cursor of their own: their resources, a `.cur` file, `CreateCursor`, `CreateIconIndirect`), ZDOS programs by their widgets (the I-beam over a field), SDL programs by the SDL system cursors. The switcher and a drag show the arrow.

### Keys

ZWIN keeps a few keys for itself and sends the rest to the active window (to the logon card while it is shown), as key downs and ups (set 1 codes with the modifiers) and as characters typed in the keyboard layout.

- Alt+Tab and Win+Tab open the switcher, Alt+F4 closes the active window.
- Win pressed and let go alone, or Ctrl+Esc, opens or closes the menu of the shell (the start menu of EXPLORER).
- Win+L locks; Ctrl+Win+Left / Right go through the spaces.
- Ctrl+Alt+F12 shows the text console; Ctrl+Alt+End ends ZWIN.

While the logon card or the lock screen is shown, the keys of the switcher, Alt+F4, the menu and the spaces do nothing.

On UEFI the firmware gives keystrokes only, no releases: a key counts as held while it repeats, and a modifier for half a second after a keystroke with it. Typed characters are exact; key codes are US positions, and Win alone works only where the firmware reports it (Ctrl+Esc always does).

### The switcher and spaces

The switcher shows the windows, most recent first, then the spaces, each with its picture. Tab steps on (Shift+Tab back), letting Alt go goes to the one picked, Esc stays, a click picks one.

A full-screen program (a graphics tab of ZDOS) is a space. The panel shows it like a window; the switcher and Ctrl+Win+Left / Right go to it. From a space, Alt+Tab brings the ZWIN tab and its switcher back, and the Win key the ZWIN tab with the start menu.

### The protocol

ZWIN publishes a block of memory (`display` `publish`); clients find it (`server`) and wake ZWIN (`notify`). The block (`apps/zdos/zwin.zig`; C: `sdk/src/zdos_zwin.h`, the same layout) has 64 slots, one per client program, taken by writing its `program_id` into one. A slot holds one request and its reply (a futex word: idle, request, reply) and a ring of 256 events for the client, with a futex word to wait on. A slot given up, or whose program ended (`program_ended` from `display`), loses its windows.

A program connects with `zwin.Client.connect()` (Zig) or `zwin_connect` (C). `Client.waitWith` waits for its events, handles and tasks at once (`files->queue_watch`), and for the end of ZWIN too (`Shared.server_task`).

#### Windows

Requests make, show and destroy windows, set the title, move, size, activate, minimize, restore and make full screen; flags give a window without a frame (`popup`), of a fixed size, in the bottom, top or secure layer, hidden, without minimize or maximize, unaware of DPI or not on the panel. A window may have an owner: it stays above it, and a modal one takes the clicks and activation of the owner. The least and largest sizes of the client area limit resizing (`WM_GETMINMAXINFO` in Win32).

A program presents changed rectangles of its picture, or a GPU texture (`Op.picture`), which the GPU copies to the screen unless something see-through lies over the window. After a size event it asks for the new picture, and only then the old one goes. A window may have a shape (rectangles of its frame that show; clicks elsewhere go to the window below) and be see-through: the picture's own alpha, one alpha for the whole window, or a color key (`SetWindowRgn`, layered windows).

Events come in client coordinates: mouse moves, buttons, the wheel, and the mouse leaving; keys and characters; size (and whether maximized), move, close, and activation; a theme or DPI change. A client that asks gets the mouse movement itself too while its window is active, on past the edges of the screen (raw input: a game's mouse look). It can also hold the pointer inside its active window, or move it there (Win32: `ClipCursor`, `SetCursorPos`).

#### Between programs

The clipboard holds text. Programs of a session talk by messages: one listens on a name, others post text to it and read its answer (Settings to EXPLORER).

Drag and drop belongs to ZWIN, one drag at a time. The source gives its data while the left button is held (paths, one per line, or text, UTF-8) and the effects it allows (copy, move, link). The window under the pointer gets enter, over, leave and drop, and answers with an effect, which ZWIN shows under the arrow (a + copy, a page move, an arrow link, a barred circle none); Esc cancels. The source learns the effect and the end.

#### For the shell

The shell lists the windows and spaces, focuses, minimizes or closes one, subscribes to changes and the start menu key, sets the look (theme and DPI, sent to all clients), the user of the session and the mouse speed, and locks.

## USER and GDI

C programs include `windows.h` (and `commctrl.h`) and call the functions by name through import stubs; `zdos-cc --win32` builds them. That means `-fshort-wchar` (`WCHAR` and `L"..."` 16-bit; the wide functions of the C library keep its 32-bit `wchar_t`, so not for `WCHAR` strings) and `zdos_winmain.c` (`main` calling `WinMain` or `wWinMain`). The types, constants, and layouts are those of Windows, the calling convention `WINAPI` (Windows x64 on x86-64, `stdcall` on x86, AAPCS on ARM64, LP64D on RISC-V). The libraries check their tables against `libs/*/exports.def` at compile time. Linked by default: KERNEL, USER, GDI, COMCTL, OLE, OLEAUT, ADVAPI, SHELL, COMDLG, UXTHEME, VERSION, SHLWAPI, WINMM, WININET, GDIPLUS, LEGACY; on request `-lws2` (also as `-liphlpapi`, `-ldnsapi`), `-ldsound`, `-lddraw` (Direct3D too), `-lopengl32` (GLU too), `-ld3dxof`, `-ldinput`, `-lxinput` (their names clash with the C library, or few programs use them). The Windows names of ADVAPI parts (`-luserenv`, `-lcrypt32` ...) link `ADVAPI.ZDL`.

### Windows and messages

A top-level window belongs to ZWIN, a child (`WS_CHILD`) only to `USER.ZDL`, drawn into the picture of its top-level window, clipped to itself and its parents. Handles carry a generation, so a stale `HWND` fails. Owned windows (dialogs) go with their owner. `WM_SIZE` says `SIZE_MAXIMIZED` for a maximized window, by the program or by ZWIN, and `IsZoomed` and `GetWindowPlacement` know it. A child of a class of the program with `WS_BORDER`, `WS_EX_CLIENTEDGE` or `WS_EX_STATICEDGE` gets the Windows frame outside its client area; `WM_GETMINMAXINFO` of a resizable top-level window limits resizing by the user.

There is one queue per program (one GUI thread). `GetMessage` gives posted messages, ZWIN events as Win32 messages (mouse, `WM_KEYDOWN` / `WM_SYSKEYDOWN` with virtual keys, `WM_SIZE`, `WM_ACTIVATE`, `WM_SYSCOMMAND` `SC_CLOSE`, `WM_SETTINGCHANGE`, `WM_THEMECHANGED`, `WM_DPICHANGED`), then `WM_PAINT`, then `WM_TIMER`. `TranslateMessage` makes `WM_CHAR` (UTF-16; UTF-8 bytes for a window of an ANSI class). `SendMessage` calls the window procedure; `SendMessageA` to a window of a W class converts the strings of text messages.

### Painting

As on Windows: `InvalidateRect` takes in the children too unless the window has `WS_CLIPCHILDREN` (its DC then leaves them out; group boxes and `WS_EX_TRANSPARENT` windows still show it through), and siblings overlap unless `WS_CLIPSIBLINGS`. `WM_PAINT` goes to a parent before its children, siblings from the top; what they draw is shown together once none is left. `BeginPaint` sends `WM_ERASEBKGND` and gives a DC cut to the update region; a `WM_PAINT` answered without it is validated. `WM_PRINT` sends `WM_ERASEBKGND` and `WM_PRINTCLIENT`, which the built-in controls answer (double buffers in programs). Hidden windows and their children paint nothing. A theme or scale change repaints every window; a new DPI comes as `WM_DPICHANGED`.

### Colors and dark mode

System colors (`GetSysColor`, `COLOR_x + 1` as a brush) are the roles of the theme, so programs using them follow the ZDOS theme with the controls; a theme change comes as `WM_SETTINGCHANGE` (`ImmersiveColorSet`). Labels, check boxes, radio buttons, group boxes and the room around push buttons take the brush and text color the parent gives in `WM_CTLCOLORSTATIC` / `WM_CTLCOLORBTN`; dialogs erase with the brush of `WM_CTLCOLORDLG`. `SetSysColors` changes them for the program alone (`WM_SYSCOLORCHANGE`, its windows painted again); on Windows it changes them for all.

The dark mode of a program works as on Windows: a control given a `DarkMode_*` theme class (`SetWindowTheme`) draws in the dark theme; a window with `DWMWA_USE_IMMERSIVE_DARK_MODE` (`DwmSetWindowAttribute`) is dark or light with its controls, menu bar and menus (a control without a look of its own takes that of its dialog, else that of the system); toolbars, rebars, and list views send `NM_CUSTOMDRAW`.

### GDI

Stock objects, solid brushes, pens, text (`TextOut`, `DrawText` centred, wrapped or measuring, `GetTextExtentPoint32`, `GetTextMetrics`), shapes (`FillRect`, `FrameRect`, `Rectangle`, `Ellipse`, `RoundRect`, `MoveToEx` / `LineTo`), pixels, bitmaps and `BitBlt`, regions, `GetDeviceCaps`, `GetSystemMetricsForDpi`. A new DC has the text and background colors of the theme. `LoadImage` takes `LR_LOADMAP3DCOLORS` and `LR_LOADTRANSPARENT` (8-bit and smaller bitmaps).

Fonts take `lfHeight` in pixels and an installed family by its name, else one with the metrics of the Windows font: Times New Roman is Tinos, Arial Arimo, Courier New Cousine, Georgia Gelasio; other monospace names Cousine, the rest Inter.

### Controls

`BUTTON` (push, default, check boxes, three-state, radio buttons, group boxes), `STATIC` (text, icons and bitmaps, rectangles, frames, etched lines), `EDIT` (one line or several, password, numbers, read-only; one step of Undo and the context menu of Windows: Undo, Cut, Copy, Paste, Delete, Select All), `LISTBOX`, `COMBOBOX` (a list that drops down, with `CBS_DROPDOWN` an edit field to type in) and `SCROLLBAR`. Buttons, statics and list boxes may be owner-drawn (`WM_MEASUREITEM`, `WM_DRAWITEM`); controls draw with the font they are given (`WM_SETFONT`). They show hover, pressed and focus states; focus rings only once the keyboard moved the focus, till the next click. The pointer is the arrow, over an edit control the I-beam; `IDC_HAND` and `IDC_IBEAM` are the ZDOS pointers. The rich edit (`RICHEDIT50W`) is an edit of several lines with character formats: color, background, bold, italic, and underline. Raw input (`RegisterRawInputDevices`, `WM_INPUT`, `GetRawInputData`, `GetRawInputBuffer`) gives the mouse movement itself and the keys.

`InitCommonControls(Ex)` in `COMCTL.ZDL` registers the progress bar and status bar (along the bottom of its parent, in parts, owner-drawn too); a rebar with no band shown takes no room. `USER.ZDL` registers the rest for it (`zdos_user_common`):

- `msctls_trackbar32`: horizontal or vertical, ticks, drag, keys, wheel.
- `msctls_updown32`: a buddy by `UDS_AUTOBUDDY` or `UDM_SETBUDDY`, inside its edge, `UDS_SETBUDDYINT`, `UDS_WRAP`, `UDS_ARROWKEYS`, 16- and 32-bit ranges.
- `SysTabControl32`: tabs along the top; owner-drawn tabs as wide as their text (the width from `TCM_SETITEMSIZE` their least), measured without `WM_SETFONT` in a bold 16 px font, as the System font of Windows.
- `SysListView32`: `LVS_REPORT` with a header (`SysHeader32`: sort arrows, column sizing) and columns, or `LVS_LIST`; selection by click, Ctrl, Shift, keys and Ctrl+A; sorting, grid lines, check boxes, full row selection, hot items, activation by one click, custom draw by item and cell, and owner data (`LVS_OWNERDATA`). No icons yet.

### Menus and dialogs

Menus: a bar above the client area (`SetMenu`; `AdjustWindowRect` with `bMenu`), popup menus and submenus in windows of their own, separators, check marks, disabled items, shortcut text after a tab; mouse and keys (arrows, Enter, Esc, Left / Right across the bar); `WM_INITMENUPOPUP`, `WM_COMMAND`, `TrackPopupMenu`. A command item on the bar itself is sent on a click. A right click a window lets through, the menu key and Shift+F10 give `WM_CONTEXTMENU` (from a child it goes up to the parent).

Dialogs are `#32770` from `DLGTEMPLATE` or `DLGTEMPLATEEX` in memory. With `DS_SETFONT` the font of the template, made at the display scale, sets the dialog units and is given to every control, as on Windows, else the message font (Segoe UI 9: 12 px at 1.0×); Win32 controls take the Windows sizes, not the roomier ones of ZDOS. A dialog is centred over its owner, modal (`DialogBoxIndirectParam`: the owner disabled, a click on it brings the dialog forward) or not. `IsDialogMessage` moves by Tab and Shift+Tab through `WS_TABSTOP` controls, into a shown child with `WS_EX_CONTROLPARENT` in its place (set for `DS_CONTROL` and dialogs inside another: property sheet pages), by arrows within a `WS_GROUP` group; Enter is the default button, Esc `IDCANCEL`.

`MessageBox` has its icons (error, warning, question, information), wrapped text, the buttons of `MB_OK` ... `MB_RETRYCANCEL` and `MB_DEFBUTTONn`.

### Scroll bars

`WS_VSCROLL` / `WS_HSCROLL` windows get bars right of and under the client area (which they take off it), shown while there is something to scroll (`SIF_DISABLENOSCROLL`: always); the `SetScrollInfo` family, `ShowScrollBar`, `EnableScrollBar` (also `SB_CTL`), `ScrollWindow(Ex)` (the client area painted again, children moved). The wheel sends three `SB_LINEUP` / `SB_LINEDOWN` to a window with a vertical bar.

### Drops and the clipboard

On a window registered with `RegisterDragDrop` (or its parent) a drop goes to its `IDropTarget` (`CF_HDROP`, `CF_UNICODETEXT`, `CF_TEXT`), else on one with `WS_EX_ACCEPTFILES` (`DragAcceptFiles`) as `WM_DROPFILES`; files an `IDropTarget` refuses go to such a window above it. `DoDragDrop` drags `CF_HDROP` of a data object (else its text) to any program and returns once the target has taken the data (ZWIN holds the end of the drag for the source until `Drop.done` from the target); list views start drags with `LVN_BEGINDRAG`.

The clipboard holds text, kept by ZWIN as UTF-8: `CF_TEXT`, `CF_UNICODETEXT`. `GlobalAlloc` and its family are in `USER.ZDL`.

## Program flags

The word at byte 12 of a program header (formerly unused, so 0 in older programs, and 0 keeps the old behaviour in each field):

| Bits | Field | Values |
| --- | --- | --- |
| 0-1 | kind | 0 text (EXPLORER opens it in a console window), 1 GUI (`zdos-cc --gui`), 2 full screen (`zdos-cc --fullscreen`; full-screen-only games and demos of the ports): a space of its own, with ZWIN too. Only EXPLORER reads it |
| 2-3 | DPI | 0 unaware (ZWIN scales its picture), 1 aware, 2 unaware with sharp text (not yet: as aware) |
| 4-5 | monitors | 0 one scale, 1 per monitor, 2 per monitor v2 (one monitor for now) |
| 6-9 | stack | 0 the default; else 2^(n+16) bytes (not yet used by the loader) |
| 10-31 | reserved | 0 |

Set by an absolute symbol the linker scripts write (`DEFINED(zdos_program_flags)`): `ZDOS_PROGRAM_FLAGS(ZDOS_PROGRAM_GUI | ZDOS_PROGRAM_DPI_AWARE);` in C, `pub const zdos_program_flags = zdos.ProgramFlags{ .kind = .gui, .dpi = .aware };` in the root file of a Zig program. `zdos_winmain.c` sets GUI and DPI-aware as a weak default a program may override.

## Drawing and scaling

**Scales**: 0.75×, 1.0×, 1.25×, 1.5×, 2.0×, 3.0×, as the DPI of Windows (96 DPI is 1.0×). Theme sizes are logical (1/96 inch) and multiplied when drawn; edges are rounded, not sizes, so neighbours keep touching; lines are rounded down, as on Windows (1 px up to 2.0×), at least 1 px, on whole pixels; only curves and text are antialiased. Controls, frames, check marks and pictograms are drawn by code, sharp at every scale.

| Scale | DPI | Title bar | UI text | Bitmap fallback |
| ---   | --- | ---       | ---     | --- |
| 0.75× | 72  | 21 px     | 9 px    | Terminus 6x12 |
| 1.0×  | 96  | 28 px     | 12 px   | Terminus 8x14 |
| 1.25× | 120 | 35 px     | 15 px   | Terminus 10x18 |
| 1.5×  | 144 | 42 px     | 18 px   | Terminus 10x20 |
| 2.0×  | 192 | 56 px     | 24 px   | Terminus 14x28 |
| 3.0×  | 288 | 84 px     | 36 px   | Terminus 10x20, pixels doubled |

Sizes are those of Windows (Segoe UI 9: 12 px text, 23 px buttons and fields, 20 px rows), native and Win32 alike. No smaller scale: below 0.75× TrueType text falls under 9 px.

**Fonts**: Inter, the variable font `C:\SYSTEM\TTF\Inter-var_opsz_wght.ttf` (and its italic) through `FREETYPE.ZDL`, shaped by `HARFBUZZ.ZDL` (kerning, tabular digits). The optical size follows the size; the weight is 400 (450 in the dark theme, where light text looks thinner), 500 for buttons, 600 for titles and the default button; light hinting; glyphs cached per font, size and scale. One-width text is in Cousine (`C:\SYSTEM\TTF`). Terminus (`.zfn`) serves without FreeType, below 9 px and for characters the TrueType fonts lack; a character none has is drawn as a look-alike (full-width forms as ASCII, ✕ ✖ ✗ ✘ as ×, ✓ as √), else a box.

## Look

Two themes (`apps/zdos/gdi/theme.zig`):

| Role                                    | Dark      | Light     |
| ---                                     | ---       | ---       |
| Background                              | `#141312` | `#f2f1ef` |
| Text                                    | `#c0c4c4` | `#1a1a1a` |
| Button                                  | `#2a2927` | `#e0dfdc` |
| Button, hovered                         | `#34332f` | `#d4d3d0` |
| Button, pressed                         | `#1e1d1b` | `#c6c5c2` |
| Default button (OK)                     | `#1f5299` | `#2a64a8` |
| Fields (edits, list boxes)              | `#1c1b19` | `#ffffff` |
| Lists (file manager, list view)         | `#141312` | `#ffffff` |
| Panels (panel, places, switcher, logon) | `#201f1d` | `#e6e5e2` |
| Title bar, active                       | `#2a2927` | `#c2c1be` |
| Title bar, inactive                     | `#1a1918` | `#e2e1de` |
| Border, active                          | `#3a3936` | `#a6a5a1` |
| Border, inactive                        | `#2a2927` | `#c8c7c4` |
| Focus ring                              | `#8fb8de` | `#1f4f8c` |
| Selection                               | `#1c3a66` | `#224879` |
| Success                                 | `#22ff22` | `#14a014` |
| Error                                   | `#f02020` | `#d01818` |
| Warning                                 | `#ffaa00` | `#c07800` |

Corners of buttons, fields, menus and panels are 2 px rounded. Buttons are filled, not outlined; the focused one gets a 1 px ring, the default one its color. The window buttons are pictograms (× – □, restore two squares) in the color of the title text, in rounded squares 24 × 20 with no background until hovered; close hovered is red with a white ×. Inactive windows have a title bar close to the background, a fainter border, a dimmed title and buttons.

## The shell: EXPLORER

### Desktop and panel

The desktop is the bottom window: `C:\USERS\<name>\Desktop` as icons (drawn: folders, programs, files by their type (`apps/zdos/gdi/icons.zig`), the arrow of a shortcut). A double click opens one, Ctrl and Shift clicks select several. While no other window is open it is the active one: arrows select, Tab goes on to the panel.

The panel runs along the bottom (or top): the menu button, a button per window and space (the active one marked; its button minimizes it), the keyboard layout (with more than one loaded) and the clock. ZWIN takes its height off the work area. From the desktop, Tab goes through the menu button, the window buttons, the layout and clock and back; arrows move within a part, Enter or Space presses, Esc goes back.

### Menu

The menu merges `C:\SYSTEM\Menu\Programs` (for every user; installed from `menu/` in the repository) and `C:\USERS\<name>\Menu\Programs`, the user entries winning; subfolders open in place (Backspace back). Then come Files, Console, Settings..., Lock and Log off (in a session), Restart and Shut down. The right button (or the menu key) on an entry gives Open, Edit for a shortcut or a `.CMD`, and Properties: for a shortcut a Shortcut tab and a Target tab with the program. Shortcuts in `C:\SYSTEM\Menu\Startup` and in `Menu\Startup` of the user open after logon.

### File manager

A path bar, places (Home, Desktop, Programs, the drives) and a list in details or icons; Up from the root of a drive goes to Drives, with the size and free space of each. Keys and the menu of the right button are as on Windows, with Compress (zip, tar, tar.gz) and Extract here (zip, tar, tar.gz, tar.xz) by `ZIP` and `TAR`, Console here, and Edit for a shortcut or a `.CMD`. Cut and Copy put the paths on the clipboard as text too, for other programs.

Folders shown, and the desktop, are read again when their files change, the selection kept. Copying, moving, deleting and packing run in steps between events, so the windows stay alive, with their progress and Cancel in the status bar. Dragging works as on Windows: a move on the same drive, a copy to another, Ctrl copies, Shift moves, Ctrl+Shift makes shortcuts.

### Opening

A program starts in its folder (a text one in a `CONSOLE` window, by the kind in its header), a folder opens in a file manager, a shortcut opens its target, a document or an address by its association in the registry.

`EXPLORER FOLDER` (as `explorer.exe` on Windows, `/select,FILE`, `/e,FOLDER`) is a file manager of its own, with no panel or desktop, until its windows close; `EXPLORER FILE` opens the file by its association. `SHELL.ZDL` starts it for a folder (`ShellExecute`, `SHOpenFolderAndSelectItems`: Open Containing Folder in Notepad++).

Windows program names (`ShellExecute`, `CreateProcess`) work: `cmd.exe` is `COMSPEC` (`/c` and `/k` as `-c` and `-k` of COMMAND), `NAME.exe` that isn't there is `NAME.APP` (beside it, else in `PATH`, else `C:\APPS`), `.BAT` and `.CMD` files run in COMMAND. A text program started by a GUI program opens in a CONSOLE window, as on Windows, unless the caller gives its streams or asks for none (`CREATE_NO_WINDOW`, `DETACHED_PROCESS`).

### Shortcuts: .LNT

```ini
[Shortcut]
Name=Text Editor
Target=C:\APPS\KILO.APP
Args=-r
Dir=C:\DATA\NOTES
Icon=C:\DATA\NOTES\notes.png
CloseOnExit=false
```

`Target` is required (a program, folder, or document; `%VARIABLES%` expanded); `Name` defaults to the file name, `Dir` to the folder of the target (`Dir=.`: the folder the shortcut is in); `Args` are fixed switches; `CloseOnExit=false` keeps the window of a text program after it ends (`CONSOLE -k`, as "Close on exit" of a `.PIF`); `Icon` is a picture (PNG, JPEG, BMP) the menu and desktop show instead of the kind of the target (ports make theirs from the `.ico` of the program with `tools/ico2png.py`). `.LNK` stays free for Windows.

### EXPLORER.CFG

In `HOME`, made with defaults on the first start:

```ini
[options]
theme=dark
scale=1.00
panel=bottom
view=details
wallpaper=theme                   ; theme, color, picture
wallcolor=#1F3A5F
picture=C:\USERS\me\sea.jpg
fit=fill                          ; fill, stretch, tile, center
mousespeed=120                    ; set by the user (Settings); else from SYSTEM.CFG
volume=70
keyb=EN,ES                        ; the first active
```

EXPLORER sets the theme and scale in ZWIN at its start and alone writes the file ([Settings](#settings) asks it to). `view` is the view of the file manager, saved when switched.

**File types** are in the registry, as on Windows (`HKEY_CURRENT_USER\Software\Classes`: `.ext` naming a class, its `shell\open\command` `"C:\APPS\KILO.APP" "%1"`; a scheme such as `https` a class with `URL Protocol`), those of the user before those of every user, matched without regard to case. EXPLORER, `ShellExecute` in `SHELL.ZDL` and Settings use them; the class EXPLORER writes for an extension is its own (`ZDOS.txt`). `[open]` (`TXT,LOG=KILO %f`) and `[protocols]` (`HTTP,HTTPS=NETSURF %u`) of an older file move there on the first start of EXPLORER.

The defaults, listed in `apps/explorer.zig`, are added at each start for the extensions the registry lacks. A file with no program that holds text (`README`, `.gitignore`) opens as `.txt`. For any other, or when its program is missing, EXPLORER asks for an app; **Open this file type with this app** saves the choice to the registry.

## Settings

`SETTINGS.APP` runs one at a time (a second start shows the first), with OK, Cancel, and Apply under its pages; `SETTINGS wallpaper` opens at a page. The look, wallpaper, keyboard layouts, mouse speed, and volume belong to each user, kept in `EXPLORER.CFG` and applied at once; `KEYB=`, `MOUSESPEED=`, and `VOLUME=` in `SYSTEM.CFG` are the defaults for a user without settings of their own, and a scale set by an admin sets `GUISCALE=` too. File types go to the registry on Apply. Display changes the resolution at once if the GPU driver can, for any user, and writes `RESOLUTION=` for admins; with other drivers it takes effect after a restart. The refresh rate (`REFRESH=`) can be changed when the GPU driver and the display allow it. The old resolution and rate return after 15 seconds unless **Keep changes** is pressed. Date and time, sound output, mixing, the sample rate, and recording (`SNDOUTPUT=`, `MIXER=`, `SOUNDRATE=`, `SNDINPUT=`, `RECVOLUME=`; the rate changes once no program plays, the input with the next recording), Network (`IPV4=` ... `NETn=`, `DNS=` in `SYSTEM.CFG`), File Sharing (`P9.CFG` and `P9.KEY`: folders shared with [other computers](NETWORK.md#file-server) and [network drives](DRIVERS.md#p9sys), both changed at once), and Services (`SERVICES.CFG`; started and stopped by ZDOS as root, apart from the session) are for admins, who may write `\CONF` on the boot drive ([Users](USERS.md)); other users see them grayed. Settings sends EXPLORER the changes by ZWIN messages (`Op.listen`, `Op.post`), which EXPLORER applies, saves, and answers; without EXPLORER running, Settings edits `[options]` in `EXPLORER.CFG` itself.

## CONSOLE

`CONSOLE [-k] [PROGRAM [ARGS]]` runs a text program (else `COMSPEC`) on a pty in a window, through the VT100 emulator of `ssh/vt.zig`, in Cousine (Terminus without TrueType) at the scale of the window, 80 × 25 at first. Closing the window hangs the program up; the window closes when the program ends, with `-k` (as `cmd /k`) at a key after a line saying it ended (its exit code if not 0).

Its colors are the 16 of VGA. On the light theme, text on the black background is on a white page in colors darker to read there (white the strongest); other backgrounds keep the VGA colors. Theme and scale changes apply at once. Resizing changes its columns and rows (`SIGWINCH`) and rewraps the lines of the main screen and the scrollback to the new width (lines that wrapped join again; the alternate screen is cut). Alt+key sends Esc first.

- **Scrollback**: up to 2000 lines scrolled off the top (not of the alternate screen), through the scroll bar (`apps/zdos/gdi/scrollbar.zig`, as in USER), the wheel, Shift+Page Up / Page Down; typing goes back to the live screen.
- **Full screen**: F11 (not passed to the program), again for the window.
- **Selection and clipboard**: the left button selects; the menu of the right button (`apps/zdos/popup.zig`, as in EXPLORER) has Copy, Paste and Select All; Ctrl+Shift+C copies the selection (else the screen; a wrapped line as one), Ctrl+Shift+V pastes.

Its pty is local (`term_set_local`, as for `TERM`), so a program in it may start graphics: it gets a tab of its own, a space, and while that is in front the real keyboard and mouse.

## SDL programs

The ZDOS driver of `SDL2.ZDL` (`ports/graphics/SDL/src/video/zdos/`) uses ZWIN when it runs: each window SDL makes is a ZWIN window, its framebuffer the window picture, its events from ZWIN; a full-screen program (kind 2) takes a space instead. It has several windows, resizing, titles, raising, and borderless, fixed-size, and always-on-top windows as ZWIN flags. A real full-screen window (`SDL_WINDOW_FULLSCREEN`) is full screen in ZWIN, minimized when it loses the focus, as on Windows. The system cursors I-beam, hand, and resizing are the ZWIN pointers (in a tab the I-beam and hand of the glue). `SDL_WINDOW_OPENGL` windows are drawn by `OPENGL.ZDL`. Without ZWIN, or without a free slot, a window takes a tab of its own. FFPLAY plays in a window so.

Programs on the display glue of the SDK (`zdos_display_*` in `sdk/src/zdos_media.h`: NetSurf, the PortableGL demo) get a ZWIN window too (a full-screen program a space instead), titled by the file name of the program. It is full screen at once when their picture would fill most of the screen, else scaled up by a whole number; F11 switches. `zdos_display_fullscreen` is the choice of the program itself (`SDL_FULLSCREEN` in SDL 1.2): minimized when it loses the focus, as a game on Windows, and F11 is then a key for the program. `zdos_display_pointer` shows the arrow, hand or I-beam of ZDOS (by ZWIN, else drawn into the picture). The close button sends `ZDOS_EVENT_QUIT` (a second one ends the program). After a resize `ZDOS_EVENT_RESIZE` gives the picture size that fills the window at the first scale: NetSurf lays its page out anew, others are scaled. Without ZWIN they take the screen as before.

## What ZDOS gives it

Groups `display` and `gfx` ([API.md](API.md)): `draw_rgb_rect`, `wait_input`; `claim`, `set_hold`, `publish`, `server`, `notify`, `tab_count`, `tab_info`, `show_tab`, `tab_picture`, `next_event` (tabs added, removed, changed, front changed, screen changed, switch key, task and program ended), `program_id`. `startup.zig` starts and watches ZWIN (`GUI=true`).

While a window server runs, Alt+Tab and Win+Tab from another tab bring its tab forward (`switch_key`), Win alone also opens the start menu (`start_key`), Ctrl+Win+Left / Right step through the tabs, Ctrl+Alt+F12 shows the text console, and a tab closing in front gives the screen to the server. Graphics are for programs without a terminal or on a local one (`term_set_local`: CONSOLE, TERM), not for SSH sessions.

## Not yet

- [ ] Win32: scrolling by copying pixels; `ScrollWindow` paints again - likely not needed if performance is not affected.
- [ ] Win32: Alt and F10 into the menu bar.
- [ ] Win32: mnemonics in dialogs.
- [ ] Win32: a queue per thread.
- [ ] Win32: `WM_NCCALCSIZE` and `WM_NCHITTEST` for programs drawing their own title bar, with tabs in it.
- [ ] Win32: certificate stores (CRYPT32), SSPI and Schannel, SETUPAPI and HID, DirectWrite.
- [ ] Win32: list view icons and labels edited in place.
- [ ] Win32: visual styles; `OpenThemeData` gives none.
- [ ] ZWIN: filtered scaling of DPI-unaware windows at 1.25× and 1.5× - likely not needed.
- [ ] ZWIN: the "sharp text" DPI mode.
- [ ] ZWIN: several monitors.
- [ ] ZWIN: shadows.
- [ ] ZWIN: window pictures in shared memory between protected programs, once/if ZDOS has memory protection. Programs get handles, never pointers into ZWIN.
- [ ] EXPLORER: icon positions kept.
- [ ] EXPLORER: selecting with a rectangle.
- [ ] A PE loader for `.EXE` files of Windows.
