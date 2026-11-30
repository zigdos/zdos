# Lite XL

`Lite XL` 2.1.8, a text editor written mostly in Lua, as `C:\APPS\LITE.APP` with its data (core, plugins, colors, fonts) in `C:\DATA\LITE` (`build/DATA/LITE`); a shortcut in the menu's Programs\Text editors (its picture `C:\DATA\LITE\lite.png`).

```sh
ports/text/lite/build.sh             # all three CPUs (builds SDL and FreeType first if missing)
ports/text/lite/build.sh x86_64      # one or more: x86, x86_64, arm64
```

Sources, left unchanged:

- Lite XL in `$ZDOS_PORTS_SRC/lite` (`LITE_SRC=...`): copied into `build/lite/tree` (`LITE_BUILD=...`), patched with `lite-zdos.patch`. The version for ZDOS is taken from `meson.build`.
- Lua 5.5's `onelua.c` (`LUA_SRC=...`), with [ports/coding/lua](../../coding/lua/README.md)'s `luaconf-zdos.h`, linked in.
- PCRE2 as Notepad3 ships it (`$ZDOS_PORTS_SRC/Notepad3/scintilla/pcre2/src`, `PCRE2_SRC=...`): 8-bit, Unicode, no JIT, linked in.
- SDL 2 (`SDL2.ZDL`) and FreeType (`FREETYPE.ZDL`) as ZDOS's ports.

## What is ZDOS's

- `program.c`: the header's kind, GUI (EXPLORER opens no console for it), and version, `meson.build`'s.
- `include/SDL3/` and `sdl3-shim.c`: Lite XL is written for SDL 3; these give it SDL 3's names on SDL 2. Its software surface, no renderer. Events become SDL 3's (window events flat, floats for the mouse), a surface's one property in its `userdata`, folders listed with `opendir`.
- `lite-zdos.patch`:
  - `src/main.c`: the data in `..\DATA\LITE` beside the program's folder (set as `MACOS_RESOURCES`, Lite's one data folder setting); `PLATFORM` is `"ZDOS"`, `ARCH` `x86_64-zdos` and so on; `EXEFILE`, the program's whole path, from `programs->program_path` (`argv[0]` is as typed), split at `\`.
  - `src/api/system.c`: `\` between folders.
  - `src/api/process.c`: programs started with `posix_spawnp` (no `fork`), their output through pipes; a `cwd` is ours while it starts; `env` isn't passed; signals go to the task (no process groups).
  - `data/core/common.lua`: both slashes where the separator is `\`, as on Windows.
  - `data/core/init.lua`: the first start in `LITE.APP`'s folder (`C:\APPS`, the menu's) opens `%HOME%`, not the program's folder.
  - `data/core/keymap.lua`, `logview.lua`, `doc/init.lua`: loop variables copied before they change (Lua 5.5 makes them constant).
- `\` between folders in Lua too (`LUA_DIRSEP`, Lite's `PATHSEP`).

## Projects

`LITE FOLDER` opens a folder as the project, `LITE FILE` a file (its folder the project); without either, the last project (Lite's session, `%HOME%\.config\lite-xl`), at the first start `%HOME%`. Ctrl+Shift+C changes it (Ctrl+Shift+O: another, in a new Lite); a shortcut's `Args=` can name one.

## Limits

- Starting programs (`process.start`, plugins that run tools) works on the metal editions only, as the SDK's `posix_spawn`.
- No native plugins (no `dlopen`), no folder watching (the dummy backend: a project's tree is read again when Lite looks).
- Settings in `%HOME%\.config\lite-xl`.
