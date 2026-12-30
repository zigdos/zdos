# Flare

Flare, an action role-playing game with the Empyrean Campaign, as `C:\GAMES\FLARE\FLARE.APP`. It draws on the processor. GPL 3: a separate program, its license in `docs/COPYING/GPL3.TXT`.

## Playing

W, A, S, and D walk, or the mouse does; the game asks at the first start. The mouse buttons attack, and Q, E, R, F, and 1 to 6 use the slots of the action bar. I opens the inventory, P the powers, C the character, and L the log. Esc pauses: settings, keys, and Save & Exit.

Settings and saved games are in `.config\flare` and `.local\share\flare` in the folder of the user.

## Building

```sh
ports/games/flare/build.sh             # all CPUs
ports/games/flare/build.sh x86_64      # only for x86_64
```

The CPUs are `x86`, `x86_64`, `arm64`, and `riscv64`. A single edition can be named too, such as `metal-x86_64`.

The files of the game go into `build/GAMES/FLARE`, the same for all CPUs. They take 625 MB. Only the program is in the images and releases; the files come with `install.sh`. In QEMU, `ZDOS_GAMES=FLARE ./run-metal-x86_64.sh` shows them as a drive with a shortcut that starts the game.

The sources and game files come from `ZDOS_PORTS_SRC`:

- `flare/flare-engine`: the sources of the game.
- `flare/flare-game`: its pictures, sounds, maps, and texts. CC BY-SA 3.0.

## Files

- `flare-zdos.patch`: the changes to the game.
- `image.cpp`, `mixer.cpp`, `text.cpp`: what it needs of SDL_image, SDL_mixer, and SDL_ttf.

## Not included

- Joined letters of Hindi and Thai.
