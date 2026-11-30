const std = @import("std");
const app = @import("../settings.zig");
const zdos = @import("../zdos/zdos.zig");
const net = @import("../zdos/net.zig");
const gdi = @import("../zdos/gdi/gdi.zig");

const Rect = gdi.Rect;
const Theme = gdi.Theme;
const common = @import("common.zig");
const Card = common.Card;
const Edits = common.Edits;
const Geo = common.Geo;
const Page = common.Page;
const State = common.State;
const addText = common.addText;
const addWrapped = common.addWrapped;
const address = common.address;
const adminOnly = common.adminOnly;
const button = common.button;
const cfgValue = common.cfgValue;
const check = common.check;
const ip_width = common.ip_width;
const keptValue = common.keptValue;
const layout = @import("pages.zig").layout;
const max_cards = common.max_cards;
const setNote = common.setNote;
const systemPath = common.systemPath;

// NETWORK: each card's address, mask and router and DNS= in
// SYSTEM.CFG (card 0's IPV4=, NETMASK=, ROUTER=, or NET0=; the
// others' NETn=), applied to the running interfaces too

pub fn maskOf(bits: u6) [4]u8 {
    const m: u32 = if (bits == 0) 0 else ~@as(u32, 0) << @intCast(32 - @as(u32, bits));
    return .{ @truncate(m >> 24), @truncate(m >> 16), @truncate(m >> 8), @truncate(m) };
}

pub fn bitsOf(m: [4]u8) u6 {
    var n: u6 = 0;
    for (m) |b| n += @popCount(b);
    return n;
}

pub fn cardOf(st: *State, number: u8) *Card {
    for (st.cards[0..st.card_count]) |*c| {
        if (c.number == number) return c;
    }
    st.cards[st.card_count] = .{ .number = number };
    st.card_count += 1;
    return &st.cards[st.card_count - 1];
}

pub fn build(st: *State) void {
    var pb: [40]u8 = undefined;
    const text = app.readFile(systemPath(&pb), &common.cfg_buf) orelse "";
    // the cards there are, and those SYSTEM.CFG names:
    _ = cardOf(st, 0);
    var i: u32 = 0;
    while (net.interface(i)) |info| : (i += 1) {
        if (info.flags & net.Flags.started == 0 or info.number >= max_cards) continue;
        const c = cardOf(st, info.number);
        c.running = true;
        c.name_len = @min(info.card().len, c.name.len);
        @memcpy(c.name[0..c.name_len], info.card()[0..c.name_len]);
    }
    for (1..max_cards) |n| {
        var kb: [8]u8 = undefined;
        if (cfgValue(text, std.fmt.bufPrint(&kb, "NET{d}", .{n}) catch continue) != null) _ = cardOf(st, @intCast(n));
    }
    std.mem.sort(Card, st.cards[0..st.card_count], {}, struct {
        pub fn lt(_: void, x: Card, y: Card) bool {
            return x.number < y.number;
        }
    }.lt);
    for (st.cards[0..st.card_count]) |*c| {
        // "Card 0: RTL8139":
        var nb: [64]u8 = undefined;
        const label = if (c.name_len > 0)
            std.fmt.bufPrint(&nb, "Card {d}: {s}", .{ c.number, c.name[0..c.name_len] }) catch ""
        else
            std.fmt.bufPrint(&nb, "Card {d} (restart to use it)", .{c.number}) catch "";
        c.name_len = @min(label.len, c.name.len);
        @memcpy(c.name[0..c.name_len], label[0..c.name_len]);
        var dhcp = false;
        var ip: []const u8 = "";
        var mask: []const u8 = "";
        var router: []const u8 = "";
        var mb: [16]u8 = undefined;
        var kb: [8]u8 = undefined;
        const own = cfgValue(text, std.fmt.bufPrint(&kb, "NET{d}", .{c.number}) catch "");
        if (own) |v| {
            c.own_line = true;
            var words = std.mem.tokenizeAny(u8, v, " \t,");
            while (words.next()) |w| {
                if (std.ascii.eqlIgnoreCase(w, "OFF")) continue; // unused
                if (std.ascii.eqlIgnoreCase(w, "DHCP")) {
                    dhcp = true;
                } else if (std.mem.indexOfScalar(u8, w, '/')) |sl| {
                    ip = w[0..sl];
                    const bits = std.fmt.parseInt(u6, w[sl + 1 ..], 10) catch 24;
                    mask = net.addressText(maskOf(@min(bits, 32)), &mb);
                } else if (net.parseAddress(w) != null) {
                    if (ip.len == 0) ip = w else router = w;
                } else if (c.extra_len + w.len + 1 <= c.extra.len) {
                    // a MAC, or what isn't ours:
                    if (c.extra_len > 0) {
                        c.extra[c.extra_len] = ' ';
                        c.extra_len += 1;
                    }
                    @memcpy(c.extra[c.extra_len..][0..w.len], w);
                    c.extra_len += w.len;
                }
            }
        } else if (c.number == 0) {
            const v4 = cfgValue(text, "IPV4") orelse "DHCP";
            dhcp = std.ascii.eqlIgnoreCase(v4, "DHCP");
            if (!dhcp) ip = v4;
            mask = cfgValue(text, "NETMASK") orelse "";
            router = cfgValue(text, "ROUTER") orelse "";
        }
        c.dhcp = check(st, "DHCP", dhcp);
        c.ip = address(st, ip);
        c.mask = address(st, if (mask.len == 0 and ip.len > 0) "255.255.255.0" else mask);
        c.router = address(st, router);
        dhcpChanged(st, c);
    }
    // DNS=, else the servers set aside (#DNS=) by "From DHCP":
    const own = std.mem.trim(u8, cfgValue(text, "DNS") orelse "", " ");
    st.dns_auto = check(st, "From DHCP", own.len == 0);
    const list = if (own.len > 0) own else keptValue(text, "DNS") orelse "";
    var dns = std.mem.tokenizeAny(u8, list, ", ;");
    for (&st.dns, 0..) |*d, k| {
        const t = dns.next() orelse "";
        d.* = address(st, t);
        if (k >= 2 and t.len > 0) st.dns_open = true;
    }
    st.dns_more = button(st, "Additional DNS servers", false);
    dnsAutoChanged(st);
}

pub fn dnsAutoChanged(st: *State) void {
    const on = st.get(st.dns_auto).checked;
    for (st.dns) |i| st.get(i).enabled = !on and st.admin;
}

pub fn dhcpChanged(st: *State, c: *const Card) void {
    const on = st.get(c.dhcp).checked;
    for ([_]usize{ c.ip, c.mask, c.router }) |i| st.get(i).enabled = !on and st.admin;
}

// An address field's "a.b.c.d"; "" when empty, null when not whole
pub fn ipText(st: *State, i: usize, buf: *[16]u8) ?[]const u8 {
    const w = st.get(i);
    if (w.blank()) return "";
    const v = w.address() orelse return null;
    return net.addressText(v, buf);
}

// What the network page asks for, checked
pub const NetPlan = struct {
    cards: [max_cards]struct { dhcp: bool, ip: ?[4]u8, mask: [4]u8, router: [4]u8 } = undefined,
    dns: [8][4]u8 = @splat(.{ 0, 0, 0, 0 }),
};

// SYSTEM.CFG's lines for the network and the plan; false: a value
// is wrong (and said)
pub fn networkEdits(st: *State, e: *Edits, plan: *NetPlan) bool {
    for (st.cards[0..st.card_count], 0..) |*c, ci| {
        const dhcp = st.get(c.dhcp).checked;
        var b1: [16]u8 = undefined;
        var b2: [16]u8 = undefined;
        var b3: [16]u8 = undefined;
        const ip = ipText(st, c.ip, &b1) orelse return badAddress(st, c, "address");
        const mask = ipText(st, c.mask, &b2) orelse return badAddress(st, c, "mask");
        const router = ipText(st, c.router, &b3) orelse return badAddress(st, c, "router");
        plan.cards[ci] = .{
            .dhcp = dhcp,
            .ip = if (ip.len > 0) st.get(c.ip).address() else null,
            .mask = st.get(c.mask).address() orelse .{ 255, 255, 255, 0 },
            .router = st.get(c.router).address() orelse .{ 0, 0, 0, 0 },
        };
        var kb: [8]u8 = undefined;
        const key = std.fmt.bufPrint(&kb, "NET{d}", .{c.number}) catch continue;
        if (c.number == 0 and !c.own_line) {
            e.set("IPV4", if (dhcp or ip.len == 0) "DHCP" else ip);
            e.set("NETMASK", if (dhcp or mask.len == 0) null else mask);
            e.set("ROUTER", if (dhcp or router.len == 0) null else router);
            continue;
        }
        const extra = c.extra[0..c.extra_len];
        var vb: [120]u8 = undefined;
        if (dhcp) {
            e.set(key, std.fmt.bufPrint(&vb, "DHCP{s}{s}", .{ if (extra.len > 0) " " else "", extra }) catch "DHCP");
        } else if (ip.len == 0) {
            e.set(key, null);
        } else {
            const bits = bitsOf(plan.cards[ci].mask);
            e.set(key, std.fmt.bufPrint(&vb, "{s}/{d}{s}{s}{s}{s}", .{ ip, bits, if (router.len > 0) " " else "", router, if (extra.len > 0) " " else "", extra }) catch continue);
        }
    }
    var list: [8 * 16]u8 = undefined;
    var n: usize = 0;
    var k: usize = 0;
    // From DHCP: DNS= commented out, none set (DHCP's come back
    // with its lease); the servers there for unchecking:
    const auto = st.get(st.dns_auto).checked;
    for (st.dns, 0..) |di, i| {
        var b: [16]u8 = undefined;
        const v = ipText(st, di, &b) orelse {
            if (auto) continue; // greyed out: not fixable there
            setNote(st, true, "DNS server {d} is not a whole address", .{i + 1});
            return false;
        };
        if (v.len == 0) continue;
        if (n > 0) {
            list[n] = ',';
            n += 1;
        }
        @memcpy(list[n..][0..v.len], v);
        n += v.len;
        if (!auto) plan.dns[k] = st.get(di).address().?;
        k += 1;
    }
    const v: ?[]const u8 = if (n > 0) list[0..n] else null;
    e.setKept("DNS", v, auto);
    return true;
}

pub fn badAddress(st: *State, c: *const Card, what: []const u8) bool {
    setNote(st, true, "Card {d}: the {s} is not whole (as 192.168.1.50)", .{ c.number, what });
    return false;
}

// The plan applied to the running interfaces; what wasn't, said
pub fn applyNetwork(st: *State, plan: *const NetPlan) void {
    var later = false;
    for (st.cards[0..st.card_count], 0..) |*c, ci| {
        const p = plan.cards[ci];
        if (!c.running) {
            later = later or p.dhcp or p.ip != null;
            continue;
        }
        if (!p.dhcp and p.ip == null) {
            later = true;
            continue;
        }
        net.setAddress(c.number, p.dhcp, p.ip orelse .{ 0, 0, 0, 0 }, p.mask, p.router) catch |err| {
            return setNote(st, true, "Card {d}: {s}", .{ c.number, zdos.message(err) });
        };
    }
    net.setDns(plan.dns) catch |err| return setNote(st, true, "DNS: {s}", .{zdos.message(err)});
    if (later) setNote(st, false, "Restart to use the cards not in use now", .{});
}

// THE PAGE'S PLACE: its widgets and texts from y0; its height
pub fn place(st: *State, p: Page, g: Geo, y0: i32) i32 {
    const s = app.s;
    const x0 = g.x0;
    const cw = g.cw;
    const rh = g.rh;
    const fh = g.fh;
    const gap = g.gap;
    var y = y0;
    y = adminOnly(st, p, x0, y, cw, rh);
    // per card: its name, DHCP, then address, mask, router:
    const iw = s.px(ip_width);
    const colw = iw + s.px(14);
    const heads = [_][]const u8{ "Address", "Mask", "Router" };
    for (st.cards[0..st.card_count]) |*c| {
        y = addWrapped(st, p, x0, y, cw, rh, c.name[0..c.name_len], .bold);
        st.get(c.dhcp).rect = Rect.xywh(x0, y, s.px(120), rh);
        y += rh;
        for (heads, 0..) |hd, i| addText(st, p, Rect.xywh(x0 + @as(i32, @intCast(i)) * colw, y, iw, rh), hd, .dim);
        y += rh;
        for ([_]usize{ c.ip, c.mask, c.router }, 0..) |wi, i| st.get(wi).rect = Rect.xywh(x0 + @as(i32, @intCast(i)) * colw, y, iw, fh);
        y += fh + gap + s.px(4);
    }
    // DNS: DHCP's or two, six more behind a button:
    addText(st, p, Rect.xywh(x0, y, cw, rh), "DNS servers", .bold);
    y += rh;
    st.get(st.dns_auto).rect = Rect.xywh(x0, y, s.px(160), rh);
    y += rh;
    for ([_][]const u8{ "Preferred", "Alternate" }, 0..) |hd, i| addText(st, p, Rect.xywh(x0 + @as(i32, @intCast(i)) * colw, y, iw, rh), hd, .dim);
    y += rh;
    for (st.dns[0..2], 0..) |wi, i| st.get(wi).rect = Rect.xywh(x0 + @as(i32, @intCast(i)) * colw, y, iw, fh);
    y += fh + s.px(10);
    const more = st.get(st.dns_more);
    more.set(if (st.dns_open) "Hide additional DNS servers" else "Additional DNS servers");
    const bh = s.px(Theme.button_height);
    more.rect = Rect.xywh(x0, y, s.px(190), bh);
    y += bh + s.px(8);
    for (st.dns[2..], 0..) |wi, i| {
        const col: i32 = @intCast(i % 3);
        const row: i32 = @intCast(i / 3);
        st.get(wi).rect = if (st.dns_open) Rect.xywh(x0 + col * colw, y + row * (fh + s.px(6)), iw, fh) else .{};
    }
    if (st.dns_open) y += 2 * (fh + s.px(6));
    return y - y0;
}

// A WIDGET OF THE PAGE CHANGED: what follows from it
pub fn react(st: *State, i: usize) void {
    for (st.cards[0..st.card_count]) |*c| {
        if (c.dhcp == i) dhcpChanged(st, c);
    }
    if (i == st.dns_auto) dnsAutoChanged(st);
    if (i == st.dns_more) {
        st.dns_open = !st.dns_open;
        layout(st);
    }
}
