// ZFS.SYS: ZFS pools on one disk, read and write (sys/zfs/)
const drv = @import("drv");
const fscommon = @import("common/fscommon.zig");
const zfs = @import("zfs/zfs_driver.zig");

export const zdos_driver_ids = [_]drv.PciId{
    drv.fsId("ZFS"),
    .{ .vendor = 0, .device = 0 },
};

const glue = fscommon.Glue(zfs, drv.FsVolumeFlag.unix_names | drv.FsVolumeFlag.owners);

export fn zdos_driver_init(api: *const drv.Api, dev: *const drv.Device) callconv(drv.cc) bool {
    return glue.start(api, dev);
}
