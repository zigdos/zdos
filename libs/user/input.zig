// KEYS AND THE POINTER as programs ask about them: the keys' state,
// the US layout's characters, the cursor, the last message's place
// and time, the display's one mode. What ZWIN doesn't give a program
// answers as Windows does when refused: hooks never called, input not
// injected, hot keys never pressed, no raw input, no other modes.
const std = @import("std");
const zdos = @import("zdos");
const core = @import("../user.zig");
const screen = @import("screen.zig");
const w = zdos.win32;
const zwin = zdos.zwin;
const cc = w.cc;
const HWND = w.HWND;
const HANDLE = w.HANDLE;
const BOOL = w.BOOL;
const UINT = w.UINT;
const DWORD = w.DWORD;

// KEYS

pub fn GetKeyboardState(out: ?*[256]u8) callconv(cc) BOOL {
    const o = out orelse return 0;
    for (o, 0..) |*b, i| {
        b.* = 0;
        if (core.keys_down[i]) b.* |= 0x80;
        if (core.toggled[i]) b.* |= 1;
    }
    // the buttons as their keys (VK_LBUTTON 1, RBUTTON 2, MBUTTON 4):
    if (core.buttons & 1 != 0) o[1] |= 0x80;
    if (core.buttons & 2 != 0) o[2] |= 0x80;
    if (core.buttons & 4 != 0) o[4] |= 0x80;
    return 1;
}

pub fn SetKeyboardState(_: ?*const [256]u8) callconv(cc) BOOL {
    return 1;
}

// US English
const us_layout: usize = 0x04090409;

pub fn GetKeyboardLayout(_: DWORD) callconv(cc) usize {
    return us_layout;
}

pub fn GetKeyboardLayoutList(n: i32, out: ?[*]usize) callconv(cc) i32 {
    if (n > 0) if (out) |o| {
        o[0] = us_layout;
    };
    return 1;
}

pub fn ActivateKeyboardLayout(_: usize, _: UINT) callconv(cc) usize {
    return us_layout;
}

pub fn GetKeyboardLayoutNameW(out: ?[*]u16) callconv(cc) BOOL {
    const o = out orelse return 0;
    for ("00000409", 0..) |c, i| o[i] = c;
    o[8] = 0;
    return 1;
}

pub fn GetKeyboardLayoutNameA(out: ?[*]u8) callconv(cc) BOOL {
    const o = out orelse return 0;
    @memcpy(o[0..9], "00000409\x00");
    return 1;
}

// Any layout asked for: the one there is (Windows' substitute)
pub fn LoadKeyboardLayoutW(name: ?[*:0]const u16, _: UINT) callconv(cc) usize {
    if (name == null) return 0;
    return us_layout;
}

pub fn LoadKeyboardLayoutA(name: ?[*:0]const u8, _: UINT) callconv(cc) usize {
    if (name == null) return 0;
    return us_layout;
}

// The one layout stays
pub fn UnloadKeyboardLayout(h: usize) callconv(cc) BOOL {
    return @intFromBool(h == us_layout);
}

// A 101/102-key keyboard: its type, subtype, function keys
pub fn GetKeyboardType(which: i32) callconv(cc) i32 {
    return switch (which) {
        0 => 4,
        1 => 0,
        2 => 12,
        else => 0,
    };
}

// A key's character on the US layout, shifted or not (0: none)
fn charOf(vk: UINT, shift: bool, caps: bool) u16 {
    const shifted = "!@#$%^&*()";
    return switch (vk) {
        'A'...'Z' => if (shift != caps) @intCast(vk) else @intCast(vk + 32),
        '0'...'9' => if (shift) shifted[if (vk == '0') 9 else vk - '1'] else @intCast(vk),
        0x20 => ' ',
        0x0D => '\r',
        0x08 => 8,
        0x09 => '\t',
        0x1B => 0x1B,
        0xBA => if (shift) ':' else ';',
        0xBB => if (shift) '+' else '=',
        0xBC => if (shift) '<' else ',',
        0xBD => if (shift) '_' else '-',
        0xBE => if (shift) '>' else '.',
        0xBF => if (shift) '?' else '/',
        0xC0 => if (shift) '~' else '`',
        0xDB => if (shift) '{' else '[',
        0xDC => if (shift) '|' else '\\',
        0xDD => if (shift) '}' else ']',
        0xDE => if (shift) '"' else '\'',
        0x60...0x69 => @intCast('0' + vk - 0x60),
        0x6A => '*',
        0x6B => '+',
        0x6D => '-',
        0x6E => '.',
        0x6F => '/',
        else => 0,
    };
}

pub fn ToUnicode(vk: UINT, _: UINT, state: ?*const [256]u8, out: ?[*]u16, n: i32, _: UINT) callconv(cc) i32 {
    const st = state orelse return 0;
    const o = out orelse return 0;
    if (n <= 0) return 0;
    if (st[0x11] & 0x80 != 0 and st[0x12] & 0x80 == 0) {
        // Ctrl with a letter: its control character:
        if (vk >= 'A' and vk <= 'Z') {
            o[0] = @intCast(vk - 'A' + 1);
            return 1;
        }
        return 0;
    }
    const c = charOf(vk, st[0x10] & 0x80 != 0, st[0x14] & 1 != 0);
    if (c == 0) return 0;
    o[0] = c;
    if (n > 1) o[1] = 0;
    return 1;
}

pub fn ToUnicodeEx(vk: UINT, scan: UINT, state: ?*const [256]u8, out: ?[*]u16, n: i32, flags: UINT, _: usize) callconv(cc) i32 {
    return ToUnicode(vk, scan, state, out, n, flags);
}

pub fn ToAscii(vk: UINT, scan: UINT, state: ?*const [256]u8, out: ?*u16, flags: UINT) callconv(cc) i32 {
    var buf: [2]u16 = undefined;
    const r = ToUnicode(vk, scan, state, &buf, 2, flags);
    if (r > 0) if (out) |o| {
        o.* = buf[0] & 0xFF;
    };
    return r;
}

// A character's key: the virtual key, shift in the high byte (-1: none)
pub fn VkKeyScanW(ch: u16) callconv(cc) i16 {
    var vk: UINT = 1;
    while (vk < 0xFF) : (vk += 1) {
        if (charOf(vk, false, false) == ch) return @intCast(vk);
        if (charOf(vk, true, false) == ch) return @intCast(vk | 0x100);
    }
    return -1;
}

pub fn VkKeyScanA(ch: u8) callconv(cc) i16 {
    return VkKeyScanW(ch);
}

// THE EX FORMS: the one layout, whichever is named

pub fn VkKeyScanExW(ch: u16, _: usize) callconv(cc) i16 {
    return VkKeyScanW(ch);
}

pub fn VkKeyScanExA(ch: u8, _: usize) callconv(cc) i16 {
    return VkKeyScanW(ch);
}

pub fn ToAsciiEx(vk: UINT, scan: UINT, state: ?*const [256]u8, out: ?*u16, flags: UINT, _: usize) callconv(cc) i32 {
    return ToAscii(vk, scan, state, out, flags);
}

pub fn MapVirtualKeyExW(code: UINT, kind: UINT, _: usize) callconv(cc) UINT {
    return screen.MapVirtualKeyW(code, kind);
}

pub fn MapVirtualKeyExA(code: UINT, kind: UINT, _: usize) callconv(cc) UINT {
    return screen.MapVirtualKeyA(code, kind);
}

pub fn GetKeyNameTextA(lp: i32, out: ?[*]u8, n: i32) callconv(cc) i32 {
    const o = out orelse return 0;
    if (n <= 1) return 0;
    var wide: [32]u16 = undefined;
    const k: usize = @intCast(GetKeyNameTextW(lp, &wide, wide.len));
    // the names are ASCII:
    const len = @min(k, @as(usize, @intCast(n - 1)));
    for (wide[0..len], 0..) |c, i| o[i] = @truncate(c);
    o[len] = 0;
    return @intCast(len);
}

pub fn GetKeyNameTextW(lp: i32, out: ?[*]u16, n: i32) callconv(cc) i32 {
    const o = out orelse return 0;
    if (n <= 1) return 0;
    const scan: u16 = @intCast((lp >> 16) & 0x1FF);
    const vk = w.virtualKey(if (scan & 0x100 != 0) 0xE000 | (scan & 0xFF) else scan);
    var buf: [16]u8 = undefined;
    const name: []const u8 = switch (vk) {
        0x08 => "Backspace",
        0x09 => "Tab",
        0x0D => "Enter",
        0x10 => "Shift",
        0x11 => "Ctrl",
        0x12 => "Alt",
        0x1B => "Esc",
        0x20 => "Space",
        0x2E => "Delete",
        0x2D => "Insert",
        0x24 => "Home",
        0x23 => "End",
        0x21 => "Page Up",
        0x22 => "Page Down",
        0x25 => "Left",
        0x26 => "Up",
        0x27 => "Right",
        0x28 => "Down",
        0x70...0x87 => std.fmt.bufPrint(&buf, "F{d}", .{vk - 0x6F}) catch "",
        else => blk: {
            const c = charOf(vk, true, false);
            if (c == 0) break :blk "";
            buf[0] = @intCast(c);
            break :blk buf[0..1];
        },
    };
    var k: usize = 0;
    for (name) |c| {
        if (k + 1 >= n) break;
        o[k] = c;
        k += 1;
    }
    o[k] = 0;
    return @intCast(k);
}

// THE LAST MESSAGE

pub fn GetMessagePos() callconv(cc) DWORD {
    return @as(u32, @as(u16, @bitCast(@as(i16, @truncate(core.last_pt.x))))) | @as(u32, @as(u16, @bitCast(@as(i16, @truncate(core.last_pt.y))))) << 16;
}

pub fn GetMessageTime() callconv(cc) i32 {
    return @bitCast(core.last_time);
}

var double_click: UINT = 500;

pub fn GetDoubleClickTime() callconv(cc) UINT {
    return double_click;
}

pub fn SetDoubleClickTime(ms: UINT) callconv(cc) BOOL {
    double_click = if (ms == 0) 500 else ms;
    return 1;
}

pub fn GetInputState() callconv(cc) BOOL {
    return 0;
}

pub fn GetQueueStatus(_: UINT) callconv(cc) DWORD {
    return 0;
}

const LASTINPUTINFO = zdos.user_api.LASTINPUTINFO;

pub fn GetLastInputInfo(p: ?*LASTINPUTINFO) callconv(cc) BOOL {
    (p orelse return 0).dwTime = core.last_time;
    return 1;
}

// INPUT FROM PROGRAMS, HOOKS, HOT KEYS, RAW INPUT: refused

pub fn SendInput(_: UINT, _: ?*const anyopaque, _: i32) callconv(cc) UINT {
    return 0;
}

// As SendInput: not injected
pub fn keybd_event(_: u8, _: u8, _: DWORD, _: usize) callconv(cc) void {}

pub fn mouse_event(_: DWORD, _: DWORD, _: DWORD, _: DWORD, _: usize) callconv(cc) void {}

pub fn BlockInput(_: BOOL) callconv(cc) BOOL {
    return 0;
}

// A handle, never called: programs that check it go on
pub fn SetWindowsHookExW(_: i32, _: ?*const anyopaque, _: HANDLE, _: DWORD) callconv(cc) HANDLE {
    return 0x484B; // "HK"
}

pub fn SetWindowsHookExA(id: i32, p: ?*const anyopaque, m: HANDLE, t: DWORD) callconv(cc) HANDLE {
    return SetWindowsHookExW(id, p, m, t);
}

pub fn UnhookWindowsHookEx(_: HANDLE) callconv(cc) BOOL {
    return 1;
}

pub fn CallNextHookEx(_: HANDLE, _: i32, _: usize, _: isize) callconv(cc) isize {
    return 0;
}

pub fn RegisterHotKey(_: HWND, _: i32, _: UINT, _: UINT) callconv(cc) BOOL {
    return 1;
}

pub fn UnregisterHotKey(_: HWND, _: i32) callconv(cc) BOOL {
    return 1;
}

// RAW INPUT (WM_INPUT), as Windows': the mouse's own movement
// (raw_mouse from ZWIN, on past the screen's edges, for mouse look)
// and the keys, for the windows that registered them.
// The last 64 records kept: a WM_INPUT's handle finds its record
// while it is among them

const RAWINPUTDEVICE = extern struct { usUsagePage: u16, usUsage: u16, dwFlags: DWORD, hwndTarget: HWND };
const RAWINPUTDEVICELIST = extern struct { hDevice: HANDLE, dwType: DWORD };
const RAWINPUTHEADER = extern struct { dwType: DWORD, dwSize: DWORD, hDevice: HANDLE, wParam: usize };
const RAWMOUSE = extern struct { usFlags: u16 = 0, pad: u16 = 0, usButtonFlags: u16 = 0, usButtonData: u16 = 0, ulRawButtons: u32 = 0, lLastX: i32 = 0, lLastY: i32 = 0, ulExtraInformation: u32 = 0 };
const RAWKEYBOARD = extern struct { MakeCode: u16, Flags: u16, Reserved: u16 = 0, VKey: u16, Message: UINT, ExtraInformation: u32 = 0 };
const RAWINPUT = extern struct { header: RAWINPUTHEADER, data: extern union { mouse: RAWMOUSE, keyboard: RAWKEYBOARD } };

const RIM_TYPEMOUSE = 0;
const RIM_TYPEKEYBOARD = 1;
const RIDEV_REMOVE = 0x1;
const RID_INPUT = 0x10000003;
const RID_HEADER = 0x10000005;
const WM_INPUT = 0x00FF;
const mouse_device: HANDLE = 0x10001;
const keyboard_device: HANDLE = 0x10002;
const handle_tag: usize = 0x52490000;

const Reg = struct { flags: DWORD, target: HWND };
var mouse_reg: ?Reg = null;
var keyboard_reg: ?Reg = null;
var ring: [64]RAWINPUT = undefined;
var next: u32 = 0; // records made
var taken: u32 = 0; // the first GetRawInputBuffer hasn't given
var raw_buttons: u32 = 0;

pub fn RegisterRawInputDevices(list: ?*const anyopaque, n: UINT, size: UINT) callconv(cc) BOOL {
    const l: [*]const RAWINPUTDEVICE = @ptrCast(@alignCast(list orelse return 0));
    if (size != @sizeOf(RAWINPUTDEVICE)) return 0;
    for (l[0..n]) |d| {
        if (d.usUsagePage != 1) continue; // generic desktop only
        const reg: ?Reg = if (d.dwFlags & RIDEV_REMOVE != 0) null else .{ .flags = d.dwFlags, .target = d.hwndTarget };
        switch (d.usUsage) {
            2 => mouse_reg = reg,
            6 => keyboard_reg = reg,
            else => {},
        }
    }
    rawSwitch();
    return 1;
}

// ZWIN's raw_mouse while the program or DINPUT.ZDL wants it
fn rawSwitch() void {
    if (core.ensure()) core.client.setMouse(mouse_reg != null or sink_mouse, clip != null) catch {};
}

// DINPUT.ZDL's sink: every key and the mouse's own movement
var sink: ?zdos.user_api.InputSink = null;
var sink_mouse = false;

pub fn zdos_user_input_sink(to: ?zdos.user_api.InputSink, mouse: BOOL) callconv(cc) void {
    sink = to;
    const m = to != null and mouse != 0;
    if (m == sink_mouse) return;
    sink_mouse = m;
    rawSwitch();
}

pub fn sinkKey(code: u32, down: bool) void {
    if (sink) |f| f(0, code, @intFromBool(down), 0, 0);
}

pub fn sinkMouse(e: zwin.Event) void {
    if (sink) |f| f(1, e.a, e.x, e.y, @bitCast(e.b));
}

pub fn GetRegisteredRawInputDevices(out_p: ?*anyopaque, n: *UINT, size: UINT) callconv(cc) UINT {
    const out: ?[*]RAWINPUTDEVICE = @ptrCast(@alignCast(out_p));
    if (size != @sizeOf(RAWINPUTDEVICE)) return std.math.maxInt(UINT);
    var list: [2]RAWINPUTDEVICE = undefined;
    var k: UINT = 0;
    if (mouse_reg) |r| {
        list[k] = .{ .usUsagePage = 1, .usUsage = 2, .dwFlags = r.flags, .hwndTarget = r.target };
        k += 1;
    }
    if (keyboard_reg) |r| {
        list[k] = .{ .usUsagePage = 1, .usUsage = 6, .dwFlags = r.flags, .hwndTarget = r.target };
        k += 1;
    }
    const o = out orelse {
        n.* = k;
        return 0;
    };
    if (n.* < k) {
        n.* = k;
        return std.math.maxInt(UINT);
    }
    @memcpy(o[0..k], list[0..k]);
    return k;
}

// The mouse and the keyboard
pub fn GetRawInputDeviceList(out_p: ?*anyopaque, n: *UINT, size: UINT) callconv(cc) UINT {
    const out: ?[*]RAWINPUTDEVICELIST = @ptrCast(@alignCast(out_p));
    if (size != @sizeOf(RAWINPUTDEVICELIST)) return std.math.maxInt(UINT);
    const o = out orelse {
        n.* = 2;
        return 0;
    };
    if (n.* < 2) {
        n.* = 2;
        return std.math.maxInt(UINT);
    }
    o[0] = .{ .hDevice = mouse_device, .dwType = RIM_TYPEMOUSE };
    o[1] = .{ .hDevice = keyboard_device, .dwType = RIM_TYPEKEYBOARD };
    return 2;
}

// The mouse's and the keyboard's names and RID_DEVICE_INFO
const RIDI_PREPARSEDDATA = 0x20000005;
const RIDI_DEVICENAME = 0x20000007;
const RIDI_DEVICEINFO = 0x2000000b;
const mouse_name = "\\\\?\\ZDOS#Mouse#0#{378de44c-56ef-11d1-bc8c-00a0c91405dd}";
const keyboard_name = "\\\\?\\ZDOS#Keyboard#0#{884b96c3-56ef-11d1-bc8c-00a0c91405dd}";

fn deviceInfo(h: HANDLE, cmd: UINT, data: ?*anyopaque, size: ?*UINT, wide: bool) UINT {
    const sz = size orelse return std.math.maxInt(UINT);
    if (h != mouse_device and h != keyboard_device) return std.math.maxInt(UINT);
    const mouse = h == mouse_device;
    switch (cmd) {
        // characters, the NUL too:
        RIDI_DEVICENAME => {
            const name: []const u8 = if (mouse) mouse_name else keyboard_name;
            const need: UINT = @intCast(name.len + 1);
            const d = data orelse {
                sz.* = need;
                return 0;
            };
            if (sz.* < need) {
                sz.* = need;
                return std.math.maxInt(UINT);
            }
            if (wide) {
                const o: [*]u16 = @ptrCast(@alignCast(d));
                for (name, 0..) |c, i| o[i] = c;
                o[name.len] = 0;
            } else {
                const o: [*]u8 = @ptrCast(d);
                @memcpy(o[0..name.len], name);
                o[name.len] = 0;
            }
            return need;
        },
        RIDI_DEVICEINFO => {
            const need: UINT = 32;
            const d = data orelse {
                sz.* = need;
                return 0;
            };
            if (sz.* < need) {
                sz.* = need;
                return std.math.maxInt(UINT);
            }
            var v = [8]u32{ need, if (mouse) RIM_TYPEMOUSE else RIM_TYPEKEYBOARD, 0, 0, 0, 0, 0, 0 };
            // mouse: id, buttons, sample rate, a wheel across; keyboard:
            // type, subtype, mode, function keys, lights, keys:
            if (mouse) {
                v[2] = 0x100;
                v[3] = 3;
                v[4] = 60;
            } else {
                v[2] = 4;
                v[4] = 1;
                v[5] = 12;
                v[6] = 3;
                v[7] = 101;
            }
            const o: [*]u8 = @ptrCast(d);
            for (v, 0..) |x, i| std.mem.writeInt(u32, o[i * 4 ..][0..4], x, .little);
            return need;
        },
        // none for a mouse or keyboard (HID devices' only):
        RIDI_PREPARSEDDATA => {
            sz.* = 0;
            return 0;
        },
        else => return std.math.maxInt(UINT),
    }
}

pub fn GetRawInputDeviceInfoW(h: HANDLE, cmd: UINT, data: ?*anyopaque, size: ?*UINT) callconv(cc) UINT {
    return deviceInfo(h, cmd, data, size, true);
}

pub fn GetRawInputDeviceInfoA(h: HANDLE, cmd: UINT, data: ?*anyopaque, size: ?*UINT) callconv(cc) UINT {
    return deviceInfo(h, cmd, data, size, false);
}

fn push(r: RAWINPUT) usize {
    const n = next;
    ring[n % ring.len] = r;
    next +%= 1;
    if (next -% taken > ring.len) taken = next -% @as(u32, ring.len);
    return handle_tag | (n & 0xFFFF);
}

fn recordOf(h: HANDLE) ?*const RAWINPUT {
    if (h & 0xFFFF0000 != handle_tag) return null;
    const low: u32 = @intCast(h & 0xFFFF);
    // the latest record with these low bits, if still kept:
    const back: u32 = (next -% 1 -% low) & 0xFFFF;
    if (back >= ring.len or back >= next) return null;
    return &ring[(next -% 1 -% back) % ring.len];
}

fn targetOf(reg: Reg, fallback: HWND) HWND {
    return if (reg.target != 0) reg.target else fallback;
}

// ZWIN's raw_mouse for the window win: a record, WM_INPUT
pub fn rawMouse(e: zwin.Event, win: HWND) void {
    const reg = mouse_reg orelse return;
    var m: RAWMOUSE = .{ .lLastX = e.x, .lLastY = e.y };
    const changed = e.a ^ raw_buttons;
    raw_buttons = e.a;
    const bits = [_]struct { u32, u16, u16 }{ .{ 1, 0x1, 0x2 }, .{ 2, 0x4, 0x8 }, .{ 4, 0x10, 0x20 } };
    for (bits) |b| if (changed & b[0] != 0) {
        m.usButtonFlags |= if (e.a & b[0] != 0) b[1] else b[2];
    };
    const wheel: i32 = @bitCast(e.b);
    if (wheel != 0) {
        m.usButtonFlags |= 0x400; // RI_MOUSE_WHEEL
        m.usButtonData = @bitCast(@as(i16, @intCast(std.math.clamp(wheel * 120, -32768, 32767))));
    }
    m.ulRawButtons = e.a;
    const h = push(.{ .header = .{ .dwType = RIM_TYPEMOUSE, .dwSize = @sizeOf(RAWINPUT), .hDevice = mouse_device, .wParam = 0 }, .data = .{ .mouse = m } });
    core.post(targetOf(reg, win), WM_INPUT, 0, @bitCast(h));
}

// A key for the window win: a record, WM_INPUT, before its WM_KEYDOWN
pub fn rawKey(code: u32, down: bool, vk: u16, message: UINT, win: HWND) void {
    const reg = keyboard_reg orelse return;
    var flags: u16 = if (down) 0 else 1; // RI_KEY_BREAK
    if (code & 0xE000 == 0xE000) flags |= 2; // RI_KEY_E0
    const k: RAWKEYBOARD = .{ .MakeCode = @truncate(code & 0xFF), .Flags = flags, .VKey = vk, .Message = message };
    const h = push(.{ .header = .{ .dwType = RIM_TYPEKEYBOARD, .dwSize = @sizeOf(RAWINPUT), .hDevice = keyboard_device, .wParam = 0 }, .data = .{ .keyboard = k } });
    core.post(targetOf(reg, win), WM_INPUT, 0, @bitCast(h));
}

// A WM_INPUT's record (RID_INPUT) or its header (RID_HEADER)
pub fn GetRawInputData(h: HANDLE, cmd: UINT, data: ?*anyopaque, size: ?*UINT, header_size: UINT) callconv(cc) UINT {
    const s = size orelse return std.math.maxInt(UINT);
    if (header_size != @sizeOf(RAWINPUTHEADER)) return std.math.maxInt(UINT);
    const r = recordOf(h) orelse return std.math.maxInt(UINT);
    const need: UINT = switch (cmd) {
        RID_INPUT => @sizeOf(RAWINPUT),
        RID_HEADER => @sizeOf(RAWINPUTHEADER),
        else => return std.math.maxInt(UINT),
    };
    const d = data orelse {
        s.* = need;
        return 0;
    };
    if (s.* < need) {
        s.* = need;
        return std.math.maxInt(UINT);
    }
    @memcpy(@as([*]u8, @ptrCast(d))[0..need], std.mem.asBytes(r)[0..need]);
    return need;
}

// The records not taken yet, as many as fit: how many; no buffer:
// size the room one needs
pub fn GetRawInputBuffer(data_p: ?*anyopaque, size: ?*UINT, header_size: UINT) callconv(cc) UINT {
    const data: ?[*]RAWINPUT = @ptrCast(@alignCast(data_p));
    const s = size orelse return std.math.maxInt(UINT);
    if (header_size != @sizeOf(RAWINPUTHEADER)) return std.math.maxInt(UINT);
    const d = data orelse {
        s.* = if (next != taken) @sizeOf(RAWINPUT) else 0;
        return 0;
    };
    var n: UINT = 0;
    while (taken != next and (n + 1) * @sizeOf(RAWINPUT) <= s.*) : (n += 1) {
        d[n] = ring[taken % ring.len];
        taken +%= 1;
    }
    return n;
}

pub fn DefRawInputProc(_: ?*anyopaque, _: i32, _: UINT) callconv(cc) isize {
    return 0;
}

// THE CURSOR: ZWIN's pointer, never clipped

// ZWIN holds the pointer in the program's active window, whatever
// part of it the rectangle is
var clip: ?w.RECT = null;

pub fn ClipCursor(r: ?*const w.RECT) callconv(cc) BOOL {
    const had = clip != null;
    clip = if (r) |x| x.* else null;
    if (had != (clip != null)) rawSwitch();
    return 1;
}

pub fn GetClipCursor(r: ?*w.RECT) callconv(cc) BOOL {
    _ = core.ensure();
    (r orelse return 0).* = clip orelse .{ .right = core.info.width, .bottom = core.info.height };
    return 1;
}

const CURSORINFO = zdos.user_api.CURSORINFO;

pub fn GetCursorInfo(p: ?*CURSORINFO) callconv(cc) BOOL {
    const o = p orelse return 0;
    o.flags = 1; // CURSOR_SHOWING
    o.hCursor = core.cursor;
    _ = screen.GetCursorPos(&o.ptScreenPos);
    return 1;
}

pub fn GetCursor() callconv(cc) HANDLE {
    return core.cursor;
}

// THE DISPLAY: the one mode it's in

const ENUM_CURRENT_SETTINGS: DWORD = 0xFFFFFFFF;
const ENUM_REGISTRY_SETTINGS: DWORD = 0xFFFFFFFE;
const DM_BITSPERPEL = 0x00040000;
const DM_PELSWIDTH = 0x00080000;
const DM_PELSHEIGHT = 0x00100000;
const DM_DISPLAYFREQUENCY = 0x00400000;

// DEVMODEW's display fields at Windows' offsets (220 bytes)
fn fillMode(p: [*]u8) void {
    _ = core.ensure();
    @memset(p[0..220], 0);
    const name = "ZWIN";
    for (name, 0..) |c, i| p[i * 2] = c;
    std.mem.writeInt(u16, p[64..66], 0x0401, .little); // dmSpecVersion
    std.mem.writeInt(u16, p[68..70], 220, .little); // dmSize
    std.mem.writeInt(u32, p[72..76], DM_BITSPERPEL | DM_PELSWIDTH | DM_PELSHEIGHT | DM_DISPLAYFREQUENCY, .little);
    std.mem.writeInt(u32, p[168..172], 32, .little); // dmBitsPerPel
    std.mem.writeInt(u32, p[172..176], @intCast(core.info.width), .little);
    std.mem.writeInt(u32, p[176..180], @intCast(core.info.height), .little);
    std.mem.writeInt(u32, p[184..188], zdos.system.refreshRate(), .little); // dmDisplayFrequency
}

pub fn EnumDisplaySettingsW(_: ?[*:0]const u16, mode: DWORD, out: ?*anyopaque) callconv(cc) BOOL {
    const o: [*]u8 = @ptrCast(out orelse return 0);
    if (mode != ENUM_CURRENT_SETTINGS and mode != ENUM_REGISTRY_SETTINGS and mode != 0) return 0;
    fillMode(o);
    return 1;
}

pub fn EnumDisplaySettingsExW(dev: ?[*:0]const u16, mode: DWORD, out: ?*anyopaque, _: DWORD) callconv(cc) BOOL {
    return EnumDisplaySettingsW(dev, mode, out);
}

const DISP_CHANGE_SUCCESSFUL = 0;
const DISP_CHANGE_BADMODE = -2;

// The mode it's in (or none: back to it) is fine; others aren't
pub fn ChangeDisplaySettingsW(mode: ?*const anyopaque, _: DWORD) callconv(cc) i32 {
    const p: [*]const u8 = @ptrCast(mode orelse return DISP_CHANGE_SUCCESSFUL);
    _ = core.ensure();
    const fields = std.mem.readInt(u32, p[72..76], .little);
    if (fields & DM_PELSWIDTH != 0 and std.mem.readInt(u32, p[172..176], .little) != core.info.width) return DISP_CHANGE_BADMODE;
    if (fields & DM_PELSHEIGHT != 0 and std.mem.readInt(u32, p[176..180], .little) != core.info.height) return DISP_CHANGE_BADMODE;
    return DISP_CHANGE_SUCCESSFUL;
}

pub fn ChangeDisplaySettingsExW(_: ?[*:0]const u16, mode: ?*const anyopaque, _: HWND, flags: DWORD, _: ?*anyopaque) callconv(cc) i32 {
    return ChangeDisplaySettingsW(mode, flags);
}

const DISPLAY_DEVICEW = zdos.user_api.DISPLAY_DEVICEW;

pub fn EnumDisplayDevicesW(_: ?[*:0]const u16, i: DWORD, out: ?*DISPLAY_DEVICEW, _: DWORD) callconv(cc) BOOL {
    if (i != 0) return 0;
    const o = out orelse return 0;
    const cb = o.cb;
    o.* = std.mem.zeroes(DISPLAY_DEVICEW);
    o.cb = cb;
    for ("\\\\.\\DISPLAY1", 0..) |c, k| o.DeviceName[k] = c;
    for ("ZWIN display", 0..) |c, k| o.DeviceString[k] = c;
    o.StateFlags = 0x1 | 0x4; // ATTACHED_TO_DESKTOP, PRIMARY_DEVICE
    return 1;
}

// INPUT METHODS (IMM32): none; no context, as Windows without an IME

pub fn ImmGetContext(_: HWND) callconv(cc) HANDLE {
    return 0;
}

pub fn ImmReleaseContext(_: HWND, _: HANDLE) callconv(cc) BOOL {
    return 1;
}

pub fn ImmAssociateContext(_: HWND, _: HANDLE) callconv(cc) HANDLE {
    return 0;
}

pub fn ImmAssociateContextEx(_: HWND, _: HANDLE, _: DWORD) callconv(cc) BOOL {
    return 1;
}

pub fn ImmCreateContext() callconv(cc) HANDLE {
    return 0;
}

pub fn ImmDestroyContext(_: HANDLE) callconv(cc) BOOL {
    return 1;
}

pub fn ImmGetDefaultIMEWnd(_: HWND) callconv(cc) HWND {
    return 0;
}

pub fn ImmIsIME(_: usize) callconv(cc) BOOL {
    return 0;
}

pub fn ImmGetOpenStatus(_: HANDLE) callconv(cc) BOOL {
    return 0;
}

pub fn ImmSetCompositionStringW(_: HANDLE, _: DWORD, _: ?*const anyopaque, _: DWORD, _: ?*const anyopaque, _: DWORD) callconv(cc) BOOL {
    return 0;
}

pub fn ImmEscapeW(_: usize, _: HANDLE, _: UINT, _: ?*anyopaque) callconv(cc) isize {
    return 0;
}

pub fn ImmSetOpenStatus(_: HANDLE, _: BOOL) callconv(cc) BOOL {
    return 0;
}

pub fn ImmSetCompositionWindow(_: HANDLE, _: ?*const anyopaque) callconv(cc) BOOL {
    return 0;
}

pub fn ImmSetCandidateWindow(_: HANDLE, _: ?*const anyopaque) callconv(cc) BOOL {
    return 0;
}

pub fn ImmSetCompositionFontW(_: HANDLE, _: ?*const anyopaque) callconv(cc) BOOL {
    return 0;
}

pub fn ImmGetCompositionStringW(_: HANDLE, _: DWORD, _: ?*anyopaque, _: DWORD) callconv(cc) i32 {
    return 0;
}

pub fn ImmNotifyIME(_: HANDLE, _: DWORD, _: DWORD, _: DWORD) callconv(cc) BOOL {
    return 0;
}

// The A forms: no input method, so no composition either
pub fn ImmGetCompositionStringA(h: HANDLE, kind: DWORD, out: ?*anyopaque, len: DWORD) callconv(cc) i32 {
    return ImmGetCompositionStringW(h, kind, out, len);
}

pub fn ImmSetCompositionStringA(h: HANDLE, index: DWORD, comp: ?*const anyopaque, clen: DWORD, read: ?*const anyopaque, rlen: DWORD) callconv(cc) BOOL {
    return ImmSetCompositionStringW(h, index, comp, clen, read, rlen);
}

comptime {
    // Windows' sizes, which programs allocate:
    std.debug.assert(@sizeOf(RAWINPUT) == if (@sizeOf(usize) == 8) 48 else 40);
    std.debug.assert(@sizeOf(RAWINPUTHEADER) == if (@sizeOf(usize) == 8) 24 else 16);
}
