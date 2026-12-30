// zlint: source checks Zig doesn't make (tests/lint/zlint-tests.py)
//   zig run tools/zlint.zig -- [FOLDER|FILE...]  (src sys libs apps games)
// Errors (exit code 1): a file's array copied whole on each use,
// as Zig evaluates the array before the index or loops over its
// value: array[f(x)] and for (array), also for (x.field) of a field
// declared as an array; at least min_copy bytes, or of a size not
// worked out. Warnings: what runs with interrupts off or a lock
// taken (const x = disable() / lock() / take(), until restore(x) /
// unlock(x) / give(x)): calls that sleep, allocate, print or do I/O,
// and loops of at least min_turns turns (declared sizes, nested ones
// multiplied) or of unknown length; arrays of at least min_param
// bytes passed or returned by value. Not counted: a loop that spins
// for the lock itself (cmpxchg in its condition) and one that gives
// the lock back inside. "zlint ok: REASON" on the line or the
// line above silences one.
const std = @import("std");
const Ast = std.zig.Ast;

const min_copy = 64;
const min_turns = 64;
const min_param = 256;
const default_roots = [_][]const u8{ "src", "sys", "libs", "apps", "games" };

// Calls that don't belong where interrupts are off or a lock is held
const slow_calls = [_][]const u8{
    "sleep",   "delayUs",  "delay",      "napUntil", "print",      "printf",
    "eprintf", "bufPrint", "allocPrint", "alloc",    "allocPages", "freePages",
    "devRead", "devWrite", "drawRgb",    "draw",     "yieldNow",
};

const Array = struct { len: ?u64, bytes: ?u64 };

const File = struct {
    path: []const u8,
    source: [:0]const u8,
    tree: Ast,
    consts: std.StringHashMap(u64),
    // Constants in containers and functions; null: the name
    // has two values (shadowed: not judged)
    inner: std.StringHashMap(?u64),
    arrays: std.StringHashMap(Array), // file-level `var` arrays
    types: std.StringHashMap(Ast.Node.Index), // file-level struct, union, enum
};

var gpa_state = std.heap.ArenaAllocator.init(std.heap.page_allocator);
const gpa = gpa_state.allocator();

// Fields declared as arrays in any file, by name; null: also
// declared otherwise somewhere (a name too common to judge)
var field_arrays: std.StringHashMap(?Array) = undefined;
var errors: usize = 0;
var warnings: usize = 0;

pub fn main() !void {
    field_arrays = std.StringHashMap(?Array).init(gpa);
    reported = std.StringHashMap(void).init(gpa);
    const args = try std.process.argsAlloc(gpa);
    var paths = std.ArrayList([]const u8).init(gpa);
    const roots: []const []const u8 = if (args.len > 1) args[1..] else &default_roots;
    for (roots) |r| try collect(r, &paths);
    std.mem.sort([]const u8, paths.items, {}, struct {
        fn less(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.lessThan(u8, a, b);
        }
    }.less);

    var files = std.ArrayList(File).init(gpa);
    for (paths.items) |p| {
        const source = std.fs.cwd().readFileAllocOptions(gpa, p, 64 << 20, null, 1, 0) catch continue;
        const tree = try Ast.parse(gpa, source, .zig);
        if (tree.errors.len > 0) continue; // zig fmt and the compiler report those
        var f: File = .{
            .path = p,
            .source = source,
            .tree = tree,
            .consts = std.StringHashMap(u64).init(gpa),
            .inner = std.StringHashMap(?u64).init(gpa),
            .arrays = std.StringHashMap(Array).init(gpa),
            .types = std.StringHashMap(Ast.Node.Index).init(gpa),
        };
        try declarations(&f);
        try files.append(f);
    }
    for (files.items) |*f| try fieldArrays(f);
    for (files.items) |*f| {
        try copies(f);
        try sections(f);
        try params(f);
    }
    std.debug.print("zlint: {d} files, {d} errors, {d} warnings\n", .{ files.items.len, errors, warnings });
    if (errors > 0) std.process.exit(1);
}

// The .zig files under root (third-party vendor/ folders aside)
fn collect(root: []const u8, out: *std.ArrayList([]const u8)) !void {
    if (std.mem.endsWith(u8, root, ".zig")) return out.append(root);
    var dir = std.fs.cwd().openDir(root, .{ .iterate = true }) catch return;
    defer dir.close();
    var walker = try dir.walk(gpa);
    while (try walker.next()) |e| {
        if (e.kind != .file or !std.mem.endsWith(u8, e.path, ".zig")) continue;
        if (std.mem.indexOf(u8, e.path, "vendor") != null) continue;
        try out.append(try std.fs.path.join(gpa, &.{ root, e.path }));
    }
}

// FILE-LEVEL DECLARATIONS

fn declarations(f: *File) !void {
    const t = &f.tree;
    const tags = t.nodes.items(.tag);
    // Constants first, again until nothing new (any order):
    var changed = true;
    while (changed) {
        changed = false;
        for (t.rootDecls()) |d| {
            const v = t.fullVarDecl(d) orelse continue;
            if (t.tokens.items(.tag)[v.ast.mut_token] != .keyword_const) continue;
            const name = t.tokenSlice(v.ast.mut_token + 1);
            if (f.consts.contains(name) or v.ast.init_node == 0) continue;
            if (eval(f, v.ast.init_node)) |n| {
                try f.consts.put(name, n);
                changed = true;
            }
        }
    }
    // Then the inner ones, the same way:
    changed = true;
    while (changed) {
        changed = false;
        for (0..t.nodes.len) |i| {
            const v = t.fullVarDecl(@intCast(i)) orelse continue;
            if (t.tokens.items(.tag)[v.ast.mut_token] != .keyword_const) continue;
            const name = t.tokenSlice(v.ast.mut_token + 1);
            if (f.consts.contains(name) or v.ast.init_node == 0) continue;
            const n = eval(f, v.ast.init_node) orelse continue;
            const entry = try f.inner.getOrPut(name);
            if (!entry.found_existing) {
                entry.value_ptr.* = n;
                changed = true;
            } else if (entry.value_ptr.*) |old| {
                if (old != n) {
                    entry.value_ptr.* = null;
                    changed = true;
                }
            }
        }
    }
    for (t.rootDecls()) |d| {
        const v = t.fullVarDecl(d) orelse continue;
        const name = t.tokenSlice(v.ast.mut_token + 1);
        if (v.ast.init_node != 0) switch (tags[v.ast.init_node]) {
            .container_decl, .container_decl_trailing, .container_decl_two, .container_decl_two_trailing, .container_decl_arg, .container_decl_arg_trailing, .tagged_union, .tagged_union_trailing, .tagged_union_two, .tagged_union_two_trailing, .tagged_union_enum_tag, .tagged_union_enum_tag_trailing => try f.types.put(name, v.ast.init_node),
            else => {},
        };
    }
    for (t.rootDecls()) |d| {
        const v = t.fullVarDecl(d) orelse continue;
        if (t.tokens.items(.tag)[v.ast.mut_token] != .keyword_var) continue;
        const name = t.tokenSlice(v.ast.mut_token + 1);
        if (arrayOf(f, v.ast.type_node, v.ast.init_node)) |a| try f.arrays.put(name, a);
    }
}

// An array variable's length and bytes, from its type or its value
fn arrayOf(f: *File, type_node: Ast.Node.Index, init: Ast.Node.Index) ?Array {
    const t = &f.tree;
    if (type_node != 0) {
        const at = t.fullArrayType(type_node) orelse return null;
        const len = eval(f, at.ast.elem_count);
        const each = sizeOf(f, at.ast.elem_type, 0);
        return .{ .len = len, .bytes = mulOpt(len, each) };
    }
    if (init == 0) return null;
    const tags = t.nodes.items(.tag);
    const data = t.nodes.items(.data);
    var buf: [2]Ast.Node.Index = undefined;
    if (tags[init] == .array_mult) {
        // [_]T{x} ** n
        const lhs = t.fullArrayInit(&buf, data[init].lhs) orelse return .{ .len = null, .bytes = null };
        const times = eval(f, data[init].rhs);
        const len = mulOpt(lhs.ast.elements.len, times);
        const each = if (lhs.ast.type_expr != 0) elemOf(f, lhs.ast.type_expr) else null;
        return .{ .len = len, .bytes = mulOpt(len, each) };
    }
    if (t.fullArrayInit(&buf, init)) |ai| {
        if (ai.ast.type_expr == 0) return null; // .{...}: a tuple or a struct
        if (t.fullArrayType(ai.ast.type_expr) == null) return null;
        const len: u64 = ai.ast.elements.len;
        return .{ .len = len, .bytes = mulOpt(len, elemOf(f, ai.ast.type_expr)) };
    }
    return null;
}

fn elemOf(f: *File, array_type: Ast.Node.Index) ?u64 {
    const at = f.tree.fullArrayType(array_type) orelse return null;
    return sizeOf(f, at.ast.elem_type, 0);
}

fn mulOpt(a: anytype, b: ?u64) ?u64 {
    const x: u64 = if (@TypeOf(a) == ?u64) (a orelse return null) else @intCast(a);
    const y = b orelse return null;
    return std.math.mul(u64, x, y) catch null;
}

// An integer from literals, the file's constants and + - * / << ( )
fn eval(f: *File, n: Ast.Node.Index) ?u64 {
    if (n == 0) return null;
    const t = &f.tree;
    const data = t.nodes.items(.data);
    switch (t.nodes.items(.tag)[n]) {
        .number_literal => {
            const s = t.tokenSlice(t.nodes.items(.main_token)[n]);
            var clean: [64]u8 = undefined;
            var len: usize = 0;
            for (s) |c| {
                if (c == '_') continue;
                if (len == clean.len) return null;
                clean[len] = c;
                len += 1;
            }
            return std.fmt.parseInt(u64, clean[0..len], 0) catch null;
        },
        .identifier => {
            const name = t.tokenSlice(t.nodes.items(.main_token)[n]);
            return f.consts.get(name) orelse (f.inner.get(name) orelse return null);
        },
        .grouped_expression => return eval(f, data[n].lhs),
        .add => return std.math.add(u64, eval(f, data[n].lhs) orelse return null, eval(f, data[n].rhs) orelse return null) catch null,
        .sub => return std.math.sub(u64, eval(f, data[n].lhs) orelse return null, eval(f, data[n].rhs) orelse return null) catch null,
        .mul => return std.math.mul(u64, eval(f, data[n].lhs) orelse return null, eval(f, data[n].rhs) orelse return null) catch null,
        .div => {
            const b = eval(f, data[n].rhs) orelse return null;
            return if (b == 0) null else (eval(f, data[n].lhs) orelse return null) / b;
        },
        .shl => {
            const b = eval(f, data[n].rhs) orelse return null;
            return if (b >= 64) null else (eval(f, data[n].lhs) orelse return null) << @intCast(b);
        },
        else => return null,
    }
}

// Bytes of a type (fields summed, without padding): null if unknown
fn sizeOf(f: *File, n: Ast.Node.Index, depth: u32) ?u64 {
    if (n == 0 or depth > 8) return null;
    const t = &f.tree;
    const data = t.nodes.items(.data);
    switch (t.nodes.items(.tag)[n]) {
        .identifier => {
            const name = t.tokenSlice(t.nodes.items(.main_token)[n]);
            const prims = [_]struct { []const u8, u64 }{
                .{ "u8", 1 },    .{ "i8", 1 },    .{ "bool", 1 },  .{ "u16", 2 },   .{ "i16", 2 },   .{ "f16", 2 },
                .{ "u32", 4 },   .{ "i32", 4 },   .{ "f32", 4 },   .{ "u64", 8 },   .{ "i64", 8 },   .{ "f64", 8 },
                .{ "usize", 8 }, .{ "isize", 8 }, .{ "u128", 16 }, .{ "i128", 16 }, .{ "c_int", 4 }, .{ "c_uint", 4 },
            };
            for (prims) |p| if (std.mem.eql(u8, p[0], name)) return p[1];
            if (f.types.get(name)) |decl| return containerSize(f, decl, depth + 1);
            return null;
        },
        .optional_type => {
            const child = data[n].lhs;
            if (t.fullPtrType(child) != null) return 8;
            const s = sizeOf(f, child, depth + 1) orelse return null;
            return if (s <= 8) s * 2 else s + 8;
        },
        .ptr_type_aligned, .ptr_type_sentinel, .ptr_type, .ptr_type_bit_range => {
            const p = t.fullPtrType(n) orelse return null;
            return if (p.size == .slice) 16 else 8;
        },
        .array_type, .array_type_sentinel => {
            const at = t.fullArrayType(n) orelse return null;
            return mulOpt(eval(f, at.ast.elem_count), sizeOf(f, at.ast.elem_type, depth + 1));
        },
        .container_decl, .container_decl_trailing, .container_decl_two, .container_decl_two_trailing => return containerSize(f, n, depth + 1),
        else => return null,
    }
}

fn containerSize(f: *File, n: Ast.Node.Index, depth: u32) ?u64 {
    const t = &f.tree;
    var buf: [2]Ast.Node.Index = undefined;
    const c = t.fullContainerDecl(&buf, n) orelse return null;
    const kind = t.tokens.items(.tag)[c.ast.main_token];
    if (kind == .keyword_enum) return 4;
    var total: u64 = 0;
    var largest: u64 = 0;
    for (c.ast.members) |m| {
        const field = t.fullContainerField(m) orelse continue;
        const s = sizeOf(f, field.ast.type_expr, depth + 1) orelse return null;
        total += s;
        largest = @max(largest, s);
    }
    return if (kind == .keyword_union) largest + 8 else total;
}

// Fields declared as arrays, in every file
fn fieldArrays(f: *File) !void {
    const t = &f.tree;
    for (0..t.nodes.len) |i| {
        const field = t.fullContainerField(@intCast(i)) orelse continue;
        if (field.ast.tuple_like) continue;
        const name = t.tokenSlice(field.ast.main_token);
        const at = t.fullArrayType(field.ast.type_expr);
        const entry = try field_arrays.getOrPut(name);
        if (at == null) {
            entry.value_ptr.* = null; // also declared otherwise: too common to judge
            continue;
        }
        if (entry.found_existing and entry.value_ptr.* == null) continue;
        const len = eval(f, at.?.ast.elem_count);
        entry.value_ptr.* = .{ .len = len, .bytes = mulOpt(len, sizeOf(f, at.?.ast.elem_type, 0)) };
    }
}

// REPORTS

fn lineOf(f: *File, token: Ast.TokenIndex) usize {
    const at = f.tree.tokens.items(.start)[token];
    return std.mem.count(u8, f.source[0..at], "\n") + 1;
}

// "zlint ok:" on that line or the one above
fn silenced(f: *File, line: usize) bool {
    var it = std.mem.splitScalar(u8, f.source, '\n');
    var n: usize = 1;
    while (it.next()) |l| : (n += 1) {
        if (n + 1 < line) continue;
        if (std.mem.indexOf(u8, l, "zlint ok:") != null) return true;
        if (n >= line) return false;
    }
    return false;
}

// Each message once (a function's prototype is seen twice, a
// loop may be in two sections)
var reported: std.StringHashMap(void) = undefined;

fn report(f: *File, token: Ast.TokenIndex, err: bool, comptime fmt: []const u8, args: anytype) void {
    const line = lineOf(f, token);
    if (silenced(f, line)) return;
    const text = std.fmt.allocPrint(gpa, "{s}:{d}: {s}: " ++ fmt, .{ f.path, line, if (err) "error" else "warning" } ++ args) catch return;
    const seen = reported.getOrPut(text) catch return;
    if (seen.found_existing) return;
    if (err) errors += 1 else warnings += 1;
    std.debug.print("{s}\n", .{text});
}

fn sizeText(buf: []u8, a: ?Array) []const u8 {
    const x = a orelse return "of unknown size";
    const b = x.bytes orelse return "of unknown size";
    return std.fmt.bufPrint(buf, "of {d} bytes", .{b}) catch "?";
}

fn bigEnough(a: ?Array) bool {
    const x = a orelse return true;
    return (x.bytes orelse return true) >= min_copy;
}

// ARRAYS COPIED

fn copies(f: *File) !void {
    const t = &f.tree;
    const tags = t.nodes.items(.tag);
    const data = t.nodes.items(.data);
    const toks = t.tokens.items(.tag);
    var buf: [32]u8 = undefined;
    for (0..t.nodes.len) |i| {
        const n: Ast.Node.Index = @intCast(i);
        switch (tags[n]) {
            .array_access => {
                const lhs = data[n].lhs;
                if (tags[lhs] != .identifier) continue;
                const name = t.tokenSlice(t.nodes.items(.main_token)[lhs]);
                const a = f.arrays.get(name) orelse continue;
                if (!bigEnough(a) or !hasCall(f, data[n].rhs)) continue;
                // &array[f(x)] and array[f(x)].field = v use the place, no copy:
                const first = t.firstToken(n);
                if (first > 0 and toks[first - 1] == .ampersand) continue;
                if (assigned(f, t.lastToken(n) + 1)) continue;
                report(f, first, true, "{s} ({s}) is copied: indexed with a call; compute the index first", .{ name, sizeText(&buf, a) });
            },
            .for_simple, .@"for" => {
                const loop = t.fullFor(n) orelse continue;
                for (loop.ast.inputs) |in| {
                    switch (tags[in]) {
                        .identifier => {
                            const name = t.tokenSlice(t.nodes.items(.main_token)[in]);
                            const a = f.arrays.get(name) orelse continue;
                            if (!bigEnough(a)) continue;
                            report(f, t.firstToken(in), true, "{s} ({s}) is copied: looped over by value; use for ({s}[0..]) or for (&{s}) |*x|", .{ name, sizeText(&buf, a), name, name });
                        },
                        .field_access => {
                            const name = t.tokenSlice(data[in].rhs);
                            const a = (field_arrays.get(name) orelse continue) orelse continue;
                            if (!bigEnough(a)) continue;
                            report(f, t.firstToken(in), true, "field {s} ({s}) is copied: looped over by value; use for (...{s}[0..]) or for (&...{s}) |*x|", .{ name, sizeText(&buf, a), name, name });
                        },
                        else => {},
                    }
                }
            },
            else => {},
        }
    }
}

// A call within the node (a name followed by "(", builtins aside)
fn hasCall(f: *File, n: Ast.Node.Index) bool {
    const t = &f.tree;
    const toks = t.tokens.items(.tag);
    var i = t.firstToken(n);
    const last = t.lastToken(n);
    while (i < last) : (i += 1) {
        if (toks[i] == .identifier and toks[i + 1] == .l_paren) return true;
    }
    return false;
}

// After an element: .fields, then an assignment
fn assigned(f: *File, from: Ast.TokenIndex) bool {
    const toks = f.tree.tokens.items(.tag);
    var j = from;
    while (j + 1 < toks.len and toks[j] == .period and toks[j + 1] == .identifier) j += 2;
    if (j >= toks.len) return false;
    return switch (toks[j]) {
        .equal, .plus_equal, .minus_equal, .asterisk_equal, .slash_equal, .percent_equal, .ampersand_equal, .pipe_equal, .caret_equal, .plus_percent_equal, .minus_percent_equal, .asterisk_percent_equal, .angle_bracket_angle_bracket_left_equal, .angle_bracket_angle_bracket_right_equal, .plus_pipe_equal, .minus_pipe_equal, .asterisk_pipe_equal, .angle_bracket_angle_bracket_left_pipe_equal => true,
        else => false,
    };
}

// SECTIONS WITH INTERRUPTS OFF OR A LOCK TAKEN

const takers = [_][]const u8{ "disable", "lock", "take" };
const givers = [_][]const u8{ "restore", "unlock", "give" };

fn isAny(s: []const u8, list: []const []const u8) bool {
    for (list) |x| if (std.mem.eql(u8, s, x)) return true;
    return false;
}

fn sections(f: *File) !void {
    const t = &f.tree;
    const toks = t.tokens.items(.tag);
    // Loops by their keyword
    var loops = std.AutoHashMap(Ast.TokenIndex, Ast.Node.Index).init(gpa);
    const tags = t.nodes.items(.tag);
    for (0..t.nodes.len) |i| {
        switch (tags[i]) {
            .for_simple, .@"for", .while_simple, .while_cont, .@"while" => try loops.put(t.nodes.items(.main_token)[i], @intCast(i)),
            else => {},
        }
    }
    var i: Ast.TokenIndex = 3;
    while (i + 2 < toks.len) : (i += 1) {
        // const x = a.b.disable();
        if (toks[i] != .identifier or !isAny(t.tokenSlice(i), &takers)) continue;
        if (toks[i + 1] != .l_paren or toks[i + 2] != .r_paren) continue;
        var k = i;
        while (k >= 2 and toks[k - 1] == .period and toks[k - 2] == .identifier) k -= 2;
        if (k < 3 or toks[k - 1] != .equal or toks[k - 2] != .identifier) continue;
        if (toks[k - 3] != .keyword_const and toks[k - 3] != .keyword_var) continue;
        const held = t.tokenSlice(k - 2);
        const start = i + 3;
        // Until its give, or the block's end if that is deferred:
        var end: Ast.TokenIndex = start;
        var depth: u32 = 0;
        var deferred = false;
        while (end < toks.len) : (end += 1) {
            switch (toks[end]) {
                .l_brace => depth += 1,
                .r_brace => {
                    if (depth == 0) break;
                    depth -= 1;
                },
                .identifier => if (!deferred and isAny(t.tokenSlice(end), &givers) and end + 3 < toks.len and toks[end + 1] == .l_paren and
                    toks[end + 2] == .identifier and std.mem.eql(u8, t.tokenSlice(end + 2), held) and toks[end + 3] == .r_paren)
                {
                    if (toks[end - 1] == .keyword_defer) {
                        deferred = true;
                    } else break;
                },
                else => {},
            }
        }
        try section(f, &loops, t.tokenSlice(i), start, end);
    }
}

fn section(f: *File, loops: *std.AutoHashMap(Ast.TokenIndex, Ast.Node.Index), taker: []const u8, start: Ast.TokenIndex, end: Ast.TokenIndex) !void {
    const t = &f.tree;
    const toks = t.tokens.items(.tag);
    const what = if (std.mem.eql(u8, taker, "disable")) "interrupts off" else "a lock taken";
    var j = start;
    while (j < end) : (j += 1) {
        if (toks[j] == .identifier and toks[j + 1] == .l_paren and isAny(t.tokenSlice(j), &slow_calls) and
            (j == 0 or toks[j - 1] != .keyword_fn))
        {
            report(f, j, false, "{s} with {s} (from line {d})", .{ t.tokenSlice(j), what, lineOf(f, start) });
        }
        if (toks[j] != .keyword_for and toks[j] != .keyword_while) continue;
        const node = loops.get(j) orelse continue;
        // The lock given back inside: each turn takes it anew
        if (t.lastToken(node) >= end) continue;
        if (spins(f, node)) continue;
        const own = turns(f, node);
        // Loops around it within the section multiply it:
        var total: ?u64 = own;
        var it = loops.iterator();
        while (it.next()) |e| {
            const outer = e.value_ptr.*;
            if (e.key_ptr.* < start or e.key_ptr.* >= j) continue;
            if (t.lastToken(outer) < t.lastToken(node)) continue;
            total = mulOpt(total, turns(f, outer));
        }
        if (own == null) {
            report(f, j, false, "a loop of unknown length with {s} (from line {d})", .{ what, lineOf(f, start) });
        } else if ((total orelse own.?) >= min_turns) {
            report(f, j, false, "a loop of {d} turns ({d} with the loops around it) with {s} (from line {d})", .{ own.?, total orelse own.?, what, lineOf(f, start) });
        }
    }
}

// How often a loop runs, by declared sizes and constants
fn turns(f: *File, n: Ast.Node.Index) ?u64 {
    const t = &f.tree;
    const tags = t.nodes.items(.tag);
    const data = t.nodes.items(.data);
    if (t.fullFor(n)) |loop| {
        for (loop.ast.inputs) |in0| {
            var in = in0;
            if (tags[in] == .address_of) in = data[in].lhs;
            switch (tags[in]) {
                .for_range => {
                    const to = eval(f, data[in].rhs) orelse continue;
                    const from = eval(f, data[in].lhs) orelse 0;
                    return to -| from;
                },
                .identifier => if (f.arrays.get(t.tokenSlice(t.nodes.items(.main_token)[in]))) |a| {
                    if (a.len) |len| return len;
                },
                .field_access => if (field_arrays.get(t.tokenSlice(data[in].rhs))) |entry| {
                    if (entry) |a| if (a.len) |len| return len;
                },
                else => {},
            }
        }
        return null;
    }
    const w = t.fullWhile(n) orelse return null;
    return bound(f, w.ast.cond_expr);
}

// while (i < N), while (i <= N), while (i != N); with "and"
// the smaller bound of its sides
fn bound(f: *File, c: Ast.Node.Index) ?u64 {
    const t = &f.tree;
    const data = t.nodes.items(.data);
    switch (t.nodes.items(.tag)[c]) {
        .less_than, .less_or_equal, .bang_equal => return eval(f, data[c].rhs),
        .bool_and => {
            const a = bound(f, data[c].lhs);
            const b = bound(f, data[c].rhs);
            if (a != null and b != null) return @min(a.?, b.?);
            return a orelse b;
        },
        .grouped_expression => return bound(f, data[c].lhs),
        else => return null,
    }
}

// A while loop that waits for the lock itself:
// cmpxchgWeak or cmpxchgStrong in its condition
fn spins(f: *File, n: Ast.Node.Index) bool {
    const t = &f.tree;
    const w = t.fullWhile(n) orelse return false;
    const toks = t.tokens.items(.tag);
    var i = t.firstToken(w.ast.cond_expr);
    const last = t.lastToken(w.ast.cond_expr);
    while (i <= last) : (i += 1) {
        if (toks[i] != .identifier) continue;
        const name = t.tokenSlice(i);
        if (std.mem.eql(u8, name, "cmpxchgWeak") or std.mem.eql(u8, name, "cmpxchgStrong")) return true;
    }
    return false;
}

// ARRAYS BY VALUE AS PARAMETERS OR RESULTS

fn params(f: *File) !void {
    const t = &f.tree;
    var buf: [1]Ast.Node.Index = undefined;
    for (0..t.nodes.len) |i| {
        const proto = t.fullFnProto(&buf, @intCast(i)) orelse continue;
        var it = proto.iterate(t);
        while (it.next()) |p| {
            if (p.type_expr == 0 or t.fullArrayType(p.type_expr) == null) continue;
            const s = sizeOf(f, p.type_expr, 0) orelse continue;
            if (s >= min_param) report(f, t.firstToken(p.type_expr), false, "an array of {d} bytes passed by value; pass a pointer", .{s});
        }
        const r = proto.ast.return_type;
        if (r != 0 and t.fullArrayType(r) != null) {
            const s = sizeOf(f, r, 0) orelse continue;
            if (s >= min_param) report(f, t.firstToken(r), false, "an array of {d} bytes returned by value", .{s});
        }
    }
}
