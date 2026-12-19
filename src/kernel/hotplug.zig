// USB disks plugged in and pulled out (metal): a task woken by
// the USB interrupt mounts or lets go of their volumes, gives
// new ones letters and says so on the console; serial adapters'
// COM numbers and sound devices too.
const std = @import("std");
const platform = @import("../platform.zig");
const storage = platform.storage;
const tasks = @import("tasks.zig");
const fs = @import("fs.zig");
const con = @import("console.zig");
const usbsound = @import("usbsound.zig");

pub fn start() void {
    if (comptime !@hasDecl(storage, "hotplugStart")) return;
    if (!tasks.active() or tasks.kernelTask(&taskMain, 0, "USB", 20) == null) return;
    if (comptime platform.has_usb_audio) usbsound.start();
    storage.hotplugStart(&wake);
}

var waiters: tasks.WaitQueue = .{}; // the task, for hotplug_news

fn wake() void {
    tasks.wake(&waiters);
}

fn taskMain(_: usize) callconv(.c) noreturn {
    while (true) {
        const seen = storage.hotplug_news.load(.acquire);
        _ = tasks.enterKernel();
        update();
        serialNews();
        soundDevices();
        tasks.leaveKernel();
        _ = tasks.waitObjectSince(&waiters, null, storage.hotplug_news, seen);
        // Sound to start doesn't wait for the debounce:
        _ = tasks.enterKernel();
        soundDevices();
        tasks.leaveKernel();
        // The debounce after a connect; news of a few ports taken together
        _ = tasks.sleep(100);
    }
}

fn soundDevices() void {
    if (comptime platform.has_usb_audio) usbsound.service();
}

fn update() void {
    var changes: [24]storage.HotplugChange = undefined;
    const n = storage.hotplugUpdate(&changes);
    if (n == 0) return;
    fs.volumesChanged();
    for (changes[0..n]) |c| {
        const d = for (fs.drives) |*d| {
            if (d.vol == c.vol) break d;
        } else continue;
        d.checked = std.math.maxInt(u32); // checked again at the next request
        if (d.letter == 0) continue;
        if (con.getCursor().col != 0) con.print("\n");
        if (!c.came) {
            con.printf("USB: {c}: removed\n", .{d.letter});
            continue;
        }
        const info = storage.volumeInfo(c.vol) orelse continue;
        var size_buf: [16]u8 = undefined;
        con.printf("USB: {c}: ({s}, {s})\n", .{ d.letter, info.fs_name, sizeText(info.size, &size_buf) });
    }
}

// "USB: COM3 (FT232R USB UART)", "USB: COM3 removed"
fn serialNews() void {
    if (comptime !platform.has_usb_serial) return;
    const us = platform.usb_serial;
    var news: [8]us.News = undefined;
    for (news[0..us.news(&news)]) |x| {
        if (con.getCursor().col != 0) con.print("\n");
        if (!x.came) {
            con.printf("USB: COM{d} removed\n", .{x.com + 1});
            continue;
        }
        con.printf("USB: COM{d} ({s})\n", .{ x.com + 1, std.mem.sliceTo(&x.name, 0) });
    }
}

// "7.5 GB", "64 MB"
fn sizeText(bytes: u64, buf: *[16]u8) []const u8 {
    const gb = 1024 * 1024 * 1024;
    if (bytes < gb) return std.fmt.bufPrint(buf, "{d} MB", .{bytes / (1024 * 1024)}) catch "";
    const tenths = (bytes * 10 + gb / 2) / gb;
    return std.fmt.bufPrint(buf, "{d}.{d} GB", .{ tenths / 10, tenths % 10 }) catch "";
}
