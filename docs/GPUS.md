# Graphics Cards

ZDOS draws Direct3D and OpenGL with the graphics card on the metal and BIOS editions, if it has a driver for the card. Without one, all cores of the CPU draw.

## Contents

[Using a card](#using-a-card)  
[GPUTEST](#gputest)  
[Writing a driver](#writing-a-driver)  

---

## Using a card

### Drivers

`VIRTGPU.SYS`, for virtual machines, comes with ZDOS. The drivers for NVIDIA, Radeon, and Intel cards are in the zdos-gpus project; its README lists the cards. It installs a driver into the ZDOS build:

```sh
./install-zdos.sh rdna2                     # in zdos-gpus
zig build                                   # in zdos: the images get it too
```

On a running ZDOS, copy the `.SYS` file and its firmware files to `\SYSTEM\DRIVERS` and restart. To remove a driver, delete its `.SYS` file.

### Is it in use?

The startup messages name each driver that started and its card:

    Drivers: RDNA2.SYS for 1002:1681

The Display page of Settings shows the name of the card, or `No GPU driver: the CPU draws`.

### Resolution and refresh rate

Both are on the Display page of Settings. A new resolution takes a restart unless the driver can switch it, as `VIRTGPU.SYS` does. The refresh rate is there if the driver and the display can change it. The settings in `SYSTEM.CFG` are `RESOLUTION=` and `REFRESH=` ([CONFIG.md](CONFIG.md)).

### What the CPU still draws

Windows and text. Also each part of a 3D picture the driver refuses, such as a texture format the card doesn't have; if there are too many of them, the CPU draws all of the picture.

---

## GPUTEST

Tests a driver on the card itself. It needs no game or other files.

    GPUTEST [-l] [-n FRAMES] [-t SECONDS] [-o FILE] [TEST...]

- `-l`: lists the tests
- `-n FRAMES`: frames of each test in motion, 120 by default
- `-t SECONDS`: how long `hidden` draws, 5 by default
- `-o FILE`: the file for the results, `C:\GPUTEST.TXT` by default

`GPUTEST` runs all tests, `GPUTEST opengl hidden -t 60` two of them. The exit code is 1 if a test failed.

### Tests

- `basic`: states, texture formats, shaders, speed
- `stress`: large buffers, many draws and frames
- `hidden`: objects behind others
- `direct3d`, `opengl`: the GPU against the CPU
- `refresh`: the row and rate of the display
- `memory`: video memory changed by others

What the driver doesn't offer is left out.

### Results

The first lines name the card, its memory, and the features of the driver. Each test ends with `ok` or `FAIL`, after what was wrong:

    basic
      depth: (30, 30) is ffff0000, not ff00ff00
    FAIL depth

Colors are alpha, red, green, and blue in hexadecimal. A failed picture of `direct3d` or `opengl` follows as text, a digit for every fourth pixel: red 4, green 2, and blue 1 added up, a dot for black. `in part by the CPU` means the driver refused a draw, which isn't a failure.

If the computer hangs, the last line of the file names the group of tests that did it.

### Reporting a problem

- `C:\GPUTEST.TXT`
- The name of the card or laptop
- A photo of the startup messages, if the driver didn't start
- A photo of the game, if the tests pass

---

## Writing a driver

A GPU driver is a `.SYS` file ([API.md](API.md#drivers-sys)) that fills in a table of functions, `Gpu` in `src/kernel/gpu.zig`, and registers it with `register_gpu`. The comments there describe each function, the shader instructions, and the formats. `sys/virtgpu.zig` is the example in this tree: every `.zig` file in `sys/` is built as a driver. The drivers in zdos-gpus share `src/common`: the lock, video memory, vertices, and shaders without jumps.

### The screen

A driver with `Feature.screen` sets the resolution itself and gives ZDOS the memory to draw into. The others leave the screen as the firmware set it (`firmware_screen`) and only copy finished pictures to it with `present`.

### Order of work

1. Start the card, or return false from `zdos_driver_init`: ZDOS then goes on without the driver.
2. Buffers and textures, written and read back.
3. `clear`, then `draw` with one triangle.
4. Shaders and all states: `GPUTEST basic`.
5. `present`, then `GPUTEST direct3d opengl`.
6. `beam`, so that pictures change without tearing.

### Fixed functions

Direct3D 7 and OpenGL 1.x mostly draw without a shader: `Draw.program` is 0 and `Draw.fixed` has the texture stages. A driver for a card with shaders sets `Feature.programs` and turns the stages into shaders with `sys/common/gpu/fixed.zig`.

### Refusing a draw

`draw` returns false for what the card can't do, and the CPU draws it. That is right for rare cases, but slow: the picture goes to memory and back.

### Calls and waiting

Functions are called from any task, so a driver has a lock. A wait calls `yield` to let other tasks run, and has a time limit: when the card hangs, `finish` returns false.

### Clients

Each program that draws is a client. When it ends, ZDOS calls `close`, which frees all its buffers, textures, and programs, but not before the card is done with them.

### Adding a test

The sources are in `apps/gputest`:

    apps/gputest.zig      options and the list of tests
    apps/gputest/
      suite.zig           basic
      stress.zig          stress, with frames.zig, scene.zig, and rooms.zig
      hidden.zig          hidden
      direct3d.zig        direct3d
      opengl.zig          opengl
      display.zig         refresh and memory
      report.zig          the screen and the file

A test gets the table of the driver, prints its line, and returns the number of failures. zdos-gpus runs `basic`, `stress`, `direct3d`, and `opengl` without a card, on emulators and models, so these four use only the table.
