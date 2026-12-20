// A flattened device tree, read in place: machines whose
// firmware has no ACPI tables. Addresses are the CPU's: each
// bus's `ranges` is applied.
const std = @import("std");
const uefi = std.os.uefi;

const magic = 0xD00D_FEED;
const max_size = 1 << 20; // no tree is this big: a bigger length is garbage
const max_depth = 12;

const begin_node = 1;
const end_node = 2;
const property = 3;
const nop = 4;

fn word(b: []const u8, at: usize) u32 {
    if (at + 4 > b.len) return 0;
    return std.mem.readInt(u32, b[at..][0..4], .big);
}

fn textAt(b: []const u8, at: usize) []const u8 {
    if (at >= b.len) return "";
    return std.mem.sliceTo(b[at..], 0);
}

pub const Range = struct { start: u64, len: u64 };

pub const Node = struct {
    tree: *const Tree,
    name: []const u8, // with its unit address
    parent: ?*const Node,
    props: usize, // where its properties start

    pub fn prop(self: *const Node, name: []const u8) ?[]const u8 {
        const b = self.tree.structure;
        var at = self.props;
        while (true) switch (word(b, at)) {
            nop => at += 4,
            property => {
                const len = word(b, at + 4);
                const value = at + 12;
                if (value + len > b.len) return null;
                if (std.mem.eql(u8, textAt(self.tree.strings, word(b, at + 8)), name)) return b[value..][0..len];
                at = std.mem.alignForward(usize, value + len, 4);
            },
            else => return null,
        };
    }

    pub fn cell(self: *const Node, name: []const u8) ?u32 {
        const p = self.prop(name) orelse return null;
        return if (p.len >= 4) word(p, 0) else null;
    }

    // One or two cells, by the property's length
    pub fn number(self: *const Node, name: []const u8) ?u64 {
        const p = self.prop(name) orelse return null;
        return if (p.len == 4 or p.len == 8) cells(p, 0, p.len / 4) else null;
    }

    pub fn is(self: *const Node, compatible: []const u8) bool {
        var names = std.mem.splitScalar(u8, self.prop("compatible") orelse return false, 0);
        while (names.next()) |n| if (std.mem.eql(u8, n, compatible)) return true;
        return false;
    }

    pub fn enabled(self: *const Node) bool {
        const s = self.prop("status") orelse return true;
        return std.mem.startsWith(u8, s, "ok");
    }

    // The i-th cell of a property
    pub fn cellAt(self: *const Node, name: []const u8, i: usize) ?u32 {
        const p = self.prop(name) orelse return null;
        return if (4 * i + 4 <= p.len) word(p, 4 * i) else null;
    }

    pub fn reg(self: *const Node) ?Range {
        return self.regAt(0);
    }

    // Its i-th register range, by the parent's cell counts
    pub fn regAt(self: *const Node, i: usize) ?Range {
        const p = self.prop("reg") orelse return null;
        const up = self.parent orelse return null;
        const a = up.cell("#address-cells") orelse 2;
        const s = up.cell("#size-cells") orelse 1;
        if (a == 0 or a > 2 or s > 2 or p.len < 4 * (a + s) * (i + 1)) return null;
        const first = (a + s) * i;
        return .{ .start = up.toCpu(cells(p, first, a)), .len = cells(p, first + a, s) };
    }

    // The one called `name` in reg-names
    pub fn regNamed(self: *const Node, name: []const u8) ?Range {
        var names = std.mem.splitScalar(u8, self.prop("reg-names") orelse return null, 0);
        var i: usize = 0;
        while (names.next()) |n| : (i += 1) {
            if (std.mem.eql(u8, n, name)) return self.regAt(i);
        }
        return null;
    }

    // An address on this bus as the CPU has it
    fn toCpu(self: *const Node, address: u64) u64 {
        const up = self.parent orelse return address;
        const map = self.prop("ranges") orelse return address;
        const a = self.cell("#address-cells") orelse 2;
        const s = self.cell("#size-cells") orelse 1;
        const b = up.cell("#address-cells") orelse 2;
        var here = address;
        if (a <= 2 and b <= 2 and s <= 2) {
            var i: usize = 0;
            while (4 * (i + a + b + s) <= map.len) : (i += a + b + s) {
                const start = cells(map, i, a);
                if (address < start or address - start >= cells(map, i + a + b, s)) continue;
                here = cells(map, i + a, b) + (address - start);
                break;
            }
        }
        return up.toCpu(here);
    }
};

fn cells(p: []const u8, first: usize, count: usize) u64 {
    var v: u64 = 0;
    for (first..first + count) |i| v = v << 32 | word(p, 4 * i);
    return v;
}

pub const Tree = struct {
    structure: []const u8,
    strings: []const u8,

    pub fn at(addr: usize) ?Tree {
        const head = @as([*]const u8, @ptrFromInt(addr))[0..40];
        if (word(head, 0) != magic) return null;
        const size = word(head, 4);
        if (size < 40 or size > max_size) return null;
        const all = @as([*]const u8, @ptrFromInt(addr))[0..size];
        const structure = word(head, 8);
        const strings = word(head, 12);
        if (structure >= size or strings >= size) return null;
        return .{ .structure = all[structure..], .strings = all[strings..] };
    }

    // The same tree in memory of ZDOS's own
    pub fn copied(self: *const Tree) ?Tree {
        const bs = uefi.system_table.boot_services.?;
        var buf: [*]align(8) u8 = undefined;
        const n = self.structure.len;
        if (bs.allocatePool(.loader_data, n + self.strings.len, &buf) != .success) return null;
        @memcpy(buf[0..n], self.structure);
        @memcpy(buf[n..][0..self.strings.len], self.strings);
        return .{ .structure = buf[0..n], .strings = buf[n..][0..self.strings.len] };
    }

    // Where the registers of the node with this phandle are, or
    // of the first compatible one
    pub fn baseOf(self: *const Tree, handle: u32) ?usize {
        return self.find(handle, struct {
            fn f(h: u32, n: *const Node) bool {
                return n.cell("phandle") == h;
            }
        }.f);
    }

    pub fn baseLike(self: *const Tree, compatible: []const u8) ?usize {
        return self.find(compatible, struct {
            fn f(c: []const u8, n: *const Node) bool {
                return n.is(c);
            }
        }.f);
    }

    fn find(self: *const Tree, what: anytype, comptime matches: fn (@TypeOf(what), *const Node) bool) ?usize {
        const Look = struct {
            what: @TypeOf(what),
            found: ?usize = null,
            fn f(l: *@This(), n: *const Node) void {
                if (l.found == null and matches(l.what, n)) if (n.reg()) |r| {
                    l.found = @intCast(r.start);
                };
            }
        };
        var l: Look = .{ .what = what };
        self.each(&l, Look.f);
        return l.found;
    }

    // visit(node) for every node, parents first
    pub fn walk(self: *const Tree, visit: *const fn (node: *const Node) void) void {
        self.each(visit, struct {
            fn f(v: *const fn (node: *const Node) void, n: *const Node) void {
                v(n);
            }
        }.f);
    }

    pub fn each(self: *const Tree, ctx: anytype, comptime visit: fn (@TypeOf(ctx), *const Node) void) void {
        var open: [max_depth]Node = undefined;
        var depth: usize = 0;
        var pos: usize = 0;
        while (pos + 4 <= self.structure.len) switch (word(self.structure, pos)) {
            begin_node => {
                const name = textAt(self.structure, pos + 4);
                pos = std.mem.alignForward(usize, pos + 4 + name.len + 1, 4);
                if (depth < max_depth) {
                    open[depth] = .{
                        .tree = self,
                        .name = name,
                        .parent = if (depth > 0) &open[depth - 1] else null,
                        .props = pos,
                    };
                    visit(ctx, &open[depth]);
                }
                depth += 1;
            },
            end_node => {
                if (depth == 0) return;
                depth -= 1;
                pos += 4;
            },
            property => pos = std.mem.alignForward(usize, pos + 12 + word(self.structure, pos + 4), 4),
            nop => pos += 4,
            else => return, // the tree's end
        };
    }
};

const tree_guid align(8) = uefi.Guid{
    .time_low = 0xb1b621d5,
    .time_mid = 0xf19c,
    .time_high_and_version = 0x41a5,
    .clock_seq_high_and_reserved = 0x83,
    .clock_seq_low = 0x0b,
    .node = .{ 0xd9, 0x15, 0x2c, 0x69, 0xaa, 0xe0 },
};

// The tree the firmware lists, while it runs
pub fn find() ?Tree {
    const st = uefi.system_table;
    for (st.configuration_table[0..st.number_of_table_entries]) |t| {
        if (t.vendor_guid.eql(tree_guid)) return Tree.at(@intFromPtr(t.vendor_table));
    }
    return null;
}
