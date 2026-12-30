# FTEQW

FTEQW, an engine for Quake and games made from it, as `C:\GAMES\FTEQW\FTEQW.APP`. It draws with `OPENGL.ZDL`. GPL 2: a separate program, its license in `docs/COPYING/GPL2.TXT`.

## Building

```sh
ports/games/fteqw/build.sh                # the engine, LibreQuake, and Counter-Strike
ports/games/fteqw/build.sh quake          # the engine and LibreQuake
ports/games/fteqw/build.sh x86_64 cs      # only for x86_64
```

The CPUs are `x86`, `x86_64`, `arm64`, and `riscv64`; all of them when none is given. A single edition can be named too, such as `metal-x86_64`.

The games go into `build/GAMES`, the same for all CPUs. Only the engine is in the images and releases; the games are too big and come with `install.sh`. In QEMU, `ZDOS_GAMES="QUAKE CSTRIKE" ./run-metal-x86_64.sh` shows them as drives, each with a shortcut that starts the game.

The sources and game files come from `ZDOS_PORTS_SRC`:

- `quake/fteqw`: the engine.
- `quake/librequake.zip`: LibreQuake.
- `CS/csv15full.exe`, `CS/tacticalretreat`: Counter-Strike 1.5 and the free game code for it.
- `CS/REWise` or `CS/rewize` ([get rewize here](https://github.com/zigdos/rewize)): the program that unpacks `csv15full.exe`. One of them is needed, built for the host system as `build/rewise` in its folder.
- `CS/maps`: more Counter-Strike maps, as ZIP files or `.bsp`. They are optional.

## Playing

- LibreQuake: Solo, New Game. Esc opens the menu.
- Counter-Strike: create a LAN game, then the number keys choose a team, a class, and weapons. Quick Start does nothing. Bots fill the map up to 7 players: `bot_minClients 12` in the console (the `~` key) changes it, `-1` turns them off. A map holds as many as its Max. Players. `bots.py` takes most of their team chat out of the game code: only the bomb and "Stop shooting me!" are left, at most every 15 seconds.

Most Counter-Strike maps use Half-Life's textures and sounds, which `csv15full.exe` doesn't have. `standins.py` draws plain textures, blood, and broken pieces in their place; the sounds are left out. It also writes the menu texts Half-Life would bring. With Half-Life's `valve` folder in `CS/halflife`, its own files are installed instead.

## Other games

Each game has a folder of its own on any drive:

    C:\GAMES\FTEQW\FTEQW.APP -quake -basedir D:\GAMES\QUAKE

## Not included

- MP3 music.
- Encrypted connections (HTTPS, DTLS).
- Vulkan and Direct3D drawing.
