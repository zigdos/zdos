// The window server's group display.
const zdos = @import("zdos.zig");
const abi = @import("abi");

const Error = zdos.Error;
pub const TabInfo = abi.TabInfo;
pub const TabKind = abi.TabKind;
pub const Event = abi.DisplayEvent;
pub const EventKind = abi.DisplayEventKind;

fn api() *const zdos.Api {
    return zdos.table();
}

pub fn claim() Error!void {
    return zdos.check(api().display.claim());
}

// On: new tabs stay behind.
pub fn setHold(on: bool) void {
    api().display.set_hold(on);
}

// The server's memory for its clients; cleared when it ends.
pub fn publish(data: ?*anyopaque) Error!void {
    return zdos.check(api().display.publish(data));
}

// What the server published; null: no server.
pub fn server() ?*anyopaque {
    return api().display.server();
}

// Wakes the server (a request waits).
pub fn notify() void {
    api().display.notify();
}

pub fn tabCount() u32 {
    return api().display.tab_count();
}

pub fn tabInfo(index: u32) Error!TabInfo {
    var info: TabInfo = undefined;
    try zdos.check(api().display.tab_info(index, &info));
    return info;
}

// 0: the text console.
pub fn showTab(id: u32) Error!void {
    return zdos.check(api().display.show_tab(id));
}

pub fn tabPicture(id: u32, pixels: []u32, width: u32, height: u32) Error!void {
    if (pixels.len < @as(usize, width) * height) return error.InvalidArgument;
    return zdos.check(api().display.tab_picture(id, pixels.ptr, width, height));
}

pub fn nextEvent() Error!?Event {
    var e: Event = undefined;
    if (api().display.next_event(&e)) return e;
    if (zdos.lastErrorCode() != .none) return zdos.lastError();
    return null;
}

pub fn programId() u32 {
    return api().display.program_id();
}
