// .X FILES: templates (kinds of data: names, types, arrays) and the
// data objects made from them, in text and binary form. Object data
// is laid out as DirectX gives it: members packed one after the
// other, a string as a pointer.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const GUID = extern struct { a: u32, b: u16, c: u16, d: [8]u8 };

pub const Type = enum {
    word,
    dword,
    float,
    double,
    char,
    uchar,
    sword,
    sdword,
    string,
    template,

    fn size(x: Type) usize {
        return switch (x) {
            .char, .uchar => 1,
            .word, .sword => 2,
            .dword, .sdword, .float => 4,
            .double => 8,
            .string => @sizeOf(usize),
            .template => 0,
        };
    }
};

// Array length: a number or the member holding it
pub const Dim = union(enum) { count: u32, member: u16 };

pub const Member = struct { name: []const u8, type: Type, of: []const u8 = "", dims: []const Dim = &.{} };

pub const Template = struct {
    name: []const u8,
    guid: GUID,
    members: []const Member,
    open: bool = false, // other objects may follow the members
    allowed: []const []const u8 = &.{}, // only these child templates
};

pub const Object = struct {
    template: *const Template,
    name: []const u8 = "",
    guid: ?GUID = null,
    data: []const u8 = "",
    members: []const usize = &.{}, // where each member starts
    children: []const Child = &.{},

    pub fn member(o: *const Object, name: []const u8) ?usize {
        for (o.template.members, 0..) |m, i| if (std.ascii.eqlIgnoreCase(m.name, name)) return o.members[i];
        return null;
    }

    pub fn is(o: *const Object, name: []const u8) bool {
        return std.ascii.eqlIgnoreCase(o.template.name, name);
    }

    pub fn u(o: *const Object, at: usize) u32 {
        if (at + 4 > o.data.len) return 0;
        return std.mem.readInt(u32, o.data[at..][0..4], .little);
    }

    pub fn f(o: *const Object, at: usize) f32 {
        return @bitCast(o.u(at));
    }

    pub fn string(o: *const Object, at: usize) []const u8 {
        if (at + @sizeOf(usize) > o.data.len) return "";
        const p: [*:0]const u8 = @ptrFromInt(std.mem.readInt(usize, o.data[at..][0..@sizeOf(usize)], .little));
        return std.mem.span(p);
    }
};

// A child written in place, or a {name} reference
pub const Child = struct { object: *const Object, reference: bool = false };

pub const Error = error{ NotXFile, BadVersion, BadFloatSize, Compressed, Syntax, UnknownTemplate, UnknownReference, OutOfMemory };

pub const File = struct {
    arena: std.heap.ArenaAllocator,
    templates: std.ArrayListUnmanaged(*const Template) = .empty,
    objects: std.ArrayListUnmanaged(*const Object) = .empty, // top level
    named: std.ArrayListUnmanaged(*const Object) = .empty,
    line: usize = 0, // error line
    strict: bool = false, // unknown templates are an error

    pub fn init(a: Allocator) File {
        return .{ .arena = .init(a) };
    }

    pub fn deinit(x: *File) void {
        x.arena.deinit();
    }

    // A whole file, or templates alone as RegisterTemplates takes
    // them (with a file header)
    pub fn read(x: *File, bytes: []const u8) Error!void {
        if (bytes.len < 16 or !std.mem.eql(u8, bytes[0..4], "xof ")) return error.NotXFile;
        if (!std.mem.eql(u8, bytes[4..6], "03")) return error.BadVersion;
        const wide = if (std.mem.eql(u8, bytes[12..16], "0064")) true else if (std.mem.eql(u8, bytes[12..16], "0032")) false else return error.BadFloatSize;
        const kind = bytes[8..12];
        const zipped = std.mem.eql(u8, kind, "tzip") or std.mem.eql(u8, kind, "bzip");
        const binary = kind[0] == 'b';
        if (!zipped and !std.mem.eql(u8, kind, "txt ") and !std.mem.eql(u8, kind, "bin ")) return error.NotXFile;
        // compressed: unpacked without the 16-byte header:
        const body = if (zipped) try unzip(x.arena.allocator(), bytes) else bytes;
        var p: Parser = .{ .x = x, .s = .{ .b = body, .i = if (zipped) 0 else 16, .binary = binary, .wide = wide, .a = x.arena.allocator() } };
        p.run() catch |e| {
            x.line = 1 + std.mem.count(u8, body[0..@min(p.s.i, body.len)], "\n");
            return e;
        };
    }

    pub fn template(x: *const File, name: []const u8) ?*const Template {
        // the last template of a name wins:
        var i = x.templates.items.len;
        while (i > 0) {
            i -= 1;
            if (std.ascii.eqlIgnoreCase(x.templates.items[i].name, name)) return x.templates.items[i];
        }
        return null;
    }

    pub fn find(x: *const File, name: []const u8) ?*const Object {
        for (x.named.items) |o| if (std.mem.eql(u8, o.name, name)) return o;
        for (x.named.items) |o| if (alike(o.name, name)) return o;
        return null;
    }

    // Some converters wrote Arm_01 here and Arm-01 there
    fn alike(p: []const u8, q: []const u8) bool {
        if (p.len != q.len) return false;
        for (p, q) |c, e| {
            const x = if (c == '-') '_' else std.ascii.toLower(c);
            const y = if (e == '-') '_' else std.ascii.toLower(e);
            if (x != y) return false;
        }
        return true;
    }
};

// COMPRESSED FILES (MSZIP): the total size, then blocks (32 KiB at
// most) of unpacked size, packed size, "CK", and deflate data that
// may refer back into earlier blocks

fn unzip(a: Allocator, bytes: []const u8) Error![]const u8 {
    if (bytes.len < 20) return error.Compressed;
    const size = std.mem.readInt(u32, bytes[16..20], .little) -| 16;
    if (size / 1100 > bytes.len) return error.Compressed; // beyond the deflate ratio
    const out = try a.alloc(u8, size);
    var n: usize = 0;
    var i: usize = 20;
    while (i + 6 <= bytes.len and n < size) {
        const to = std.mem.readInt(u16, bytes[i..][0..2], .little);
        const from = std.mem.readInt(u16, bytes[i + 2 ..][0..2], .little);
        if (from < 2 or i + 4 + from > bytes.len or !std.mem.eql(u8, bytes[i + 4 ..][0..2], "CK")) return error.Compressed;
        var f: Inflate = .{ .in = bytes[i + 6 ..][0 .. from - 2], .out = out, .n = n, .end = @min(size, n + to) };
        f.run() catch return error.Compressed;
        n = f.n;
        i += 4 + @as(usize, from);
    }
    if (n != size) return error.Compressed;
    return out;
}

const Inflate = struct {
    in: []const u8,
    i: usize = 0,
    hold: u32 = 0,
    have: u5 = 0,
    out: []u8,
    n: usize,
    end: usize,

    const Codes = struct {
        count: [16]u16,
        symbol: [288]u16,

        fn of(lengths: []const u8) Codes {
            var c: Codes = .{ .count = @splat(0), .symbol = undefined };
            for (lengths) |l| c.count[l] += 1;
            c.count[0] = 0;
            var at: [16]u16 = undefined;
            at[1] = 0;
            for (1..15) |l| at[l + 1] = at[l] + c.count[l];
            for (lengths, 0..) |l, s| if (l != 0) {
                c.symbol[at[l]] = @intCast(s);
                at[l] += 1;
            };
            return c;
        }
    };

    fn bits(f: *Inflate, n: u5) !u32 {
        while (f.have < n) {
            if (f.i >= f.in.len) return error.Bad;
            f.hold |= @as(u32, f.in[f.i]) << f.have;
            f.i += 1;
            f.have += 8;
        }
        const v = f.hold & ((@as(u32, 1) << n) - 1);
        f.hold >>= n;
        f.have -= n;
        return v;
    }

    fn symbol(f: *Inflate, c: *const Codes) !u16 {
        var code: i32 = 0;
        var first: i32 = 0;
        var index: i32 = 0;
        for (1..16) |l| {
            code |= @intCast(try f.bits(1));
            const n: i32 = c.count[l];
            if (code - n < first) return c.symbol[@intCast(index + code - first)];
            index += n;
            first = (first + n) << 1;
            code <<= 1;
        }
        return error.Bad;
    }

    fn put(f: *Inflate, b: u8) !void {
        if (f.n >= f.end) return error.Bad;
        f.out[f.n] = b;
        f.n += 1;
    }

    const len_base = [29]u16{ 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 };
    const len_bits = [29]u5{ 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 };
    const far_base = [30]u16{ 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577 };

    fn run(f: *Inflate) !void {
        while (true) {
            const last = try f.bits(1) == 1;
            var lengths: [320]u8 = @splat(0);
            var nlen: usize = 288;
            var nfar: usize = 30;
            switch (try f.bits(2)) {
                0 => {
                    f.hold = 0;
                    f.have = 0;
                    if (f.i + 4 > f.in.len) return error.Bad;
                    const n = std.mem.readInt(u16, f.in[f.i..][0..2], .little);
                    f.i += 4;
                    if (f.i + n > f.in.len) return error.Bad;
                    for (f.in[f.i..][0..n]) |b| try f.put(b);
                    f.i += n;
                    if (last) return;
                    continue;
                },
                1 => {
                    @memset(lengths[0..144], 8);
                    @memset(lengths[144..256], 9);
                    @memset(lengths[256..280], 7);
                    @memset(lengths[280..288], 8);
                    @memset(lengths[288..318], 5);
                },
                2 => {
                    nlen = 257 + try f.bits(5);
                    nfar = 1 + try f.bits(5);
                    const ncode = 4 + try f.bits(4);
                    if (nlen > 286 or nfar > 30) return error.Bad;
                    var cl: [19]u8 = @splat(0);
                    for ([19]u8{ 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 }, 0..) |at, i| {
                        if (i < ncode) cl[at] = @intCast(try f.bits(3));
                    }
                    const codes = Codes.of(&cl);
                    var i: usize = 0;
                    while (i < nlen + nfar) {
                        const s = try f.symbol(&codes);
                        if (s < 16) {
                            lengths[i] = @intCast(s);
                            i += 1;
                            continue;
                        }
                        if (s == 16 and i == 0) return error.Bad;
                        const v = if (s == 16) lengths[i - 1] else 0;
                        const n = if (s == 16) 3 + try f.bits(2) else if (s == 17) 3 + try f.bits(3) else 11 + try f.bits(7);
                        if (i + n > nlen + nfar) return error.Bad;
                        @memset(lengths[i..][0..n], v);
                        i += n;
                    }
                },
                else => return error.Bad,
            }
            const lit = Codes.of(lengths[0..nlen]);
            const far = Codes.of(lengths[nlen..][0..nfar]);
            while (true) {
                const s = try f.symbol(&lit);
                if (s < 256) {
                    try f.put(@intCast(s));
                    continue;
                }
                if (s == 256) break;
                if (s > 285) return error.Bad;
                const n = len_base[s - 257] + try f.bits(len_bits[s - 257]);
                const d = try f.symbol(&far);
                if (d >= 30) return error.Bad;
                const back = far_base[d] + try f.bits(if (d < 4) 0 else @intCast(d / 2 - 1));
                if (back > f.n) return error.Bad;
                for (0..n) |_| try f.put(f.out[f.n - back]);
            }
            if (last) return;
        }
    }
};

// TOKENS, of either form

const Token = union(enum) {
    end,
    name: []const u8,
    string: [:0]const u8,
    integer: u32,
    float: f64,
    guid: GUID,
    open, // {
    close,
    bracket, // [
    unbracket,
    comma,
    semicolon,
    dots,
    other: u8,
};

const Scanner = struct {
    b: []const u8,
    i: usize,
    binary: bool,
    wide: bool,
    a: Allocator,
    // a binary number list, read one by one:
    left: u32 = 0,
    floats: bool = false,
    back: ?Token = null,

    fn peek(s: *Scanner) Error!Token {
        if (s.back == null) s.back = try s.take();
        return s.back.?;
    }

    fn next(s: *Scanner) Error!Token {
        if (s.back) |t| {
            s.back = null;
            return t;
        }
        return s.take();
    }

    fn take(s: *Scanner) Error!Token {
        return if (s.binary) s.takeBinary() else s.takeText();
    }

    fn word(c: u8) bool {
        return std.ascii.isAlphanumeric(c) or c == '_' or c == '-' or c == '.' or c == '+' or c == '#' or c == ':' or c == '\\' or c == '/' or c >= 0x80;
    }

    fn takeText(s: *Scanner) Error!Token {
        const b = s.b;
        while (s.i < b.len) {
            const c = b[s.i];
            if (c <= ' ') {
                s.i += 1;
            } else if (c == '#' or (c == '/' and s.i + 1 < b.len and b[s.i + 1] == '/')) {
                while (s.i < b.len and b[s.i] != '\n') s.i += 1;
            } else break;
        }
        if (s.i >= b.len) return .end;
        const c = b[s.i];
        s.i += 1;
        switch (c) {
            '{' => return .open,
            '}' => return .close,
            '[' => return .bracket,
            ']' => return .unbracket,
            ',' => return .comma,
            ';' => return .semicolon,
            '"' => {
                const from = s.i;
                while (s.i < b.len and b[s.i] != '"') s.i += 1;
                const t = b[from..s.i];
                s.i += 1;
                // "\\" is one backslash:
                const out = try s.a.allocSentinel(u8, std.mem.replacementSize(u8, t, "\\\\", "\\"), 0);
                _ = std.mem.replace(u8, t, "\\\\", "\\", out);
                return .{ .string = out };
            },
            '<' => {
                const from = s.i;
                while (s.i < b.len and b[s.i] != '>') s.i += 1;
                const t = b[from..@min(s.i, b.len)];
                s.i += 1;
                return .{ .guid = guidOf(t) orelse return error.Syntax };
            },
            else => {},
        }
        if (!word(c)) return .{ .other = c };
        const from = s.i - 1;
        while (s.i < b.len and word(b[s.i])) s.i += 1;
        const t = b[from..s.i];
        if (std.mem.eql(u8, t, "...")) return .dots;
        if (std.ascii.isDigit(c) or c == '-' or c == '+' or c == '.') {
            if (std.fmt.parseInt(i64, t, 10)) |v| return .{ .integer = @truncate(@as(u64, @bitCast(v))) } else |_| {}
            if (std.fmt.parseFloat(f64, t)) |v| return .{ .float = v } else |_| {}
            // 1.#QNAN0 and the like, as Visual C++ wrote them:
            if (std.mem.indexOfScalar(u8, t, '#') != null) return .{ .float = 0 };
        }
        return .{ .name = t };
    }

    fn bytes(s: *Scanner, n: usize) Error![]const u8 {
        if (n > s.b.len - s.i) return error.Syntax;
        defer s.i += n;
        return s.b[s.i..][0..n];
    }

    fn int(s: *Scanner, comptime T: type) Error!T {
        return std.mem.readInt(T, (try s.bytes(@sizeOf(T)))[0..@sizeOf(T)], .little);
    }

    fn takeBinary(s: *Scanner) Error!Token {
        if (s.left > 0) {
            s.left -= 1;
            if (!s.floats) return .{ .integer = try s.int(u32) };
            return .{ .float = if (s.wide) @as(f64, @bitCast(try s.int(u64))) else @as(f32, @bitCast(try s.int(u32))) };
        }
        while (true) {
            if (s.i + 2 > s.b.len) return .end;
            switch (try s.int(u16)) {
                1 => return .{ .name = try s.bytes(try s.int(u32)) },
                2 => {
                    const t = try s.a.dupeZ(u8, try s.bytes(try s.int(u32)));
                    return .{ .string = t };
                },
                3 => return .{ .integer = try s.int(u32) },
                5 => {
                    const g: *align(1) const GUID = @ptrCast((try s.bytes(16)).ptr);
                    return .{ .guid = g.* };
                },
                6, 7 => |k| {
                    s.left = try s.int(u32);
                    s.floats = k == 7;
                    if (s.left > 0) return s.takeBinary();
                },
                10 => return .open,
                11 => return .close,
                14 => return .bracket,
                15 => return .unbracket,
                18 => {
                    // "..." is three dot tokens:
                    while (s.i + 2 <= s.b.len and s.b[s.i] == 18 and s.b[s.i + 1] == 0) s.i += 2;
                    return .dots;
                },
                19 => return .comma,
                20 => return .semicolon,
                31 => return .{ .name = "template" },
                40 => return .{ .name = "WORD" },
                41 => return .{ .name = "DWORD" },
                42 => return .{ .name = "FLOAT" },
                43 => return .{ .name = "DOUBLE" },
                44 => return .{ .name = "CHAR" },
                45 => return .{ .name = "UCHAR" },
                46 => return .{ .name = "SWORD" },
                47 => return .{ .name = "SDWORD" },
                48 => return .{ .name = "VOID" },
                49 => return .{ .name = "LPSTR" },
                50 => return .{ .name = "UNICODE" },
                51 => return .{ .name = "CSTRING" },
                52 => return .{ .name = "array" },
                else => |k| return .{ .other = @truncate(k) },
            }
        }
    }
};

fn guidOf(s: []const u8) ?GUID {
    var h: [32]u8 = undefined;
    var n: usize = 0;
    for (s) |c| if (std.ascii.isHex(c)) {
        if (n == 32) return null;
        h[n] = c;
        n += 1;
    };
    if (n != 32) return null;
    var g: GUID = undefined;
    g.a = std.fmt.parseInt(u32, h[0..8], 16) catch return null;
    g.b = std.fmt.parseInt(u16, h[8..12], 16) catch return null;
    g.c = std.fmt.parseInt(u16, h[12..16], 16) catch return null;
    _ = std.fmt.hexToBytes(&g.d, h[16..]) catch return null;
    return g;
}

const basic = std.StaticStringMapWithEql(Type, std.ascii.eqlIgnoreCase).initComptime(.{
    .{ "WORD", .word },         .{ "DWORD", .dword },     .{ "FLOAT", .float },
    .{ "DOUBLE", .double },     .{ "CHAR", .char },       .{ "UCHAR", .uchar },
    .{ "BYTE", .uchar },        .{ "SWORD", .sword },     .{ "SDWORD", .sdword },
    .{ "STRING", .string },     .{ "LPSTR", .string },    .{ "CSTRING", .string },
    .{ "ULONGLONG", .double },
});

const Parser = struct {
    x: *File,
    s: Scanner,

    const Depth = 64;

    fn a(p: *Parser) Allocator {
        return p.x.arena.allocator();
    }

    fn run(p: *Parser) Error!void {
        while (true) switch (try p.s.next()) {
            .end => return,
            .name => |n| if (std.ascii.eqlIgnoreCase(n, "template")) {
                try p.templateOf();
            } else {
                const o = try p.object(n, 0);
                try p.x.objects.append(p.a(), o);
            },
            .comma, .semicolon => {},
            // trailing bytes after the last object in some files:
            else => if (p.x.objects.items.len > 0) return else return error.Syntax,
        };
    }

    fn name(p: *Parser) Error![]const u8 {
        return switch (try p.s.next()) {
            .name => |n| n,
            else => error.Syntax,
        };
    }

    fn templateOf(p: *Parser) Error!void {
        const t = try p.a().create(Template);
        t.* = .{ .name = try p.a().dupe(u8, try p.name()), .guid = std.mem.zeroes(GUID), .members = &.{} };
        if (try p.s.next() != .open) return error.Syntax;
        if (try p.s.peek() == .guid) t.guid = (try p.s.next()).guid;
        var members: std.ArrayListUnmanaged(Member) = .empty;
        var allowed: std.ArrayListUnmanaged([]const u8) = .empty;
        while (true) switch (try p.s.next()) {
            .close => break,
            .semicolon => {},
            .bracket => while (true) switch (try p.s.next()) {
                .unbracket => break,
                .dots => t.open = true,
                .name => |n| try allowed.append(p.a(), try p.a().dupe(u8, n)),
                .guid, .comma => {},
                else => return error.Syntax,
            },
            .name => |first| {
                var kind = first;
                const array = std.ascii.eqlIgnoreCase(kind, "array");
                if (array) kind = try p.name();
                const basic_type = basic.get(kind);
                var m: Member = .{ .name = "", .type = basic_type orelse .template, .of = if (basic_type == null) try p.a().dupe(u8, kind) else "" };
                if (try p.s.peek() == .name) m.name = try p.a().dupe(u8, try p.name());
                var dims: std.ArrayListUnmanaged(Dim) = .empty;
                while (try p.s.peek() == .bracket) {
                    _ = try p.s.next();
                    switch (try p.s.next()) {
                        .integer => |n| try dims.append(p.a(), .{ .count = n }),
                        .name => |n| for (members.items, 0..) |q, i| {
                            if (std.ascii.eqlIgnoreCase(q.name, n)) {
                                try dims.append(p.a(), .{ .member = @intCast(i) });
                                break;
                            }
                        } else return error.Syntax,
                        else => return error.Syntax,
                    }
                    if (try p.s.next() != .unbracket) return error.Syntax;
                }
                m.dims = dims.items;
                try members.append(p.a(), m);
            },
            else => return error.Syntax,
        };
        t.members = members.items;
        t.allowed = allowed.items;
        try p.x.templates.append(p.a(), t);
    }

    fn object(p: *Parser, kind: []const u8, depth: usize) Error!*const Object {
        if (depth > Depth) return error.Syntax;
        const t = p.x.template(kind) orelse {
            if (!p.s.binary and !p.x.strict) return p.unknown(kind);
            return error.UnknownTemplate;
        };
        const o = try p.a().create(Object);
        o.* = .{ .template = t };
        if (try p.s.peek() == .name) o.name = try p.a().dupe(u8, try p.name());
        if (try p.s.next() != .open) return error.Syntax;
        if (try p.s.peek() == .guid) o.guid = (try p.s.next()).guid;
        // named before its body is read, which may refer to it:
        if (o.name.len > 0) try p.x.named.append(p.a(), o);
        var data: std.ArrayListUnmanaged(u8) = .empty;
        const starts = try p.a().alloc(usize, t.members.len);
        try p.layout(t, &data, starts, 0);
        o.data = data.items;
        o.members = starts;
        var children: std.ArrayListUnmanaged(Child) = .empty;
        while (true) switch (try p.s.next()) {
            .close, .end => break,
            .comma, .semicolon => {},
            .open => {
                const c: Child = switch (try p.s.next()) {
                    .name => |n| .{ .object = p.x.find(n) orelse return error.UnknownReference, .reference = true },
                    else => return error.Syntax,
                };
                // { name } or { name guid }:
                while (try p.s.next() != .close) if (try p.s.peek() == .end) return error.Syntax;
                try children.append(p.a(), c);
            },
            .name => |n| try children.append(p.a(), .{ .object = try p.object(n, depth + 1) }),
            else => {}, // extra numbers, as some programs wrote
        };
        o.children = children.items;
        return o;
    }

    // An object of an unknown template: skipped, kept empty
    fn unknown(p: *Parser, kind: []const u8) Error!*const Object {
        const t = try p.a().create(Template);
        t.* = .{ .name = try p.a().dupe(u8, kind), .guid = std.mem.zeroes(GUID), .members = &.{} };
        const o = try p.a().create(Object);
        o.* = .{ .template = t };
        var deep: usize = 0;
        while (true) switch (try p.s.next()) {
            .open => deep += 1,
            .close => {
                deep -|= 1;
                if (deep == 0) return o;
            },
            .name => |n| if (deep == 0) {
                o.name = try p.a().dupe(u8, n);
            },
            .end => return error.UnknownTemplate,
            else => {},
        };
    }

    fn layout(p: *Parser, t: *const Template, out: *std.ArrayListUnmanaged(u8), starts: ?[]usize, depth: usize) Error!void {
        if (depth > Depth) return error.Syntax;
        // member offsets, for the array counts:
        const from = try p.a().alloc(usize, t.members.len);
        for (t.members, 0..) |m, i| {
            from[i] = out.items.len;
            if (starts) |s| s[i] = out.items.len;
            var n: usize = 1;
            for (m.dims) |d| {
                const by: usize = switch (d) {
                    .count => |c| c,
                    .member => |k| blk: {
                        const at = from[k];
                        const size = t.members[k].type.size();
                        if (at + size > out.items.len) return error.Syntax;
                        break :blk std.mem.readVarInt(u32, out.items[at..][0..@min(size, 4)], .little);
                    },
                };
                n = std.math.mul(usize, n, by) catch return error.Syntax;
            }
            if (n > p.s.b.len) return error.Syntax; // more than the file holds
            if (m.type == .template) {
                const of = p.x.template(m.of) orelse return error.UnknownTemplate;
                for (0..n) |_| try p.layout(of, out, null, depth + 1);
            } else for (0..n) |_| try p.value(m.type, out);
        }
    }

    fn value(p: *Parser, kind: Type, out: *std.ArrayListUnmanaged(u8)) Error!void {
        // any number of separators, as old readers accepted:
        while (true) switch (try p.s.peek()) {
            .comma, .semicolon => _ = try p.s.next(),
            else => break,
        };
        // an object that ends too soon gets zeros:
        switch (try p.s.peek()) {
            .close, .open, .end => return out.appendNTimes(p.a(), 0, kind.size()),
            else => {},
        }
        const v = try p.s.next();
        if (kind == .string) {
            const s: [:0]const u8 = switch (v) {
                .string => |s| s,
                .name => |n| try p.a().dupeZ(u8, n),
                else => return error.Syntax,
            };
            return out.appendSlice(p.a(), std.mem.asBytes(&@intFromPtr(s.ptr)));
        }
        const f: f64 = switch (v) {
            .integer => |n| @floatFromInt(@as(i32, @bitCast(n))),
            .float => |x| x,
            else => return error.Syntax,
        };
        switch (kind) {
            .float => try out.appendSlice(p.a(), std.mem.asBytes(&@as(f32, @floatCast(f)))),
            .double => try out.appendSlice(p.a(), std.mem.asBytes(&f)),
            else => {
                const n: u32 = if (v == .integer) v.integer else @bitCast(@as(i32, @intFromFloat(std.math.clamp(f, -2147483648, 2147483647))));
                try out.appendSlice(p.a(), std.mem.asBytes(&n)[0..kind.size()]);
            },
        }
    }
};

// STANDARD DIRECT3D TEMPLATES, which many files use undeclared

pub const standard =
    \\xof 0302txt 0064
    \\template Header {<3D82AB43-62DA-11cf-AB39-0020AF71E433> WORD major; WORD minor; DWORD flags;}
    \\template Vector {<3D82AB5E-62DA-11cf-AB39-0020AF71E433> FLOAT x; FLOAT y; FLOAT z;}
    \\template Coords2d {<F6F23F44-7686-11cf-8F52-0040333594A3> FLOAT u; FLOAT v;}
    \\template Quaternion {<10DD46A3-775B-11cf-8F52-0040333594A3> FLOAT s; Vector v;}
    \\template Matrix4x4 {<F6F23F45-7686-11cf-8F52-0040333594A3> array FLOAT matrix[16];}
    \\template ColorRGBA {<35FF44E0-6C7C-11cf-8F52-0040333594A3> FLOAT red; FLOAT green; FLOAT blue; FLOAT alpha;}
    \\template ColorRGB {<D3E16E81-7835-11cf-8F52-0040333594A3> FLOAT red; FLOAT green; FLOAT blue;}
    \\template IndexedColor {<1630B820-7842-11cf-8F52-0040333594A3> DWORD index; ColorRGBA indexColor;}
    \\template Boolean {<537da6a0-ca37-11d0-941c-0080c80cfa7b> DWORD truefalse;}
    \\template Boolean2d {<4885AE63-78E8-11cf-8F52-0040333594A3> Boolean u; Boolean v;}
    \\template MaterialWrap {<4885AE60-78E8-11cf-8F52-0040333594A3> Boolean u; Boolean v;}
    \\template TextureFilename {<A42790E1-7810-11cf-8F52-0040333594A3> STRING filename;}
    \\template Material {<3D82AB4D-62DA-11cf-AB39-0020AF71E433> ColorRGBA faceColor; FLOAT power; ColorRGB specularColor; ColorRGB emissiveColor; [...]}
    \\template MeshFace {<3D82AB5F-62DA-11cf-AB39-0020AF71E433> DWORD nFaceVertexIndices; array DWORD faceVertexIndices[nFaceVertexIndices];}
    \\template MeshFaceWraps {<ED1EC5C0-C0A8-11d0-941C-0080C80CFA7B> DWORD nFaceWrapValues; array Boolean2d faceWrapValues[nFaceWrapValues];}
    \\template MeshTextureCoords {<F6F23F40-7686-11cf-8F52-0040333594A3> DWORD nTextureCoords; array Coords2d textureCoords[nTextureCoords];}
    \\template MeshMaterialList {<F6F23F42-7686-11cf-8F52-0040333594A3> DWORD nMaterials; DWORD nFaceIndexes; array DWORD faceIndexes[nFaceIndexes]; [Material]}
    \\template MeshNormals {<F6F23F43-7686-11cf-8F52-0040333594A3> DWORD nNormals; array Vector normals[nNormals]; DWORD nFaceNormals; array MeshFace faceNormals[nFaceNormals];}
    \\template MeshVertexColors {<1630B821-7842-11cf-8F52-0040333594A3> DWORD nVertexColors; array IndexedColor vertexColors[nVertexColors];}
    \\template Mesh {<3D82AB44-62DA-11cf-AB39-0020AF71E433> DWORD nVertices; array Vector vertices[nVertices]; DWORD nFaces; array MeshFace faces[nFaces]; [...]}
    \\template FrameTransformMatrix {<F6F23F41-7686-11cf-8F52-0040333594A3> Matrix4x4 frameMatrix;}
    \\template Frame {<3D82AB46-62DA-11cf-AB39-0020AF71E433> [...]}
    \\template FloatKeys {<10DD46A9-775B-11cf-8F52-0040333594A3> DWORD nValues; array FLOAT values[nValues];}
    \\template TimedFloatKeys {<F406B180-7B3B-11cf-8F52-0040333594A3> DWORD time; FloatKeys tfkeys;}
    \\template AnimationKey {<10DD46A8-775B-11cf-8F52-0040333594A3> DWORD keyType; DWORD nKeys; array TimedFloatKeys keys[nKeys];}
    \\template AnimationOptions {<E2BF56C0-840F-11cf-8F52-0040333594A3> DWORD openclosed; DWORD positionquality;}
    \\template Animation {<3D82AB4F-62DA-11cf-AB39-0020AF71E433> [...]}
    \\template AnimationSet {<3D82AB50-62DA-11cf-AB39-0020AF71E433> [Animation]}
    \\template XSkinMeshHeader {<3CF169CE-FF7C-44ab-93C0-F78F62D172E2> WORD nMaxSkinWeightsPerVertex; WORD nMaxSkinWeightsPerFace; WORD nBones;}
    \\template VertexDuplicationIndices {<B8D65549-D7C9-4995-89CF-53A9A8B031E3> DWORD nIndices; DWORD nOriginalVertices; array DWORD indices[nIndices];}
    \\template SkinWeights {<6F0D123B-BAD2-4167-A0D0-80224F25FABB> STRING transformNodeName; DWORD nWeights; array DWORD vertexIndices[nWeights]; array FLOAT weights[nWeights]; Matrix4x4 matrixOffset;}
;

// WRITING templates and objects in text or binary form

pub const Writer = struct {
    out: std.ArrayListUnmanaged(u8) = .empty,
    a: Allocator,
    binary: bool,

    pub fn header(w: *Writer) !void {
        try w.out.appendSlice(w.a, if (w.binary) "xof 0303bin 0032" else "xof 0303txt 0032\n");
    }

    fn text(w: *Writer, comptime f: []const u8, args: anytype) !void {
        try w.out.writer(w.a).print(f, args);
    }

    fn int(w: *Writer, comptime T: type, v: T) !void {
        try w.out.appendSlice(w.a, std.mem.asBytes(&v));
    }

    fn name(w: *Writer, s: []const u8) !void {
        if (!w.binary) return w.text("{s}", .{s});
        try w.int(u16, 1);
        try w.int(u32, @intCast(s.len));
        try w.out.appendSlice(w.a, s);
    }

    fn token(w: *Writer, code: u16, as: []const u8) !void {
        if (w.binary) try w.int(u16, code) else try w.out.appendSlice(w.a, as);
    }

    fn guid(w: *Writer, g: GUID) !void {
        if (w.binary) {
            try w.int(u16, 5);
            return w.out.appendSlice(w.a, std.mem.asBytes(&g));
        }
        try w.text("<{X:0>8}-{X:0>4}-{X:0>4}-{X:0>2}{X:0>2}-", .{ g.a, g.b, g.c, g.d[0], g.d[1] });
        for (g.d[2..]) |b| try w.text("{X:0>2}", .{b});
        try w.text(">", .{});
    }

    const words = [_]struct { u16, []const u8 }{ .{ 40, "WORD" }, .{ 41, "DWORD" }, .{ 42, "FLOAT" }, .{ 43, "DOUBLE" }, .{ 44, "CHAR" }, .{ 45, "UCHAR" }, .{ 46, "SWORD" }, .{ 47, "SDWORD" }, .{ 49, "STRING" } };

    pub fn template(w: *Writer, t: *const Template) !void {
        try w.token(31, "template ");
        try w.name(t.name);
        try w.token(10, " {\n ");
        try w.guid(t.guid);
        if (!w.binary) try w.text("\n", .{});
        for (t.members) |m| {
            if (!w.binary) try w.text(" ", .{});
            if (m.dims.len > 0) try w.token(52, "array ");
            if (m.type == .template) try w.name(m.of) else {
                const k = words[@intFromEnum(m.type)];
                try w.token(k[0], k[1]);
            }
            if (!w.binary) try w.text(" ", .{});
            try w.name(m.name);
            for (m.dims) |d| {
                try w.token(14, "[");
                switch (d) {
                    .count => |n| if (w.binary) {
                        try w.int(u16, 3);
                        try w.int(u32, n);
                    } else try w.text("{d}", .{n}),
                    .member => |k| try w.name(t.members[k].name),
                }
                try w.token(15, "]");
            }
            try w.token(20, ";\n");
        }
        if (t.open or t.allowed.len > 0) {
            if (!w.binary) try w.text(" ", .{});
            try w.token(14, "[");
            if (t.open) {
                if (w.binary) {
                    for (0..3) |_| try w.int(u16, 18);
                } else try w.text("...", .{});
            } else for (t.allowed, 0..) |n, i| {
                if (i > 0) try w.token(19, ", ");
                try w.name(n);
            }
            try w.token(15, "]\n");
        }
        try w.token(11, "}\n\n");
    }

    pub fn object(w: *Writer, x: *const File, o: *const Object) !void {
        try w.name(o.template.name);
        if (o.name.len > 0) {
            if (!w.binary) try w.text(" ", .{});
            try w.name(o.name);
        }
        try w.token(10, " {\n");
        if (o.guid) |g| {
            try w.guid(g);
            if (!w.binary) try w.text("\n", .{});
        }
        var at: usize = 0;
        try w.members(x, o.template, o.data, &at);
        for (o.children) |c| {
            if (!c.reference) {
                try w.object(x, c.object);
                continue;
            }
            try w.token(10, "{");
            try w.name(c.object.name);
            try w.token(11, "}\n");
        }
        try w.token(11, "}\n\n");
    }

    fn members(w: *Writer, x: *const File, t: *const Template, data: []const u8, at: *usize) Allocator.Error!void {
        const from = try w.a.alloc(usize, t.members.len);
        defer w.a.free(from);
        for (t.members, from) |m, *f| {
            f.* = at.*;
            var n: usize = 1;
            for (m.dims) |d| n *|= switch (d) {
                .count => |c| c,
                .member => |k| blk: {
                    const size = @min(4, t.members[k].type.size());
                    break :blk if (from[k] + size > data.len) 0 else std.mem.readVarInt(u32, data[from[k]..][0..size], .little);
                },
            };
            // binary numbers go in integer (6) or float (7) lists:
            const listed = w.binary and m.type != .template and m.type != .string;
            const floats = m.type == .float or m.type == .double;
            if (listed) {
                try w.int(u16, if (floats) 7 else 6);
                try w.int(u32, @intCast(n));
            }
            const of = if (m.type == .template) x.template(m.of) else null;
            for (0..n) |i| {
                if (at.* >= data.len) break;
                if (!w.binary and i > 0) try w.out.appendSlice(w.a, if (n > 4 and i % 8 == 0 or of != null) ",\n" else ", ");
                if (of) |q| {
                    try w.members(x, q, data, at);
                    continue;
                }
                const size = m.type.size();
                if (at.* + size > data.len) break;
                const p = data[at.*..][0..size];
                at.* += size;
                switch (m.type) {
                    .string => {
                        const s = std.mem.span(@as([*:0]const u8, @ptrFromInt(std.mem.readInt(usize, p[0..@sizeOf(usize)], .little))));
                        if (w.binary) {
                            try w.int(u16, 2);
                            try w.int(u32, @intCast(s.len));
                            try w.out.appendSlice(w.a, s);
                            try w.int(u16, 20);
                        } else {
                            try w.text("\"", .{});
                            for (s) |c| try w.text("{s}", .{if (c == '\\') "\\\\" else &[1]u8{c}});
                            try w.text("\"", .{});
                        }
                    },
                    .float, .double => {
                        const v: f64 = if (size == 4) @as(f32, @bitCast(std.mem.readInt(u32, p[0..4], .little))) else @bitCast(std.mem.readInt(u64, p[0..8], .little));
                        if (w.binary) try w.int(f32, @floatCast(v)) else try w.text("{d:.6}", .{v});
                    },
                    else => {
                        const v = std.mem.readVarInt(u32, p, .little);
                        if (w.binary) try w.int(u32, v) else if (m.type == .sdword) try w.text("{d}", .{@as(i32, @bitCast(v))}) else try w.text("{d}", .{v});
                    },
                }
            }
            if (!w.binary) try w.text("{s}", .{if (n > 4 or of != null) ";\n" else ";"});
        }
    }
};
