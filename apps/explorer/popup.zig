// Context menus: zdos/popup.zig's in the explorer's look
const ex = @import("../explorer.zig");
const gdi = @import("../zdos/gdi/gdi.zig");
const zwin = @import("../zdos/zwin.zig");
const shared = @import("../zdos/popup.zig");

pub const Item = shared.Item;
pub const Handler = shared.Handler;

var menu: shared.Menu = .{};

pub fn owns(id: u32) bool {
    return menu.owns(id);
}

pub fn isOpen() bool {
    return menu.isOpen();
}

pub fn close() void {
    menu.close();
}

// At x, y on the screen (moved to fit)
pub fn open(list: []const Item, x: i32, y: i32, h: Handler) void {
    const f = ex.ui() orelse return;
    menu.open(.{
        .client = &ex.client,
        .theme = ex.t,
        .scale = ex.s,
        .font = f,
        .bold = ex.font(gdi.Theme.text_size, 600),
        .screen_w = ex.info.width,
        .screen_h = ex.info.height,
    }, list, x, y, h);
}

pub fn event(e: zwin.Event) void {
    menu.event(e);
}
