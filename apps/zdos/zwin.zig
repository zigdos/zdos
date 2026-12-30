// The window server's memory shared with its clients, and the client
// side (USER.ZDL is built on it). A client takes a slot; one request
// at a time goes through it, events come back in its ring.
const std = @import("std");
const abi = @import("abi");
const zdos = @import("zdos.zig");
const display = @import("display.zig");
const system = @import("system.zig");
const gdi = @import("gdi/gdi.zig");

pub const magic: u32 = 0x4E49575A; // "ZWIN"
pub const version: u32 = 3;
pub const max_clients = 64;
pub const max_events = 256;
pub const max_title = 120;

pub const Op = struct {
    // x, y, w, h: the client area (-1: chosen); text: the title
    pub const create: u32 = 1;
    pub const destroy: u32 = 2;
    pub const show: u32 = 3; // flags: 1 shown, 0 hidden
    pub const set_title: u32 = 4;
    pub const present: u32 = 5; // x, y, w, h of the client area changed
    pub const surface: u32 = 6; // the picture now (after a size event)
    pub const move: u32 = 7; // x, y, w, h: the client area on the screen
    pub const activate: u32 = 8;
    pub const info: u32 = 9; // the screen and work area (window 0)
    // The clipboard's text (UTF-8): ptr, len from the client's memory
    pub const clip_set: u32 = 10;
    // Into ptr, at most len bytes; the reply's len: all there is
    pub const clip_get: u32 = 11;
    // FOR THE SHELL
    // The windows (WinInfo) into ptr, at most len of them;
    // the reply's len: how many there are
    pub const windows: u32 = 12;
    pub const focus_window: u32 = 13; // window: any client's; restored
    pub const minimize_window: u32 = 14;
    pub const close_window: u32 = 15; // its client gets close
    pub const subscribe: u32 = 16; // windows_changed events from now
    // x: 0 dark, 1 light; y: the DPI; every client gets settings
    pub const set_look: u32 = 17;
    pub const look: u32 = 18; // the reply's x, dpi
    // flags 1: the session's user is text; 0: into ptr, len (reply len)
    pub const session: u32 = 19;
    pub const lock: u32 = 20; // the lock screen (LOGON.APP -l)
    // flags 1: the pointer shown over the client's windows, 0: not
    // (it draws its own: Win32's ShowCursor); the frames keep it.
    // 2 ... 5: resizing's: left-right, up-down, the diagonals \ and /;
    // the others: Client.Pointer
    pub const pointer: u32 = 21;
    // flags 1: the window full screen (no frame, over the panel
    // while active), 0: back; the reply: its new picture, as move's
    pub const fullscreen: u32 = 22;
    // x the owner (another of the client's windows, 0 none): the
    // window stays above it; flags 1 modal: while it is shown the
    // owner takes no clicks and its activation is this window's
    pub const set_owner: u32 = 23;
    // The client area's smallest and largest sizes for the user's
    // resizing (Win32's WM_GETMINMAXINFO): x, y the least, w, h the
    // most, in the window's units; 0 none
    pub const limits: u32 = 24;
    // The client's own pointer picture over its client areas: ptr,
    // len the pixels (u32 0xAARRGGBB, top down, w x h, at most
    // 128 x 128, blended by their alpha), screen pixels at every
    // scale; x, y its point; w 0: none. Shape 8 (Pointer.picture) from then on
    pub const pointer_image: u32 = 25;
    // flags 1: raw_mouse events (the mouse's own movement) while one
    // of the client windows is active; 2: the pointer stays in that
    // window meanwhile; 0: no more
    pub const raw_input: u32 = 26;
    // The window's shape (Win32's window regions): ptr, len the
    // rectangles shown of its frame (Rect: left, top, right, bottom),
    // from the frame's top left, in the window's units; len 0: all.
    // Drawing and the pointer's clicks keep inside them
    pub const shape: u32 = 27;
    // A see-through window (Win32's layered ones): flags Layer's (0:
    // opaque), x its alpha (0-255), y the colour key (0x00RRGGBB);
    // see-through pixels take no clicks
    pub const layered: u32 = 28;
    // The whole picture as a texture of the first GPU: x the handle
    // (bgrx8 or bgra8), w, h the size of the client area. Shown until
    // the next one or a present; bad_request: only present works
    pub const picture: u32 = 29;
    // The pointer to x, y in the client area, in the window's units;
    // bad_request unless the window is active. flags 1: w, h where the
    // client saw it on the screen, movement since then is kept
    pub const pointer_move: u32 = 30;

    // SETTINGS: x the mouse's speed in percent
    // (MOUSESPEED= in ZWIN's variables), 0 none set; the reply's x
    // the speed now
    pub const mouse_speed: u32 = 32;

    // MESSAGES between the session's programs:
    // a program listens on a name, another posts text to it; the
    // listener gets message, reads it, answers; the poster gets
    // message_answer, reads the answer, ends it. Each its client's
    // own, gone when either ends.
    // text: the name ("explorer"); flags 0: no longer
    pub const listen: u32 = 33;
    // text: the name, ptr, len the message; the reply's x its id;
    // not_found: nobody listens
    pub const post: u32 = 34;
    // flags: the id; into ptr, at most len bytes, the listener the
    // message, the poster the answer; the reply's len all there is
    pub const message_read: u32 = 35;
    // The listener's: flags the id, ptr, len the answer
    pub const answer: u32 = 36;
    // The poster's: flags the id, the message forgotten
    pub const message_end: u32 = 37;

    // The window's frame: flags 0 the theme's, 1 light, 2 dark
    pub const frame_look: u32 = 38;

    // DRAG AND DROP: one drag at a time, ZWIN's. The source, while
    // the left button is held on its window: ptr, len the data (UTF-8,
    // Drop's formats), flags the effects allowed | the format << 8;
    // bad_request without the button held or with a drag on. ZWIN
    // follows the pointer, the window under it gets drag_enter,
    // drag_over, drag_leave, drag_drop; the source drag_effect and at
    // the end drag_end. Esc ends it.
    pub const drag_start: u32 = 48;
    // The target's answer to enter or over: flags the effect it takes
    pub const drag_answer: u32 = 49;
    // Into ptr, at most len bytes: the data of the drag or the last drop;
    // the reply's len: all there is, x the format
    pub const drag_data: u32 = 50;
    pub const drag_cancel: u32 = 51; // the source's, the drag ends
};

pub const Layer = struct {
    // the picture's own alpha (0xAARRGGBB, premultiplied, as Win32's
    // UpdateLayeredWindow with AC_SRC_ALPHA)
    pub const pixel_alpha: u32 = 1;
    pub const alpha: u32 = 2; // the whole window's alpha: x
    pub const color_key: u32 = 4; // the pixels of colour y left out
};

pub const Drop = struct {
    // effects, as Windows' DROPEFFECT_*
    pub const copy: u32 = 1;
    pub const move: u32 = 2;
    pub const link: u32 = 4;
    // formats: paths, one per line; text
    pub const files: u32 = 1;
    pub const text: u32 = 2;
    // a drop's target's last answer: the data taken (the source's
    // drag_end waits for it: its temporary files may then go)
    pub const done: u32 = 0x100;
};

pub const Flag = struct {
    pub const popup: u32 = 1; // no frame
    pub const fixed: u32 = 2; // no resizing, no maximize
    pub const bottom: u32 = 4; // under the others (the desktop)
    pub const top: u32 = 8; // over the others (the panel)
    pub const hidden: u32 = 16; // not shown until show
    pub const no_minimize: u32 = 32; // no such button
    pub const no_maximize: u32 = 64; // no such button (and no maximizing)
    // Over all others, alone getting input (logon, lock); while one
    // is shown, new tabs stay behind and Alt+Tab does nothing
    pub const secure: u32 = 128;
    // A program that knows no DPI: its picture in 96 DPI pixels, ZWIN
    // scales it (and the mouse's coordinates) to the screen's
    pub const unaware: u32 = 256;
    // Not on the panel (Windows' tool windows and owned windows)
    pub const no_panel: u32 = 512;
};

pub const Status = struct {
    pub const ok: u32 = 0;
    pub const bad_window: u32 = 1;
    pub const no_memory: u32 = 2;
    pub const bad_request: u32 = 3;
    pub const not_found: u32 = 4; // a message's: nobody listens
};

pub const Request = extern struct {
    op: u32 = 0,
    window: u32 = 0,
    x: i32 = 0,
    y: i32 = 0,
    w: i32 = 0,
    h: i32 = 0,
    flags: u32 = 0,
    text_len: u32 = 0,
    text: [max_title]u8 = undefined,
    ptr: usize = 0,
    len: usize = 0,
};

pub const Reply = extern struct {
    status: u32 = 0,
    window: u32 = 0,
    pixels: usize = 0, // the client area's picture
    width: i32 = 0,
    height: i32 = 0,
    x: i32 = 0, // the client area on the screen
    y: i32 = 0,
    dpi: u32 = 96,
    work: gdi.Rect = .{}, // info: the work area
    len: usize = 0, // info: the pointer's height in pixels (0: unknown)
};

pub const EventKind = struct {
    pub const mouse_move: u32 = 1; // x, y in the client area
    pub const button_down: u32 = 2; // a: 1 left, 2 right, 4 middle; b: mods
    pub const button_up: u32 = 3;
    pub const wheel: u32 = 4; // a: clicks (signed, up positive); b: mods
    pub const key_down: u32 = 5; // a: scan code (set 1), b: mods
    pub const key_up: u32 = 6;
    pub const char: u32 = 7; // a: code point
    // x, y: the new size, a: 1 maximized; ask for the surface, paint
    pub const size: u32 = 8;
    pub const close: u32 = 9; // the close button, Alt+F4
    pub const activate: u32 = 10; // a: 1 active, 0 not
    pub const mouse_leave: u32 = 11;
    pub const windows_changed: u32 = 12; // subscribers: ask for windows
    pub const settings: u32 = 13; // a: 0 dark, 1 light; b: the DPI
    pub const moved: u32 = 14; // x, y: the client area on the screen
    // A message (Op.listen): a its id, b its length; window 0
    pub const message: u32 = 15;
    // A message's answer, to its poster: a the id, b its length
    pub const message_answer: u32 = 16;
    // To subscribers (the shell): the Win key alone, Ctrl+Esc:
    // the start menu opened or closed; window 0
    pub const start_menu: u32 = 17;
    // To a client that asked (Op.raw_input), its window active: the
    // mouse's movement as it came, past the screen's edges (x, y), a
    // its buttons (1 left, 2 right, 4 middle), b the wheel's clicks
    // (signed, up positive)
    pub const raw_mouse: u32 = 18;
    // DRAG AND DROP (Op.drag_start): x, y in the client area; a: the
    // effects allowed | the format << 8; b: mods. Enter and over
    // want a drag_answer; drop: the target takes the data, acts and
    // answers Drop.done
    pub const drag_enter: u32 = 48;
    pub const drag_over: u32 = 49;
    pub const drag_leave: u32 = 50;
    pub const drag_drop: u32 = 51;
    // To the source: a the effect taken (0: none, cancelled)
    pub const drag_end: u32 = 52;
    // To the source: a the target's answer now, b mods
    pub const drag_effect: u32 = 53;
};

pub const WinInfo = extern struct {
    id: u32,
    owner: u32, // its program's id
    state: u32, // WinState bits
    title_len: u32,
    title: [64]u8,
};

pub const WinState = struct {
    pub const active: u32 = 1;
    pub const minimized: u32 = 2;
    pub const visible: u32 = 4;
    pub const normal: u32 = 8; // framed, in the middle layer: the panel's
    // a full-screen program's tab (a space): id is tab_bit | its tab
    pub const tab: u32 = 16;
};

pub const tab_bit: u32 = 0x80000000;

pub const Event = extern struct {
    kind: u32 = 0,
    window: u32 = 0,
    x: i32 = 0,
    y: i32 = 0,
    a: u32 = 0,
    b: u32 = 0,
};

pub const State = struct {
    pub const idle: u32 = 0;
    pub const request: u32 = 1; // the client wrote one
    pub const reply: u32 = 2; // the server answered
};

pub const Slot = extern struct {
    owner: u32 = 0, // its program_id; 0: free
    lock: u32 = 0, // among the client's threads
    state: u32 = State.idle, // futex
    task: u32 = 0, // the client's task: ZWIN's end ends it
    request: Request = .{},
    reply: Reply = .{},
    ev_head: u32 = 0, // the server writes here
    ev_tail: u32 = 0, // the client reads here
    ev_seq: u32 = 0, // futex: one more per event
    ev_lost: u32 = 0,
    events: [max_events]Event = undefined,
};

pub const Shared = extern struct {
    magic: u32 = magic,
    version: u32 = version,
    alive: u32 = 1, // 0: the server is ending
    // ZWIN's task (0: an older one): clients' waits watch its end
    server_task: u32 = 0,
    slots: [max_clients]Slot = @splat(.{}),
    pointer: u32 = 0, // on the screen: x | y << 16
};

// THE CLIENT SIDE

pub const Error = error{ NoServer, NoSlot, BadWindow, OutOfMemory, BadRequest, ServerGone, NotFound };

pub const Window = struct {
    id: u32,
    surface: gdi.Surface,
    x: i32,
    y: i32,
    dpi: u32,
};

pub const Client = struct {
    shared: *Shared,
    slot: *Slot,
    // waitAny's (files.queue_watch): the events' word and ZWIN's
    // end in one sleep; -1 not made yet, -2 none (an older ZDOS)
    queue: i32 = -1,
    // the program's own events (queueEvent), taken before ZWIN's
    own: [8]Event = undefined,
    own_len: usize = 0,
    // poke's: one more each time another thread wakes the waiting one
    pokes: u32 = 0,

    // The client's waiting thread woken from another of its threads
    // (a message posted for it): waitWith returns true
    pub fn poke(self: *Client) void {
        _ = @atomicRmw(u32, &self.pokes, .Add, 1, .release);
        _ = @atomicRmw(u32, &self.slot.ev_seq, .Add, 1, .release);
        _ = system.futexWake(&self.slot.ev_seq, 1) catch {};
    }

    pub fn connect() Error!Client {
        const p = display.server() orelse return error.NoServer;
        const shared: *Shared = @ptrCast(@alignCast(p));
        if (shared.magic != magic or shared.version != version) return error.NoServer;
        const id = display.programId();
        for (&shared.slots) |*s| {
            if (@cmpxchgStrong(u32, &s.owner, 0, id, .seq_cst, .seq_cst) == null) {
                // what an earlier owner left:
                s.lock = 0;
                s.task = system.taskId();
                @atomicStore(u32, &s.state, State.idle, .seq_cst);
                @atomicStore(u32, &s.ev_tail, @atomicLoad(u32, &s.ev_head, .acquire), .release);
                return .{ .shared = shared, .slot = s };
            }
        }
        return error.NoSlot;
    }

    pub fn disconnect(self: *Client) void {
        if (self.queue >= 0) zdos.table().files.close(self.queue);
        self.queue = -2;
        @atomicStore(u32, &self.slot.owner, 0, .seq_cst);
        display.notify();
    }

    // The word that grows with each event (futex: wait while it
    // holds what was read), for waits of the program's own
    pub fn eventWord(self: *const Client) *const u32 {
        return &self.slot.ev_seq;
    }

    // An event waiting to be taken
    pub fn pending(self: *const Client) bool {
        if (self.own_len > 0) return true;
        return @atomicLoad(u32, &self.slot.ev_tail, .acquire) != @atomicLoad(u32, &self.slot.ev_head, .acquire);
    }

    // ZWIN's task, 0 if it doesn't say (an older one)
    pub fn serverTask(self: *const Client) u32 {
        return @atomicLoad(u32, &self.shared.server_task, .acquire);
    }

    fn serverGone(self: *const Client) bool {
        return display.server() != @as(?*anyopaque, self.shared) or @atomicLoad(u32, &self.shared.alive, .seq_cst) == 0;
    }

    // waitAny's queue: the events' word, ZWIN's task; null where
    // ZDOS or ZWIN can't (looked at every 500 ms then)
    fn eventQueue(self: *Client, seq: u32) ?i32 {
        if (self.queue == -2) return null;
        const files = zdos.table().files;
        const futex: abi.QueueWatch = .{ .kind = abi.QueueWatch.futex, .op = abi.QueueOp.modify, .target = @intFromPtr(&self.slot.ev_seq), .value = seq };
        if (self.queue >= 0) {
            var w = futex;
            return if (files.queue_watch(self.queue, @ptrCast(&w), 1)) self.queue else null;
        }
        const server = self.serverTask();
        const q = files.queue_create(0);
        if (server == 0 or q < 0) {
            if (q >= 0) files.close(q);
            self.queue = -2;
            return null;
        }
        var ws = [2]abi.QueueWatch{ futex, .{ .kind = abi.QueueWatch.task, .op = abi.QueueOp.add, .target = server } };
        ws[0].op = abi.QueueOp.add;
        if (!files.queue_watch(q, &ws, 2)) {
            files.close(q);
            self.queue = -2;
            return null;
        }
        self.queue = q;
        return q;
    }

    fn lock(self: *Client) void {
        while (@cmpxchgWeak(u32, &self.slot.lock, 0, 1, .acquire, .monotonic) != null) {
            system.futexWait(&self.slot.lock, 1, 100) catch {};
        }
    }

    fn unlock(self: *Client) void {
        @atomicStore(u32, &self.slot.lock, 0, .release);
        _ = system.futexWake(&self.slot.lock, 1) catch {};
    }

    // One request, its reply
    pub fn call(self: *Client, req: Request) Error!Reply {
        self.lock();
        defer self.unlock();
        const s = self.slot;
        s.request = req;
        @atomicStore(u32, &s.state, State.request, .seq_cst);
        display.notify();
        while (@atomicLoad(u32, &s.state, .seq_cst) != State.reply) {
            if (display.server() != @as(?*anyopaque, self.shared) or @atomicLoad(u32, &self.shared.alive, .seq_cst) == 0) return error.ServerGone;
            system.futexWait(&s.state, State.request, 500) catch {};
        }
        const r = s.reply;
        @atomicStore(u32, &s.state, State.idle, .seq_cst);
        return switch (r.status) {
            Status.ok => r,
            Status.bad_window => error.BadWindow,
            Status.no_memory => error.OutOfMemory,
            Status.not_found => error.NotFound,
            else => error.BadRequest,
        };
    }

    fn withText(req: Request, text: []const u8) Request {
        var r = req;
        const n = @min(text.len, max_title);
        @memcpy(r.text[0..n], text[0..n]);
        r.text_len = @intCast(n);
        return r;
    }

    // The client area w x h at x, y (-1: chosen by the server)
    pub fn create(self: *Client, title: []const u8, x: i32, y: i32, w: i32, h: i32, flags: u32) Error!Window {
        const r = try self.call(withText(.{ .op = Op.create, .x = x, .y = y, .w = w, .h = h, .flags = flags }, title));
        return windowOf(r);
    }

    fn windowOf(r: Reply) Window {
        return .{
            .id = r.window,
            .surface = .{ .pixels = @ptrFromInt(r.pixels), .width = r.width, .height = r.height, .stride = r.width },
            .x = r.x,
            .y = r.y,
            .dpi = r.dpi,
        };
    }

    pub fn destroy(self: *Client, w: *const Window) void {
        _ = self.call(.{ .op = Op.destroy, .window = w.id }) catch {};
    }

    pub fn show(self: *Client, w: *const Window, on: bool) Error!void {
        _ = try self.call(.{ .op = Op.show, .window = w.id, .flags = @intFromBool(on) });
    }

    pub fn setTitle(self: *Client, w: *const Window, title: []const u8) Error!void {
        _ = try self.call(withText(.{ .op = Op.set_title, .window = w.id }, title));
    }

    // Part of the picture changed: shown
    pub fn present(self: *Client, w: *const Window, r: gdi.Rect) Error!void {
        _ = try self.call(.{ .op = Op.present, .window = w.id, .x = r.left, .y = r.top, .w = r.width(), .h = r.height() });
    }

    // The whole picture as a GPU texture (Op.picture)
    pub fn presentGpu(self: *Client, w: *const Window, handle: u32, width: i32, height: i32) Error!void {
        _ = try self.call(.{ .op = Op.picture, .window = w.id, .x = @bitCast(handle), .w = width, .h = height });
    }

    // After a size event: the new picture (the old one is gone)
    pub fn refresh(self: *Client, w: *Window) Error!void {
        w.* = windowOf(try self.call(.{ .op = Op.surface, .window = w.id }));
    }

    // The client area to x, y, w x h on the screen
    pub fn move(self: *Client, w: *Window, x: i32, y: i32, width: i32, height: i32) Error!void {
        w.* = windowOf(try self.call(.{ .op = Op.move, .window = w.id, .x = x, .y = y, .w = width, .h = height }));
    }

    // Full screen or back (the window's picture changes, as move's)
    pub fn setFullscreen(self: *Client, w: *Window, on: bool) Error!void {
        w.* = windowOf(try self.call(.{ .op = Op.fullscreen, .window = w.id, .flags = @intFromBool(on) }));
    }

    pub fn activate(self: *Client, w: *const Window) Error!void {
        _ = try self.call(.{ .op = Op.activate, .window = w.id });
    }

    // Op.limits: the client area's least and most (0: none)
    pub fn setLimits(self: *Client, w: *const Window, min_w: i32, min_h: i32, max_w: i32, max_h: i32) Error!void {
        _ = try self.call(.{ .op = Op.limits, .window = w.id, .x = min_w, .y = min_h, .w = max_w, .h = max_h });
    }

    // Window w owned by owner (0: none), modal or not (Op.set_owner)
    pub fn setOwner(self: *Client, w: *const Window, owner: u32, modal: bool) Error!void {
        _ = try self.call(.{ .op = Op.set_owner, .window = w.id, .x = @intCast(owner), .flags = @intFromBool(modal) });
    }

    // Its frame light or dark whatever the theme; null: the theme's
    pub fn setFrameLook(self: *Client, w: *const Window, dark: ?bool) Error!void {
        _ = try self.call(.{ .op = Op.frame_look, .window = w.id, .flags = if (dark) |d| @as(u32, if (d) 2 else 1) else 0 });
    }

    pub fn windows(self: *Client, out: []WinInfo) Error![]WinInfo {
        const r = try self.call(.{ .op = Op.windows, .ptr = @intFromPtr(out.ptr), .len = out.len });
        return out[0..@min(r.len, out.len)];
    }

    pub fn focusWindow(self: *Client, id: u32) Error!void {
        _ = try self.call(.{ .op = Op.focus_window, .window = id });
    }

    pub fn minimizeWindow(self: *Client, id: u32) Error!void {
        _ = try self.call(.{ .op = Op.minimize_window, .window = id });
    }

    pub fn closeWindow(self: *Client, id: u32) Error!void {
        _ = try self.call(.{ .op = Op.close_window, .window = id });
    }

    pub fn subscribe(self: *Client) Error!void {
        _ = try self.call(.{ .op = Op.subscribe });
    }

    pub fn setLook(self: *Client, light: bool, dpi: u32) Error!void {
        _ = try self.call(.{ .op = Op.set_look, .x = @intFromBool(light), .y = @intCast(dpi) });
    }

    pub fn look(self: *Client) Error!struct { light: bool, dpi: u32 } {
        const r = try self.call(.{ .op = Op.look });
        return .{ .light = r.x != 0, .dpi = r.dpi };
    }

    pub fn setSession(self: *Client, user: []const u8) Error!void {
        _ = try self.call(withText(.{ .op = Op.session, .flags = 1 }, user));
    }

    pub fn getSession(self: *Client, buf: []u8) Error![]u8 {
        const r = try self.call(.{ .op = Op.session, .ptr = @intFromPtr(buf.ptr), .len = buf.len });
        return buf[0..@min(r.len, buf.len)];
    }

    pub fn lockScreen(self: *Client) Error!void {
        _ = try self.call(.{ .op = Op.lock });
    }

    // Op.pointer's shapes: none, the arrow, resizing's; hand: a link's;
    // text: an I-beam; picture: the client's own (setPointerImage);
    // reverse: the arrow mirrored, for a text's left margin
    pub const Pointer = enum(u32) { none = 0, arrow = 1, horizontal = 2, vertical = 3, diagonal = 4, antidiagonal = 5, hand = 6, text = 7, picture = 8, reverse = 9 };

    pub fn setPointer(self: *Client, shape: Pointer) Error!void {
        _ = try self.call(.{ .op = Op.pointer, .flags = @intFromEnum(shape) });
    }

    // raw_mouse events, and the pointer held in the active window
    pub fn holdMouse(self: *Client) Error!void {
        _ = try self.call(.{ .op = Op.raw_input, .flags = 3 });
    }

    // raw_mouse events from now (true) or no more
    pub fn rawMouse(self: *Client, on: bool) Error!void {
        _ = try self.call(.{ .op = Op.raw_input, .flags = @intFromBool(on) });
    }

    // Its movement (events) and the pointer held in the active window
    pub fn setMouse(self: *Client, events: bool, held: bool) Error!void {
        _ = try self.call(.{ .op = Op.raw_input, .flags = @as(u32, @intFromBool(events)) | @as(u32, @intFromBool(held)) << 1 });
    }

    // Where the pointer is on the screen now
    pub fn pointer(self: *const Client) [2]i32 {
        const p = @atomicLoad(u32, &self.shared.pointer, .acquire);
        return .{ @intCast(p & 0xFFFF), @intCast(p >> 16) };
    }

    // The pointer to x, y in the active window w's client area
    pub fn movePointer(self: *Client, w: *const Window, x: i32, y: i32) Error!void {
        const seen = self.pointer();
        _ = try self.call(.{ .op = Op.pointer_move, .window = w.id, .x = x, .y = y, .w = seen[0], .h = seen[1], .flags = 1 });
    }

    // Its own picture as the pointer (Op.pointer_image); empty: none
    pub fn setPointerImage(self: *Client, px: []const u32, w: i32, h: i32, hot_x: i32, hot_y: i32) Error!void {
        _ = try self.call(.{ .op = Op.pointer_image, .x = hot_x, .y = hot_y, .w = w, .h = h, .ptr = @intFromPtr(px.ptr), .len = px.len });
    }

    // Window w's shape: rectangles from its frame's top left (Op.shape);
    // none: the whole frame
    pub fn setShape(self: *Client, w: *const Window, rects: []const gdi.Rect) Error!void {
        _ = try self.call(.{ .op = Op.shape, .window = w.id, .ptr = @intFromPtr(rects.ptr), .len = rects.len });
    }

    // Window w see-through (Op.layered): Layer's flags, alpha, key
    pub fn setLayered(self: *Client, w: *const Window, flags: u32, alpha: u8, key: u32) Error!void {
        _ = try self.call(.{ .op = Op.layered, .window = w.id, .flags = flags, .x = alpha, .y = @bitCast(key) });
    }

    // False: no pointer over this client's client areas
    pub fn showPointer(self: *Client, on: bool) Error!void {
        _ = try self.call(.{ .op = Op.pointer, .flags = @intFromBool(on) });
    }

    pub fn setClipboard(self: *Client, text: []const u8) Error!void {
        _ = try self.call(.{ .op = Op.clip_set, .ptr = @intFromPtr(text.ptr), .len = text.len });
    }

    // Into buf; how long the clipboard's text is (maybe more than buf)
    pub fn getClipboard(self: *Client, buf: []u8) Error!usize {
        return (try self.call(.{ .op = Op.clip_get, .ptr = @intFromPtr(buf.ptr), .len = buf.len })).len;
    }

    // The speed in percent (10-1000) set if not 0; the speed now
    pub fn mouseSpeed(self: *Client, percent: u32) Error!u32 {
        const r = try self.call(.{ .op = Op.mouse_speed, .x = @intCast(percent) });
        return @intCast(r.x);
    }

    // MESSAGES (Op.listen): on name from now (empty: no longer)
    pub fn listen(self: *Client, name: []const u8) Error!void {
        _ = try self.call(withText(.{ .op = Op.listen, .flags = @intFromBool(name.len > 0) }, name));
    }

    // To name's listener: its id (the answer comes as message_answer);
    // NotFound: nobody listens
    pub fn postMessage(self: *Client, name: []const u8, data: []const u8) Error!u32 {
        const r = try self.call(withText(.{ .op = Op.post, .ptr = @intFromPtr(data.ptr), .len = data.len }, name));
        return @intCast(r.x);
    }

    // A message (the listener) or its answer (the poster) into buf:
    // cut to it (the event's b says how long it is)
    pub fn readMessage(self: *Client, id: u32, buf: []u8) Error![]u8 {
        const r = try self.call(.{ .op = Op.message_read, .flags = id, .ptr = @intFromPtr(buf.ptr), .len = buf.len });
        return buf[0..@min(r.len, buf.len)];
    }

    pub fn answerMessage(self: *Client, id: u32, data: []const u8) void {
        _ = self.call(.{ .op = Op.answer, .flags = id, .ptr = @intFromPtr(data.ptr), .len = data.len }) catch {};
    }

    pub fn endMessage(self: *Client, id: u32) void {
        _ = self.call(.{ .op = Op.message_end, .flags = id }) catch {};
    }

    // DRAG AND DROP (Op.drag_start): data from window w, the left
    // button held on it; effects Drop's, format Drop.files or .text
    pub fn dragStart(self: *Client, w: u32, data: []const u8, effects: u32, format: u32) Error!void {
        _ = try self.call(.{ .op = Op.drag_start, .window = w, .ptr = @intFromPtr(data.ptr), .len = data.len, .flags = effects | format << 8 });
    }

    pub fn dragAnswer(self: *Client, w: u32, effect: u32) void {
        _ = self.call(.{ .op = Op.drag_answer, .window = w, .flags = effect }) catch {};
    }

    // After a drop on window w: its data taken (Drop.done)
    pub fn dragDone(self: *Client, w: u32) void {
        self.dragAnswer(w, Drop.done);
    }

    pub fn dragCancel(self: *Client) void {
        _ = self.call(.{ .op = Op.drag_cancel }) catch {};
    }

    // The drag's data, allocated (free it); null: none
    pub fn dragData(self: *Client, a: std.mem.Allocator) ?struct { data: []u8, format: u32 } {
        var buf = a.alloc(u8, 4096) catch return null;
        while (true) {
            const r = self.call(.{ .op = Op.drag_data, .ptr = @intFromPtr(buf.ptr), .len = buf.len }) catch {
                a.free(buf);
                return null;
            };
            if (r.len <= buf.len) {
                defer a.free(buf);
                const out = a.dupe(u8, buf[0..r.len]) catch return null;
                return .{ .data = out, .format = @intCast(r.x) };
            }
            a.free(buf);
            buf = a.alloc(u8, r.len) catch return null;
        }
    }

    // The screen's work area, its DPI
    pub fn info(self: *Client) Error!Reply {
        return self.call(.{ .op = Op.info });
    }

    // An event of the program's own, as if from ZWIN (for the
    // kit's edit menu: its command as keys); false: no room
    pub fn queueEvent(self: *Client, e: Event) bool {
        if (self.own_len == self.own.len) return false;
        self.own[self.own_len] = e;
        self.own_len += 1;
        return true;
    }

    pub fn nextEvent(self: *Client) ?Event {
        if (self.own_len > 0) {
            const e = self.own[0];
            std.mem.copyForwards(Event, self.own[0 .. self.own_len - 1], self.own[1..self.own_len]);
            self.own_len -= 1;
            return e;
        }
        const s = self.slot;
        const tail = @atomicLoad(u32, &s.ev_tail, .acquire);
        if (tail == @atomicLoad(u32, &s.ev_head, .acquire)) return null;
        const e = s.events[tail % max_events];
        @atomicStore(u32, &s.ev_tail, tail +% 1, .release);
        return e;
    }

    // Whether an event waits, after at most ms (null: no limit);
    // none is taken
    pub fn waitAny(self: *Client, ms: ?u32) Error!bool {
        return self.waitWith(ms, &.{}, &.{});
    }

    // At most ms (null: no limit): an event, or one of handles
    // ready (their QueueChange: handle, events; op and data not
    // needed), or one of tasks ended; false when the time ran out.
    // One sleep for them all, ZWIN's end too (files.queue_watch);
    // without it (an older ZDOS) looked at every 15 ms, or 500 ms
    // with nothing but the events
    pub fn waitWith(self: *Client, ms: ?u32, handles: []const abi.QueueChange, tasks: []const u32) Error!bool {
        const s = self.slot;
        const files = zdos.table().files;
        const start = zdos.millis();
        const pokes = @atomicLoad(u32, &self.pokes, .acquire);
        while (true) {
            const seq = @atomicLoad(u32, &s.ev_seq, .acquire);
            if (self.own_len > 0) return true;
            if (@atomicLoad(u32, &self.pokes, .acquire) != pokes) return true;
            if (@atomicLoad(u32, &s.ev_tail, .acquire) != @atomicLoad(u32, &s.ev_head, .acquire)) return true;
            if (self.serverGone()) return error.ServerGone;
            var left: ?u32 = null;
            if (ms) |limit| {
                const spent = zdos.millis() - start;
                if (spent >= limit) return false;
                left = @intCast(limit - spent);
            }
            const timeout: i32 = if (left) |l| @intCast(@min(l, std.math.maxInt(i32))) else -1;
            var out: [8]abi.QueueEvent = undefined;
            if (handles.len == 0 and tasks.len == 0) {
                if (self.eventQueue(seq)) |q| {
                    if (files.queue_events(q, null, 0, &out, out.len, timeout) < 0) system.futexWait(&s.ev_seq, seq, 15) catch {};
                } else system.futexWait(&s.ev_seq, seq, @min(left orelse 500, 500)) catch {};
                continue;
            }
            // a queue of this wait's own, with the caller's:
            if (self.waitOnce(seq, handles, tasks, timeout, &out)) |got| {
                if (got) return true;
            } else {
                system.futexWait(&s.ev_seq, seq, @min(left orelse 15, 15)) catch {};
                for (tasks) |t| if (system.taskEnded(t) != null) return true;
                if (handles.len > 0) {
                    var fds: [16]abi.PollFd = undefined;
                    const n = @min(handles.len, fds.len);
                    for (handles[0..n], 0..) |h, i| fds[i] = .{ .handle = h.handle, .events = @truncate(h.events) };
                    if (files.poll(&fds, @intCast(n), 0) > 0) return true;
                }
            }
        }
    }

    // One sleep on a queue of the events' word, ZWIN's task, the handles
    // and the tasks: true something of the caller's is ready, false
    // (the events or the time: looked at again), null: no queue
    fn waitOnce(self: *Client, seq: u32, handles: []const abi.QueueChange, tasks: []const u32, timeout: i32, out: *[8]abi.QueueEvent) ?bool {
        const files = zdos.table().files;
        const q = files.queue_create(0);
        if (q < 0) return null;
        defer files.close(q);
        var ws: [18]abi.QueueWatch = undefined;
        ws[0] = .{ .kind = abi.QueueWatch.futex, .op = abi.QueueOp.add, .target = @intFromPtr(&self.slot.ev_seq), .value = seq, .data = 0 };
        var n: u32 = 1;
        const server = self.serverTask();
        if (server != 0) {
            ws[n] = .{ .kind = abi.QueueWatch.task, .op = abi.QueueOp.add, .target = server, .data = 0 };
            n += 1;
        }
        for (tasks) |t| {
            if (n == ws.len) break;
            ws[n] = .{ .kind = abi.QueueWatch.task, .op = abi.QueueOp.add, .target = t, .data = 1 };
            n += 1;
        }
        if (!files.queue_watch(q, &ws, n)) return null;
        var chs: [16]abi.QueueChange = undefined;
        const m = @min(handles.len, chs.len);
        for (handles[0..m], 0..) |h, i| chs[i] = .{ .handle = h.handle, .op = abi.QueueOp.add, .events = h.events, .data = 1 };
        const got = files.queue_events(q, &chs, @intCast(m), out, out.len, timeout);
        if (got < 0) return null;
        for (out[0..@intCast(got)]) |e| if (e.data == 1) return true;
        return false;
    }

    // An event, waiting at most ms (null: no limit)
    pub fn waitEvent(self: *Client, ms: ?u32) Error!?Event {
        const start = zdos.millis();
        while (true) {
            if (self.nextEvent()) |e| return e;
            var left: ?u32 = null;
            if (ms) |limit| {
                const spent = zdos.millis() - start;
                if (spent >= limit) return null;
                left = @intCast(limit - spent);
            }
            // asleep until an event, the time, or ZWIN's end:
            if (!try self.waitAny(left)) return null;
        }
    }
};

// THE SERVER SIDE: an event into a client's ring
pub fn post(s: *Slot, e: Event) void {
    const head = @atomicLoad(u32, &s.ev_head, .acquire);
    if (head -% @atomicLoad(u32, &s.ev_tail, .acquire) >= max_events) {
        s.ev_lost +%= 1;
        return;
    }
    s.events[head % max_events] = e;
    @atomicStore(u32, &s.ev_head, head +% 1, .release);
    _ = @atomicRmw(u32, &s.ev_seq, .Add, 1, .release);
    _ = system.futexWake(&s.ev_seq, 1) catch {};
}
