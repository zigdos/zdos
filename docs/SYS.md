# Drivers

Each `.zig` file in `sys/` when building ZDOS becomes `NAME.SYS` in `\SYSTEM\DRIVERS` (`sdk/linkers/sys-*.ld`), loaded at startup on the metal and BIOS editions (on UEFI only for devices the firmware leaves alone) for the PCI devices its `zdos_driver_ids` names (`drv.any_vendor`: a PCI class; `drv.probe_vendor`: no PCI device, ISA cards on BIOS; `drv.boardId("genet")`: a device of the board's chip, whose properties in the device tree `api.board_property` reads). A driver imports the driver interface as module `drv` (`src/kernel/drv.zig`) and exports:

```zig
export const zdos_driver_ids = [_]drv.PciId{ .{ .vendor = 0x10EC, .device = 0x8139 }, .{ .vendor = 0, .device = 0 } };

export fn zdos_driver_init(api: *const drv.Api, dev: *const drv.Device) callconv(drv.cc) bool {
    // map the registers (api.map_device), set the device up, api.register_net(&card)
}
```

A network card (also one of a board's chip) stays polled unless the driver also calls `api.net_interrupts(&card, dev, &control)`: ZDOS then connects the card's interrupt when the network starts and asks `control` to enable, acknowledge (clear and mask the card's causes, in the interrupt) and rearm (unmask once the frames are taken). For a bridge, a driver gives `api.net_promiscuous(&card, &on)`: ZDOS calls `on` when the card becomes a bridge port, and the card takes every frame from then on. Check `api.slots` first, so the driver still loads on an older ZDOS.

A sound card registers a `drv.SoundCard` (`api.register_sound`) to play and a `drv.SoundInput` (`api.register_sound_input`, after the same check of `api.slots`) to record: both or either. ZDOS polls them and makes one call at a time.

A file system driver names file systems instead of devices (`drv.fsId("ext2")`, or `drv.fs_any` for any partition no other driver reads) and registers a `drv.Fs` table with `api.register_fs`; `sys/common/fscommon.zig` makes that table for a driver shaped as the built-in ones (`sys/ext2.zig`, `sys/zfs.zig`). ZDOS loads it on every edition when a partition no driver reads turns up, then mounts that disk again; one that mounts nothing is unloaded. The file systems ZDOS boots from (FAT, Minix) stay built in.

A driver for a device that holds files but no sectors calls `api.register_volume(&table, state)` for each drive: `state` is what the functions of the `drv.Fs` table get, and `mount` is never called. These functions may wait long, as other drives work meanwhile. `api.unregister_volume(state)` removes the drive again, and `FsVolumeFlag.away` in its `info` says that it can't be reached now. For files of another computer there is TCP: `api.tcp_open`, `tcp_send`, `tcp_receive`, and `tcp_close`.

A driver without a device has `drv.no_device` in its list: ZDOS always starts it, `api.setting` reads its settings from a file in `\CONF`, and it returns false if it has nothing to do. The start is called again when those settings change (`drives->update_network`).

Every `sys/*.zig` becomes a driver, so files a driver imports go in a folder of its own (`sys/rtl8168/phy.zig`, and `sys/common/ether.zig` for the Ethernet of chips).

See [API](API.md#drivers-sys).
