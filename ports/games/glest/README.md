# Glest

Glest, a strategy game in 3D, as `C:\GAMES\GLEST\GLEST.APP`. It draws with `OPENGL.ZDL`: on the graphics card if ZDOS has a driver for it, otherwise on all the processor's cores. Sound and music go through `OPENAL.ZDL`. GPL 3: a separate program, its license in `docs/COPYING/GPL3.TXT`.

## Building

```sh
ports/games/glest/build.sh             # the game with four factions, all maps, 13 scenarios, and the tutorials
ports/games/glest/build.sh all         # with all factions, tilesets, maps, scenarios, and tutorials
ports/games/glest/build.sh x86_64      # only for x86_64
```

The CPUs are `x86`, `x86_64`, `arm64`, and `riscv64`; all of them when none is given. A single edition can be named too, such as `metal-x86_64`.

The files of the game go into `build/GAMES/GLEST`, the same for all CPUs. The default game takes 324 MB, everything 971 MB. Only the program is in the images and releases; the files come with `install.sh`. In QEMU, `ZDOS_GAMES=GLEST ./run-metal-x86_64.sh` shows them as a drive with a shortcut that starts the game.

The sources and game files come from `ZDOS_PORTS_SRC`:

- `glest/glest-engine`: the sources of the game.
- `glest/glest-data`: its models, textures, maps, and texts. CC BY-SA 3.0.

## Playing

Esc or the Menu button at the top right opens the game's menu: exit, pause, and save.

## Files

- `glest-zdos.patch`: the changes to the game.
- `text.cpp`, `include/FTGL`: texts with FreeType, in place of FTGL.
- `include/GL/glew.h`: the few GLEW names the game needs.

## Not included

- The map editor and the model viewer.
- Right-to-left texts.
