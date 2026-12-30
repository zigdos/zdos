# Ports

Programs and libraries from elsewhere, built for ZDOS with its SDK (`sdk/`). They sit in folders by kind (`coding/`, `databases/`, `games/`, `graphics/`, `libs/`, `media/`, `network/`, `office/`, `tools/`), one folder per port. A port keeps only what ZDOS needs on top of the original sources (configuration, patches, backends, a library's export table) and one `build.sh`. Details of a port are in its own `README.md` and in the header of its `build.sh`.

## Sources

The original sources stay outside this tree, each in a folder of its own in `$ZDOS_PORTS_SRC` (`$ZDOS_PORTS_SRC/lua`, `$ZDOS_PORTS_SRC/SDL` ...; the folder next to zigdos, `../lua`, when that variable is unset), and are not changed there. Ports that need patches copy the sources into `build/<port>/` and patch the copy. A port's own variable (`LUA_SRC`, `SDL_SRC` ...) moves just that one.

## Building

```sh
ports/<kind>/<port>/build.sh                 # all CPUs
ports/<kind>/<port>/build.sh x86 arm64       # some of them: x86, x86_64, arm64, riscv64
zig build                                    # puts the results onto drive C:
```

A port that needs another one (a program on SDL, a library on zlib) builds it first if it is missing.

## What a `build.sh` does

1. Copies the port's files into the sources, only those that changed and keeping their times, so a rebuild compiles only what changed.
2. Builds with the SDK's `zdos-cc` (see [sdk/README.md](../sdk/README.md#zdos-cc)), with the CPU picked by `--arch=`.
3. Checks that a program is position-independent and turns it into a flat `.APP`.
4. Copies the results into ZDOS's build folders, which `zig build` keeps and puts onto C:.

Ports are built with `-O2`, small tools with `-Os`.

Tools a port's build runs on the build machine (code generators and the like) are compiled with the host's `cc`, not `zdos-cc`. Make passes a `CC=` given on its command line to every sub-make, so such tools need their own step or their own `CC`.

| What                 | Into                        | On ZDOS           |
| -------------------- | --------------------------- | ----------------- |
| programs             | `build/<edition>/APPS_3RD/` | `C:\APPS`         |
| games                | `build/<edition>/GAMES/`    | `C:\GAMES`        |
| files of big games   | `build/GAMES/<NAME>/`       | `C:\GAMES\<NAME>` |
| program folders      | `build/<edition>/PROGRAMS/` | `C:\PROGRAMS`     |
| libraries (`.ZDL`)   | `build/<edition>/LIBS_3RD/` | `C:\LIBS`         |
| data                 | `build/DATA/<NAME>/`        | `C:\DATA\<NAME>`  |
| settings             | `build/<edition>/CONF_3RD/` | `C:\CONF`         |
| headers, libs, stubs | `build/sdk-ports/`          | -                 |

`CONF_3RD`'s `SERVICES.CFG` is not copied: its lines, written by `add_service`, are added to `\CONF\SERVICES.CFG`. A service's own settings go into a folder of its own in `CONF_3RD` (`REDIS\REDIS.CFG`).

`build/sdk-ports/` holds the headers, static libraries and import stubs that other ports build against; `zdos-cc` finds them, and they don't go onto ZDOS.

A program is built once per CPU and goes into every edition of it: x86 into `bios-x86`, x86_64 into `uefi-x86_64` and `metal-x86_64`, arm64 into `uefi-arm64` and `metal-arm64`, riscv64 into `uefi-riscv64` and `metal-riscv64`. Without arguments a port is built for all four.

## A new port

Add a folder under its kind with `build.sh` (sourcing `../../common.sh`, which has the architectures, `zdos-cc` and the install helpers, `shortcut` for the menu's `.LNT` and `icon_png` for its picture, `add_service` for a service; bash 3.2 compatible for macOS) and a short `README.md`. Put its license into `docs/COPYING/`, which every build copies to `C:\DOCS\COPYING`.

## Big games

The program goes into the images and releases like any other. The files of the game and its menu shortcut don't: `build.sh` names them in one line, and only `install.sh` copies them to a disk or USB stick:

```sh
exclude_from_img="GAMES/NAME SYSTEM/Menu/Programs/Games/Name.LNT"
```

The folder of the game has a shortcut of its own with `Dir=.`, which starts it from any drive. `ZDOS_GAMES="NAME ..."` before a run script shows such folders as drives in QEMU.

## Apps outside this tree

An app in a folder beside ZDOS has an `install-zdos.sh`, which builds it if its sources are newer than its last build (`rebuild` in `common.sh`) and copies it into `build/`, for all CPUs or for those (`x86_64`) and the editions (`metal-x86_64`) given. It sources `common.sh`, calls `targets "$@"`, and goes through `$ARCHS`. `./install-apps.sh`, with the same arguments, runs those of all such apps; `--rebuild` builds them in any case, such as after changes in the toolkit of ZDOS. Then `zig build` puts them into the images.
