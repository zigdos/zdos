// Cell formulas (ECMA-376 part 1, 18.17)
const std = @import("std");
const numfmt = @import("numfmt.zig");
const text = @import("text.zig");

const Allocator = std.mem.Allocator;

pub const max_rows: u32 = 1048576;
pub const max_cols: u32 = 16384;

// VALUES

pub const ErrorCode = enum(u8) { null_, div0, value, ref, name, num, na };

const error_texts = [_][]const u8{ "#NULL!", "#DIV/0!", "#VALUE!", "#REF!", "#NAME?", "#NUM!", "#N/A" };

pub fn errorText(e: ErrorCode) []const u8 {
    return error_texts[@intFromEnum(e)];
}

pub fn parseError(s: []const u8) ?ErrorCode {
    for (error_texts, 0..) |t, i| {
        if (std.ascii.eqlIgnoreCase(s, t)) return @enumFromInt(i);
    }
    return null;
}

pub const Value = union(enum) {
    empty,
    number: f64,
    string: []const u8,
    boolean: bool,
    err: ErrorCode,

    pub fn eql(a: Value, b: Value) bool {
        return switch (a) {
            .empty => b == .empty,
            .number => |x| b == .number and (x == b.number or @abs(x - b.number) <= 1e-12 * @max(@abs(x), @abs(b.number))),
            .string => |x| b == .string and std.mem.eql(u8, x, b.string),
            .boolean => |x| b == .boolean and x == b.boolean,
            .err => |x| b == .err and x == b.err,
        };
    }
};

// A rectangle of cells, 0-based, inclusive:
pub const Area = struct {
    sheet: u32,
    r1: u32,
    c1: u32,
    r2: u32,
    c2: u32,

    pub fn contains(a: Area, sheet: u32, r: u32, c: u32) bool {
        return sheet == a.sheet and r >= a.r1 and r <= a.r2 and c >= a.c1 and c <= a.c2;
    }
};

// CELL NAMES

// 0 -> "A", 27 -> "AB"
pub fn colName(buf: []u8, col: u32) []const u8 {
    var tmp: [4]u8 = undefined;
    var n: usize = 0;
    var c = col + 1;
    while (c > 0 and n < 4) {
        c -= 1;
        tmp[n] = 'A' + @as(u8, @intCast(c % 26));
        n += 1;
        c /= 26;
    }
    const k = @min(n, buf.len);
    for (0..k) |i| buf[i] = tmp[n - 1 - i];
    return buf[0..k];
}

pub fn cellName(buf: []u8, row: u32, col: u32) []const u8 {
    var cb: [4]u8 = undefined;
    return std.fmt.bufPrint(buf, "{s}{d}", .{ colName(&cb, col), row + 1 }) catch buf[0..0];
}

// "B12" -> row 11, col 1 ($ allowed):
pub fn parseCell(s_in: []const u8) ?struct { row: u32, col: u32 } {
    const s = std.mem.trim(u8, s_in, " ");
    var i: usize = 0;
    if (i < s.len and s[i] == '$') i += 1;
    const c = letters(s, i) orelse return null;
    i = c.end;
    if (i < s.len and s[i] == '$') i += 1;
    const r = digits(s, i) orelse return null;
    if (r.end != s.len) return null;
    return .{ .row = r.v - 1, .col = c.v };
}

fn letters(s: []const u8, at: usize) ?struct { v: u32, end: usize } {
    var i = at;
    var v: u32 = 0;
    while (i < s.len and std.ascii.isAlphabetic(s[i]) and i - at < 3) : (i += 1) {
        v = v * 26 + (std.ascii.toUpper(s[i]) - 'A' + 1);
    }
    if (i == at or v > max_cols) return null;
    return .{ .v = v - 1, .end = i };
}

fn digits(s: []const u8, at: usize) ?struct { v: u32, end: usize } {
    var i = at;
    var v: u64 = 0;
    while (i < s.len and std.ascii.isDigit(s[i])) : (i += 1) {
        v = v * 10 + (s[i] - '0');
        if (v > max_rows) return null;
    }
    if (i == at or v == 0) return null;
    return .{ .v = @intCast(v), .end = i };
}

// LEXER

pub const RefKind = enum { cell, area, cols, rows };

pub const RefTok = struct {
    // The sheet prefix with its "!", then the cells:
    start: usize,
    prefix_end: usize,
    end: usize,
    // As written, inside the quotes:
    sheet: ?[]const u8 = null,
    quoted: bool = false,
    kind: RefKind,
    r1: u32 = 0,
    c1: u32 = 0,
    r2: u32 = 0,
    c2: u32 = 0,
    // $ before c1, r1, c2, r2:
    abs: [4]bool = .{ false, false, false, false },
    // Sheet!#REF!
    bad: bool = false,
};

const TokKind = enum { number, string, boolean, err, ref, func, name, op, lparen, rparen, comma, semicolon, lbrace, rbrace, end, bad };

const Tok = struct {
    kind: TokKind,
    start: usize,
    end: usize,
    num: f64 = 0,
    // string: raw (quotes doubled), op/func/name: as written
    s: []const u8 = "",
    flag: bool = false,
    code: ErrorCode = .value,
    ref: RefTok = undefined,
};

fn isIdentStart(c: u8) bool {
    return std.ascii.isAlphabetic(c) or c == '_' or c == '\\' or c >= 0x80;
}

fn isIdentChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '.' or c == '\\' or c >= 0x80;
}

const Lexer = struct {
    s: []const u8,
    i: usize = 0,

    fn next(self: *Lexer) Tok {
        const s = self.s;
        while (self.i < s.len and (s[self.i] == ' ' or s[self.i] == '\n' or s[self.i] == '\r' or s[self.i] == '\t')) self.i += 1;
        const at = self.i;
        if (at >= s.len) return .{ .kind = .end, .start = at, .end = at };
        const c = s[at];
        switch (c) {
            '"' => {
                var i = at + 1;
                while (i < s.len) : (i += 1) {
                    if (s[i] == '"') {
                        if (i + 1 < s.len and s[i + 1] == '"') {
                            i += 1;
                        } else break;
                    }
                }
                if (i >= s.len) return self.bad(at);
                self.i = i + 1;
                return .{ .kind = .string, .start = at, .end = i + 1, .s = s[at + 1 .. i] };
            },
            '#' => {
                for (error_texts, 0..) |t, k| {
                    if (s.len - at >= t.len and std.ascii.eqlIgnoreCase(s[at..][0..t.len], t)) {
                        self.i = at + t.len;
                        return .{ .kind = .err, .start = at, .end = self.i, .code = @enumFromInt(k) };
                    }
                }
                return self.bad(at);
            },
            '(', ')', ',', ';', '{', '}' => {
                self.i = at + 1;
                const k: TokKind = switch (c) {
                    '(' => .lparen,
                    ')' => .rparen,
                    ',' => .comma,
                    ';' => .semicolon,
                    '{' => .lbrace,
                    else => .rbrace,
                };
                return .{ .kind = k, .start = at, .end = at + 1 };
            },
            '+', '-', '*', '/', '^', '&', '=', '%', ':' => {
                self.i = at + 1;
                return .{ .kind = .op, .start = at, .end = at + 1, .s = s[at .. at + 1] };
            },
            '<', '>' => {
                var e = at + 1;
                if (e < s.len and (s[e] == '=' or (c == '<' and s[e] == '>'))) e += 1;
                self.i = e;
                return .{ .kind = .op, .start = at, .end = e, .s = s[at..e] };
            },
            else => {},
        }
        if (self.ref(at)) |r| {
            self.i = r.end;
            return .{ .kind = .ref, .start = at, .end = r.end, .ref = r };
        }
        if (std.ascii.isDigit(c) or c == '.') {
            var e = at;
            while (e < s.len and (std.ascii.isDigit(s[e]) or s[e] == '.')) e += 1;
            if (e < s.len and (s[e] == 'e' or s[e] == 'E')) {
                var k = e + 1;
                if (k < s.len and (s[k] == '+' or s[k] == '-')) k += 1;
                if (k < s.len and std.ascii.isDigit(s[k])) {
                    e = k;
                    while (e < s.len and std.ascii.isDigit(s[e])) e += 1;
                }
            }
            const v = std.fmt.parseFloat(f64, s[at..e]) catch return self.bad(at);
            self.i = e;
            return .{ .kind = .number, .start = at, .end = e, .num = v };
        }
        if (isIdentStart(c)) {
            var e = at;
            while (e < s.len and isIdentChar(s[e])) e += 1;
            const name = s[at..e];
            self.i = e;
            if (e < s.len and s[e] == '(') {
                self.i = e + 1;
                return .{ .kind = .func, .start = at, .end = e + 1, .s = name };
            }
            if (std.ascii.eqlIgnoreCase(name, "TRUE")) return .{ .kind = .boolean, .start = at, .end = e, .flag = true };
            if (std.ascii.eqlIgnoreCase(name, "FALSE")) return .{ .kind = .boolean, .start = at, .end = e, .flag = false };
            return .{ .kind = .name, .start = at, .end = e, .s = name };
        }
        return self.bad(at);
    }

    fn bad(self: *Lexer, at: usize) Tok {
        self.i = self.s.len;
        return .{ .kind = .bad, .start = at, .end = self.s.len };
    }

    // A reference at at, with its sheet prefix:
    fn ref(self: *Lexer, at: usize) ?RefTok {
        const s = self.s;
        var r: RefTok = .{ .start = at, .prefix_end = at, .end = at, .kind = .cell };
        var i = at;
        if (s[i] == '\'') {
            var k = i + 1;
            while (k < s.len) : (k += 1) {
                if (s[k] == '\'') {
                    if (k + 1 < s.len and s[k + 1] == '\'') {
                        k += 1;
                    } else break;
                }
            }
            if (k + 1 >= s.len or s[k + 1] != '!') return null;
            r.sheet = s[i + 1 .. k];
            r.quoted = true;
            i = k + 2;
        } else {
            var k = i;
            while (k < s.len and isIdentChar(s[k])) k += 1;
            if (k > i and k < s.len and s[k] == '!') {
                r.sheet = s[i..k];
                i = k + 1;
            }
        }
        r.prefix_end = i;
        if (r.sheet != null and std.mem.startsWith(u8, s[i..], "#REF!")) {
            r.bad = true;
            r.end = i + 5;
            return r;
        }
        // A1, A1:B2, A:B or 1:2:
        const first = part(s, i) orelse return null;
        var e = first.end;
        if (e < s.len and s[e] == ':') {
            if (part(s, e + 1)) |second| {
                if (first.col != null and first.row != null and second.col != null and second.row != null) {
                    r.kind = .area;
                } else if (first.row == null and second.row == null and first.col != null and second.col != null) {
                    r.kind = .cols;
                } else if (first.col == null and second.col == null and first.row != null and second.row != null) {
                    r.kind = .rows;
                } else return null;
                r.c1 = first.col orelse 0;
                r.r1 = first.row orelse 0;
                r.c2 = second.col orelse max_cols - 1;
                r.r2 = second.row orelse max_rows - 1;
                if (r.kind == .cols) {
                    r.r1 = 0;
                    r.r2 = max_rows - 1;
                }
                if (r.kind == .rows) {
                    r.c1 = 0;
                    r.c2 = max_cols - 1;
                }
                r.abs = .{ first.abs_c, first.abs_r, second.abs_c, second.abs_r };
                e = second.end;
                if (e < s.len and (isIdentChar(s[e]) or s[e] == '(')) return null;
                r.end = e;
                order(&r);
                return r;
            }
        }
        if (first.col == null or first.row == null) return null;
        if (e < s.len and (isIdentChar(s[e]) or s[e] == '(' or s[e] == '!')) return null;
        r.c1 = first.col.?;
        r.r1 = first.row.?;
        r.c2 = r.c1;
        r.r2 = r.r1;
        r.abs = .{ first.abs_c, first.abs_r, first.abs_c, first.abs_r };
        r.end = e;
        return r;
    }
};

fn order(r: *RefTok) void {
    if (r.r1 > r.r2) {
        std.mem.swap(u32, &r.r1, &r.r2);
        std.mem.swap(bool, &r.abs[1], &r.abs[3]);
    }
    if (r.c1 > r.c2) {
        std.mem.swap(u32, &r.c1, &r.c2);
        std.mem.swap(bool, &r.abs[0], &r.abs[2]);
    }
}

const Part = struct { col: ?u32, row: ?u32, abs_c: bool, abs_r: bool, end: usize };

// $A$1, A, $1 ...
fn part(s: []const u8, at: usize) ?Part {
    var i = at;
    var p: Part = .{ .col = null, .row = null, .abs_c = false, .abs_r = false, .end = at };
    var dollar = false;
    if (i < s.len and s[i] == '$') {
        dollar = true;
        i += 1;
    }
    if (letters(s, i)) |l| {
        if (l.end < s.len and std.ascii.isAlphabetic(s[l.end])) return null;
        p.col = l.v;
        p.abs_c = dollar;
        i = l.end;
        dollar = false;
        if (i < s.len and s[i] == '$') {
            dollar = true;
            i += 1;
        }
    }
    if (digits(s, i)) |d| {
        if (d.end < s.len and s[d.end] == '.') return null;
        p.row = d.v - 1;
        p.abs_r = dollar;
        i = d.end;
    } else if (dollar) {
        return null;
    }
    if (p.col == null and p.row == null) return null;
    p.end = i;
    return p;
}

// FORMULAS

pub const Op = enum { add, sub, mul, div, pow, concat, eq, ne, lt, le, gt, ge };

pub const Func = enum {
    sum, average, min, max, count, counta, countif, sumif, averageif, product,
    @"if", iferror, @"and", @"or", not,
    round, roundup, rounddown, int, abs, mod, sqrt, power, sign, pi,
    len, left, right, mid, upper, lower, trim, concat, concatenate, text, value,
    vlookup, hlookup, index, match,
    today, now, date, year, month, day,
    isblank, isnumber, istext, iserror, na, @"true", @"false",
};

fn argLimits(f: Func) [2]u8 {
    return switch (f) {
        .sum, .average, .min, .max, .count, .counta, .product, .@"and", .@"or", .concat, .concatenate => .{ 1, 255 },
        .countif => .{ 2, 2 },
        .sumif, .averageif => .{ 2, 3 },
        .@"if" => .{ 1, 3 },
        .iferror, .mod, .power => .{ 2, 2 },
        .round, .roundup, .rounddown => .{ 2, 2 },
        .not, .int, .abs, .sqrt, .sign, .len, .upper, .lower, .trim, .value, .year, .month, .day => .{ 1, 1 },
        .isblank, .isnumber, .istext, .iserror => .{ 1, 1 },
        .left, .right => .{ 1, 2 },
        .mid => .{ 3, 3 },
        .text => .{ 2, 2 },
        .vlookup, .hlookup => .{ 3, 4 },
        .index => .{ 2, 3 },
        .match => .{ 2, 3 },
        .today, .now, .pi, .na, .@"true", .@"false" => .{ 0, 0 },
        .date => .{ 3, 3 },
    };
}

fn funcOf(name_in: []const u8) ?Func {
    var name = name_in;
    if (std.ascii.startsWithIgnoreCase(name, "_xlfn.")) name = name[6..];
    inline for (@typeInfo(Func).@"enum".fields) |f| {
        if (std.ascii.eqlIgnoreCase(name, f.name)) return @enumFromInt(f.value);
    }
    return null;
}

pub const Node = union(enum) {
    number: f64,
    string: []const u8,
    boolean: bool,
    err: ErrorCode,
    area: Area,
    missing,
    neg: u32,
    percent: u32,
    binary: struct { op: Op, a: u32, b: u32 },
    call: struct { f: Func, args: []const u32 },
};

pub const Formula = struct {
    nodes: []const Node,
    root: u32,
    // A function this engine lacks: the file's value is kept
    unknown: bool = false,
    // The cells it reads:
    deps: []const Area,
};

// What a formula needs from the workbook while it is compiled:
pub const Names = struct {
    ctx: *const anyopaque,
    // The sheet's index by its name:
    sheet: *const fn (ctx: *const anyopaque, name: []const u8) ?u32,
    // A defined name's formula (without "="):
    defined: *const fn (ctx: *const anyopaque, name: []const u8, sheet: u32) ?[]const u8,
};

pub const SyntaxError = error{ Syntax, OutOfMemory };

const Parser = struct {
    a: Allocator,
    lex: Lexer,
    tok: Tok,
    nodes: std.ArrayList(Node),
    deps: std.ArrayList(Area),
    names: Names,
    sheet: u32,
    unknown: bool = false,
    depth: u32 = 0,

    fn advance(self: *Parser) void {
        self.tok = self.lex.next();
    }

    fn add(self: *Parser, n: Node) SyntaxError!u32 {
        try self.nodes.append(n);
        return @intCast(self.nodes.items.len - 1);
    }

    fn isOp(self: *Parser, s: []const u8) bool {
        return self.tok.kind == .op and std.mem.eql(u8, self.tok.s, s);
    }

    fn expr(self: *Parser) SyntaxError!u32 {
        self.depth += 1;
        defer self.depth -= 1;
        if (self.depth > 100) return error.Syntax;
        var left = try self.concat();
        while (self.tok.kind == .op) {
            const op: Op = if (self.isOp("=")) .eq else if (self.isOp("<>")) .ne else if (self.isOp("<")) .lt else if (self.isOp("<=")) .le else if (self.isOp(">")) .gt else if (self.isOp(">=")) .ge else break;
            self.advance();
            const right = try self.concat();
            left = try self.add(.{ .binary = .{ .op = op, .a = left, .b = right } });
        }
        return left;
    }

    fn concat(self: *Parser) SyntaxError!u32 {
        var left = try self.additive();
        while (self.isOp("&")) {
            self.advance();
            const right = try self.additive();
            left = try self.add(.{ .binary = .{ .op = .concat, .a = left, .b = right } });
        }
        return left;
    }

    fn additive(self: *Parser) SyntaxError!u32 {
        var left = try self.multiplicative();
        while (self.isOp("+") or self.isOp("-")) {
            const op: Op = if (self.isOp("+")) .add else .sub;
            self.advance();
            const right = try self.multiplicative();
            left = try self.add(.{ .binary = .{ .op = op, .a = left, .b = right } });
        }
        return left;
    }

    fn multiplicative(self: *Parser) SyntaxError!u32 {
        var left = try self.power();
        while (self.isOp("*") or self.isOp("/")) {
            const op: Op = if (self.isOp("*")) .mul else .div;
            self.advance();
            const right = try self.power();
            left = try self.add(.{ .binary = .{ .op = op, .a = left, .b = right } });
        }
        return left;
    }

    fn power(self: *Parser) SyntaxError!u32 {
        var left = try self.postfix();
        while (self.isOp("^")) {
            self.advance();
            const right = try self.postfix();
            left = try self.add(.{ .binary = .{ .op = .pow, .a = left, .b = right } });
        }
        return left;
    }

    fn postfix(self: *Parser) SyntaxError!u32 {
        var x = try self.unary();
        while (self.isOp("%")) {
            self.advance();
            x = try self.add(.{ .percent = x });
        }
        return x;
    }

    // Negation binds tighter than ^ in the format:
    fn unary(self: *Parser) SyntaxError!u32 {
        if (self.isOp("-")) {
            self.advance();
            const x = try self.unary();
            return self.add(.{ .neg = x });
        }
        if (self.isOp("+")) {
            self.advance();
            return self.unary();
        }
        return self.primary();
    }

    fn primary(self: *Parser) SyntaxError!u32 {
        const t = self.tok;
        switch (t.kind) {
            .number => {
                self.advance();
                return self.add(.{ .number = t.num });
            },
            .string => {
                self.advance();
                const s = try std.mem.replaceOwned(u8, self.a, t.s, "\"\"", "\"");
                return self.add(.{ .string = s });
            },
            .boolean => {
                self.advance();
                return self.add(.{ .boolean = t.flag });
            },
            .err => {
                self.advance();
                return self.add(.{ .err = t.code });
            },
            .ref => {
                self.advance();
                return self.refNode(t.ref);
            },
            .lparen => {
                self.advance();
                const x = try self.expr();
                if (self.tok.kind != .rparen) return error.Syntax;
                self.advance();
                return x;
            },
            .func => {
                self.advance();
                return self.call(t.s);
            },
            .name => {
                self.advance();
                return self.definedName(t.s);
            },
            else => return error.Syntax,
        }
    }

    fn refNode(self: *Parser, r: RefTok) SyntaxError!u32 {
        if (r.bad) return self.add(.{ .err = .ref });
        var sheet = self.sheet;
        if (r.sheet) |name| {
            const n = if (r.quoted) try std.mem.replaceOwned(u8, self.a, name, "''", "'") else name;
            sheet = self.names.sheet(self.names.ctx, n) orelse return self.add(.{ .err = .ref });
        }
        const area: Area = .{ .sheet = sheet, .r1 = r.r1, .c1 = r.c1, .r2 = r.r2, .c2 = r.c2 };
        try self.deps.append(area);
        return self.add(.{ .area = area });
    }

    fn definedName(self: *Parser, name: []const u8) SyntaxError!u32 {
        const body = self.names.defined(self.names.ctx, name, self.sheet) orelse return self.add(.{ .err = .name });
        if (self.depth > 20) return self.add(.{ .err = .ref });
        // The name's formula in place:
        const saved_lex = self.lex;
        const saved_tok = self.tok;
        defer {
            self.lex = saved_lex;
            self.tok = saved_tok;
        }
        self.lex = .{ .s = body };
        self.advance();
        const x = self.expr() catch |e| switch (e) {
            error.Syntax => {
                self.unknown = true;
                return self.add(.{ .err = .name });
            },
            else => return e,
        };
        if (self.tok.kind != .end) self.unknown = true;
        return x;
    }

    fn call(self: *Parser, name: []const u8) SyntaxError!u32 {
        var args = std.ArrayList(u32).init(self.a);
        if (self.tok.kind == .rparen) {
            self.advance();
        } else while (true) {
            if (self.tok.kind == .comma or self.tok.kind == .rparen) {
                try args.append(try self.add(.missing));
            } else try args.append(try self.expr());
            if (self.tok.kind == .comma) {
                self.advance();
                if (self.tok.kind == .rparen) {
                    try args.append(try self.add(.missing));
                    self.advance();
                    break;
                }
                continue;
            }
            if (self.tok.kind != .rparen) return error.Syntax;
            self.advance();
            break;
        }
        const f = funcOf(name) orelse {
            self.unknown = true;
            return self.add(.{ .err = .name });
        };
        const lim = argLimits(f);
        if (args.items.len < lim[0] or args.items.len > lim[1]) return error.Syntax;
        return self.add(.{ .call = .{ .f = f, .args = try args.toOwnedSlice() } });
    }
};

// text without its "=":
pub fn compile(a: Allocator, src: []const u8, names: Names, sheet: u32) SyntaxError!Formula {
    var p = Parser{
        .a = a,
        .lex = .{ .s = src },
        .tok = undefined,
        .nodes = std.ArrayList(Node).init(a),
        .deps = std.ArrayList(Area).init(a),
        .names = names,
        .sheet = sheet,
    };
    p.advance();
    const root = try p.expr();
    if (p.tok.kind != .end) return error.Syntax;
    return .{
        .nodes = try p.nodes.toOwnedSlice(),
        .root = root,
        .unknown = p.unknown,
        .deps = try p.deps.toOwnedSlice(),
    };
}

// EVALUATION

// What a formula reads while it is calculated:
pub const Book = struct {
    ctx: *const anyopaque,
    value: *const fn (ctx: *const anyopaque, sheet: u32, row: u32, col: u32) Value,
    // Rows and columns in use (whole columns stop there):
    used: *const fn (ctx: *const anyopaque, sheet: u32) [2]u32,
    // The serial date and time now:
    now: f64 = 0,
};

const Fail = error{ Null, Div0, Value, Ref, Name, Num, NA, OutOfMemory };

fn fail(e: ErrorCode) Fail {
    return switch (e) {
        .null_ => error.Null,
        .div0 => error.Div0,
        .value => error.Value,
        .ref => error.Ref,
        .name => error.Name,
        .num => error.Num,
        .na => error.NA,
    };
}

fn codeOf(e: Fail) ErrorCode {
    return switch (e) {
        error.Null => .null_,
        error.Div0 => .div0,
        error.Value, error.OutOfMemory => .value,
        error.Ref => .ref,
        error.Name => .name,
        error.Num => .num,
        error.NA => .na,
    };
}

const Res = union(enum) { v: Value, area: Area };

pub fn eval(f: *const Formula, book: Book, a: Allocator, sheet: u32, row: u32, col: u32) Value {
    var ev = Ev{ .f = f, .book = book, .a = a, .sheet = sheet, .row = row, .col = col };
    const v = ev.scalar(f.root) catch |e| return .{ .err = codeOf(e) };
    return switch (v) {
        .number => |n| if (std.math.isNan(n) or std.math.isInf(n)) .{ .err = .num } else v,
        // An empty result shows as 0:
        .empty => .{ .number = 0 },
        else => v,
    };
}

const Ev = struct {
    f: *const Formula,
    book: Book,
    a: Allocator,
    sheet: u32,
    row: u32,
    col: u32,

    fn cell(self: *Ev, s: u32, r: u32, c: u32) Value {
        return self.book.value(self.book.ctx, s, r, c);
    }

    // The area cut to the cells in use:
    fn clip(self: *Ev, ar: Area) ?Area {
        const u = self.book.used(self.book.ctx, ar.sheet);
        if (u[0] == 0 or u[1] == 0 or ar.r1 >= u[0] or ar.c1 >= u[1]) return null;
        var x = ar;
        x.r2 = @min(x.r2, u[0] - 1);
        x.c2 = @min(x.c2, u[1] - 1);
        return x;
    }

    fn node(self: *Ev, i: u32) Fail!Res {
        return switch (self.f.nodes[i]) {
            .number => |n| .{ .v = .{ .number = n } },
            .string => |s| .{ .v = .{ .string = s } },
            .boolean => |b| .{ .v = .{ .boolean = b } },
            .err => |e| .{ .v = .{ .err = e } },
            .missing => .{ .v = .empty },
            .area => |ar| .{ .area = ar },
            .neg => |x| .{ .v = .{ .number = -(try self.num(x)) } },
            .percent => |x| .{ .v = .{ .number = (try self.num(x)) / 100.0 } },
            .binary => |b| .{ .v = try self.binary(b.op, b.a, b.b) },
            .call => |c| self.call(c.f, c.args),
        };
    }

    // One value: an area by the implicit intersection
    fn scalarOf(self: *Ev, r: Res) Fail!Value {
        switch (r) {
            .v => |v| return v,
            .area => |ar| {
                if (ar.r1 == ar.r2 and ar.c1 == ar.c2) return self.cell(ar.sheet, ar.r1, ar.c1);
                if (ar.c1 == ar.c2 and self.row >= ar.r1 and self.row <= ar.r2) return self.cell(ar.sheet, self.row, ar.c1);
                if (ar.r1 == ar.r2 and self.col >= ar.c1 and self.col <= ar.c2) return self.cell(ar.sheet, ar.r1, self.col);
                return error.Value;
            },
        }
    }

    fn scalar(self: *Ev, i: u32) Fail!Value {
        return self.scalarOf(try self.node(i));
    }

    fn num(self: *Ev, i: u32) Fail!f64 {
        return toNumber(try self.scalar(i));
    }

    fn str(self: *Ev, i: u32) Fail![]const u8 {
        return self.toText(try self.scalar(i));
    }

    fn boolean(self: *Ev, i: u32) Fail!bool {
        return toBool(try self.scalar(i));
    }

    fn toText(self: *Ev, v: Value) Fail![]const u8 {
        return switch (v) {
            .empty => "",
            .string => |s| s,
            .boolean => |b| if (b) "TRUE" else "FALSE",
            .err => |e| fail(e),
            .number => |n| {
                var buf: [64]u8 = undefined;
                return self.a.dupe(u8, numfmt.general(&buf, n, 255));
            },
        };
    }

    fn binary(self: *Ev, op: Op, ia: u32, ib: u32) Fail!Value {
        switch (op) {
            .add, .sub, .mul, .div, .pow => {
                const x = try self.num(ia);
                const y = try self.num(ib);
                return .{ .number = switch (op) {
                    .add => x + y,
                    .sub => x - y,
                    .mul => x * y,
                    .div => if (y == 0) return error.Div0 else x / y,
                    else => try pow(x, y),
                } };
            },
            .concat => {
                const x = try self.str(ia);
                const y = try self.str(ib);
                return .{ .string = try std.mem.concat(self.a, u8, &.{ x, y }) };
            },
            else => {
                const x = try self.scalar(ia);
                const y = try self.scalar(ib);
                if (x == .err) return fail(x.err);
                if (y == .err) return fail(y.err);
                const c = compare(x, y);
                return .{ .boolean = switch (op) {
                    .eq => c == .eq,
                    .ne => c != .eq,
                    .lt => c == .lt,
                    .le => c != .gt,
                    .gt => c == .gt,
                    else => c != .lt,
                } };
            },
        }
    }

    // FUNCTIONS

    // Each value of the arguments: areas cell by cell
    // (from_area set), others as they are
    const Visit = *const fn (ctx: *anyopaque, v: Value, from_area: bool) Fail!void;

    fn each(self: *Ev, args: []const u32, ctx: *anyopaque, visit: Visit) Fail!void {
        for (args) |i| {
            const r = try self.node(i);
            switch (r) {
                .v => |v| if (self.f.nodes[i] != .missing) try visit(ctx, v, false),
                .area => |ar0| {
                    const ar = self.clip(ar0) orelse continue;
                    var rr = ar.r1;
                    while (rr <= ar.r2) : (rr += 1) {
                        var cc = ar.c1;
                        while (cc <= ar.c2) : (cc += 1) try visit(ctx, self.cell(ar.sheet, rr, cc), true);
                    }
                },
            }
        }
    }

    const Agg = struct { sum: f64 = 0, count: usize = 0, min: f64 = std.math.inf(f64), max: f64 = -std.math.inf(f64), prod: f64 = 1, all: usize = 0 };

    fn aggVisit(ctx: *anyopaque, v: Value, from_area: bool) Fail!void {
        const g: *Agg = @ptrCast(@alignCast(ctx));
        const n: f64 = switch (v) {
            .number => |n| n,
            .err => |e| return fail(e),
            .empty => return,
            // Text and booleans in areas don't count:
            else => if (from_area) return else try toNumber(v),
        };
        g.sum += n;
        g.prod *= n;
        g.count += 1;
        g.min = @min(g.min, n);
        g.max = @max(g.max, n);
    }

    fn countVisit(ctx: *anyopaque, v: Value, from_area: bool) Fail!void {
        const g: *Agg = @ptrCast(@alignCast(ctx));
        switch (v) {
            .number => g.count += 1,
            .boolean => if (!from_area) {
                g.count += 1;
            },
            .string => |s| if (!from_area and parseNumber(s) != null) {
                g.count += 1;
            },
            else => {},
        }
        if (v != .empty) g.all += 1;
    }

    const Logic = struct { any: bool = false, all: bool = true, seen: bool = false };

    fn logicVisit(ctx: *anyopaque, v: Value, from_area: bool) Fail!void {
        const g: *Logic = @ptrCast(@alignCast(ctx));
        const b = switch (v) {
            .boolean => |b| b,
            .number => |n| n != 0,
            .err => |e| return fail(e),
            .empty => return,
            .string => if (from_area) return else try toBool(v),
        };
        g.seen = true;
        g.any = g.any or b;
        g.all = g.all and b;
    }

    const Cat = struct { list: std.ArrayList(u8), ev: *Ev };

    fn catVisit(ctx: *anyopaque, v: Value, _: bool) Fail!void {
        const g: *Cat = @ptrCast(@alignCast(ctx));
        try g.list.appendSlice(try g.ev.toText(v));
    }

    fn call(self: *Ev, f: Func, args: []const u32) Fail!Res {
        const V = Value;
        const r: V = switch (f) {
            .sum, .average, .min, .max, .product => blk: {
                var g = Agg{};
                try self.each(args, &g, aggVisit);
                break :blk switch (f) {
                    .sum => .{ .number = g.sum },
                    .product => .{ .number = if (g.count == 0) 0 else g.prod },
                    .average => if (g.count == 0) return error.Div0 else .{ .number = g.sum / @as(f64, @floatFromInt(g.count)) },
                    .min => .{ .number = if (g.count == 0) 0 else g.min },
                    else => .{ .number = if (g.count == 0) 0 else g.max },
                };
            },
            .count, .counta => blk: {
                var g = Agg{};
                try self.each(args, &g, countVisit);
                // COUNTA counts errors too:
                break :blk .{ .number = @floatFromInt(if (f == .count) g.count else g.all) };
            },
            .@"and", .@"or" => blk: {
                var g = Logic{};
                try self.each(args, &g, logicVisit);
                if (!g.seen) return error.Value;
                break :blk .{ .boolean = if (f == .@"and") g.all else g.any };
            },
            .not => .{ .boolean = !(try self.boolean(args[0])) },
            .@"if" => blk: {
                const c = try self.boolean(args[0]);
                if (c) {
                    if (args.len < 2) break :blk .{ .boolean = true };
                    if (self.f.nodes[args[1]] == .missing) break :blk .{ .number = 0 };
                    return self.node(args[1]);
                }
                if (args.len < 3) break :blk .{ .boolean = false };
                if (self.f.nodes[args[2]] == .missing) break :blk .{ .number = 0 };
                return self.node(args[2]);
            },
            .iferror => blk: {
                const v = self.scalar(args[0]) catch return self.node(args[1]);
                if (v == .err) return self.node(args[1]);
                break :blk v;
            },
            .countif, .sumif, .averageif => try self.conditional(f, args),
            .round, .roundup, .rounddown => blk: {
                const x = try self.num(args[0]);
                const d = @trunc(try self.num(args[1]));
                break :blk .{ .number = roundTo(x, d, f) };
            },
            .int => .{ .number = @floor(try self.num(args[0])) },
            .abs => .{ .number = @abs(try self.num(args[0])) },
            .sign => blk: {
                const x = try self.num(args[0]);
                break :blk .{ .number = if (x > 0) 1 else if (x < 0) -1 else 0 };
            },
            .pi => .{ .number = std.math.pi },
            .mod => blk: {
                const n = try self.num(args[0]);
                const d = try self.num(args[1]);
                if (d == 0) return error.Div0;
                break :blk .{ .number = n - d * @floor(n / d) };
            },
            .sqrt => blk: {
                const x = try self.num(args[0]);
                if (x < 0) return error.Num;
                break :blk .{ .number = @sqrt(x) };
            },
            .power => .{ .number = try pow(try self.num(args[0]), try self.num(args[1])) },
            .len => .{ .number = @floatFromInt(text.width(try self.str(args[0]))) },
            .left, .right => blk: {
                const s = try self.str(args[0]);
                const n = if (args.len > 1) try self.num(args[1]) else 1;
                if (n < 0) return error.Value;
                const k: usize = @intFromFloat(@min(@floor(n), 1e9));
                const w = text.width(s);
                if (f == .left) break :blk .{ .string = text.cut(s, k) };
                break :blk .{ .string = s[text.cut(s, w -| k).len..] };
            },
            .mid => blk: {
                const s = try self.str(args[0]);
                const st = try self.num(args[1]);
                const n = try self.num(args[2]);
                if (st < 1 or n < 0) return error.Value;
                const from = text.cut(s, @intFromFloat(@min(st - 1, 1e9))).len;
                break :blk .{ .string = text.cut(s[from..], @intFromFloat(@min(@floor(n), 1e9))) };
            },
            .upper, .lower => blk: {
                const s = try self.a.dupe(u8, try self.str(args[0]));
                for (s) |*c| c.* = if (f == .upper) std.ascii.toUpper(c.*) else std.ascii.toLower(c.*);
                break :blk .{ .string = s };
            },
            .trim => blk: {
                const s = try self.str(args[0]);
                var out = std.ArrayList(u8).init(self.a);
                var it = std.mem.tokenizeScalar(u8, s, ' ');
                while (it.next()) |w| {
                    if (out.items.len > 0) try out.append(' ');
                    try out.appendSlice(w);
                }
                break :blk .{ .string = try out.toOwnedSlice() };
            },
            .concat => blk: {
                var g = Cat{ .list = std.ArrayList(u8).init(self.a), .ev = self };
                try self.each(args, &g, catVisit);
                break :blk .{ .string = try g.list.toOwnedSlice() };
            },
            .concatenate => blk: {
                var out = std.ArrayList(u8).init(self.a);
                for (args) |i| try out.appendSlice(try self.str(i));
                break :blk .{ .string = try out.toOwnedSlice() };
            },
            .text => blk: {
                const v = try self.scalar(args[0]);
                const code = try self.str(args[1]);
                const n = switch (v) {
                    .number => |n| n,
                    .empty => 0,
                    .boolean => break :blk .{ .string = if (v.boolean) "TRUE" else "FALSE" },
                    .string => |s| parseNumber(s) orelse break :blk v,
                    .err => |e| return fail(e),
                };
                var buf: [256]u8 = undefined;
                break :blk .{ .string = try self.a.dupe(u8, numfmt.format(&buf, n, code)) };
            },
            .value => blk: {
                const v = try self.scalar(args[0]);
                break :blk switch (v) {
                    .number => v,
                    .empty => .{ .number = 0 },
                    .string => |s| .{ .number = parseNumber(s) orelse return error.Value },
                    .boolean => return error.Value,
                    .err => |e| return fail(e),
                };
            },
            .vlookup, .hlookup => try self.lookup(f == .vlookup, args),
            .index => return self.index(args),
            .match => try self.match(args),
            .today => .{ .number = @floor(self.book.now) },
            .now => .{ .number = self.book.now },
            .date => blk: {
                const y = @floor(try self.num(args[0]));
                const m = @floor(try self.num(args[1]));
                const d = @floor(try self.num(args[2]));
                if (@abs(y) > 1e6 or @abs(m) > 1e7 or @abs(d) > 1e8) return error.Num;
                const s = numfmt.serial(@intFromFloat(y), @intFromFloat(m), @intFromFloat(d)) orelse return error.Num;
                break :blk .{ .number = s };
            },
            .year, .month, .day => blk: {
                const dt = numfmt.fromSerial(try self.num(args[0])) orelse return error.Num;
                break :blk .{ .number = @floatFromInt(switch (f) {
                    .year => dt.year,
                    .month => dt.month,
                    else => dt.day,
                }) };
            },
            .isblank, .isnumber, .istext, .iserror => blk: {
                const v = self.scalar(args[0]) catch break :blk .{ .boolean = f == .iserror };
                break :blk .{ .boolean = switch (f) {
                    .isblank => v == .empty,
                    .isnumber => v == .number,
                    .istext => v == .string,
                    else => v == .err,
                } };
            },
            .na => return error.NA,
            .@"true" => .{ .boolean = true },
            .@"false" => .{ .boolean = false },
        };
        return .{ .v = r };
    }

    fn areaArg(self: *Ev, i: u32) Fail!Area {
        return switch (try self.node(i)) {
            .area => |ar| ar,
            .v => |v| if (v == .err) fail(v.err) else error.Value,
        };
    }

    fn conditional(self: *Ev, f: Func, args: []const u32) Fail!Value {
        const range = try self.areaArg(args[0]);
        const c = Crit.of(try self.scalar(args[1]));
        var target = range;
        if (args.len > 2 and self.f.nodes[args[2]] != .missing) {
            // Sized as the range, from its top left:
            const t = try self.areaArg(args[2]);
            target = .{ .sheet = t.sheet, .r1 = t.r1, .c1 = t.c1, .r2 = t.r1 + (range.r2 - range.r1), .c2 = t.c1 + (range.c2 - range.c1) };
        }
        const ar = self.clip(range) orelse return if (f == .averageif) error.Div0 else .{ .number = if (c.matchesEmpty()) 0 else 0 };
        var count: f64 = 0;
        var sum: f64 = 0;
        var rr = ar.r1;
        while (rr <= ar.r2) : (rr += 1) {
            var cc = ar.c1;
            while (cc <= ar.c2) : (cc += 1) {
                if (!c.matches(self.cell(ar.sheet, rr, cc))) continue;
                if (f == .countif) {
                    count += 1;
                    continue;
                }
                const v = self.cell(target.sheet, target.r1 + (rr - range.r1), target.c1 + (cc - range.c1));
                if (v == .number) {
                    sum += v.number;
                    count += 1;
                }
            }
        }
        return switch (f) {
            .countif => .{ .number = count },
            .sumif => .{ .number = sum },
            else => if (count == 0) error.Div0 else .{ .number = sum / count },
        };
    }

    fn lookup(self: *Ev, vertical: bool, args: []const u32) Fail!Value {
        const key = try self.scalar(args[0]);
        if (key == .err) return fail(key.err);
        const tab = try self.areaArg(args[1]);
        const idx = @floor(try self.num(args[2]));
        const approx = if (args.len > 3 and self.f.nodes[args[3]] != .missing) try self.boolean(args[3]) else true;
        const width = if (vertical) tab.c2 - tab.c1 + 1 else tab.r2 - tab.r1 + 1;
        if (idx < 1) return error.Value;
        if (idx > @as(f64, @floatFromInt(width))) return error.Ref;
        const ar = self.clip(tab) orelse return error.NA;
        const n = if (vertical) ar.r2 - ar.r1 + 1 else ar.c2 - ar.c1 + 1;
        var found: ?u32 = null;
        for (0..n) |k_| {
            const k: u32 = @intCast(k_);
            const v = if (vertical) self.cell(tab.sheet, ar.r1 + k, tab.c1) else self.cell(tab.sheet, tab.r1, ar.c1 + k);
            if (approx) {
                if (v == .empty or !sameKind(v, key)) continue;
                if (compare(v, key) == .gt) break;
                found = k;
            } else if (lookupEq(v, key)) {
                found = k;
                break;
            }
        }
        const k = found orelse return error.NA;
        const off: u32 = @intFromFloat(idx - 1);
        return if (vertical) self.cell(tab.sheet, tab.r1 + k, tab.c1 + off) else self.cell(tab.sheet, tab.r1 + off, tab.c1 + k);
    }

    fn index(self: *Ev, args: []const u32) Fail!Res {
        const ar = try self.areaArg(args[0]);
        const rows = ar.r2 - ar.r1 + 1;
        const cols = ar.c2 - ar.c1 + 1;
        var r = @floor(try self.num(args[1]));
        var c: f64 = if (args.len > 2 and self.f.nodes[args[2]] != .missing) @floor(try self.num(args[2])) else 0;
        // One row, the single number its column:
        if (args.len < 3 and rows == 1 and cols > 1) {
            c = r;
            r = 1;
        }
        if (r < 0 or c < 0) return error.Value;
        if (r > @as(f64, @floatFromInt(rows)) or c > @as(f64, @floatFromInt(cols))) return error.Ref;
        var out = ar;
        if (r >= 1) {
            out.r1 = ar.r1 + @as(u32, @intFromFloat(r)) - 1;
            out.r2 = out.r1;
        }
        if (c >= 1) {
            out.c1 = ar.c1 + @as(u32, @intFromFloat(c)) - 1;
            out.c2 = out.c1;
        } else if (cols == 1) {
            out.c2 = out.c1;
        }
        return .{ .area = out };
    }

    fn match(self: *Ev, args: []const u32) Fail!Value {
        const key = try self.scalar(args[0]);
        if (key == .err) return fail(key.err);
        const tab = try self.areaArg(args[1]);
        const kind = if (args.len > 2 and self.f.nodes[args[2]] != .missing) @floor(try self.num(args[2])) else 1;
        if (tab.r1 != tab.r2 and tab.c1 != tab.c2) return error.NA;
        const ar = self.clip(tab) orelse return error.NA;
        const vertical = tab.c1 == tab.c2;
        const n = if (vertical) ar.r2 - ar.r1 + 1 else ar.c2 - ar.c1 + 1;
        var found: ?u32 = null;
        for (0..n) |k_| {
            const k: u32 = @intCast(k_);
            const v = if (vertical) self.cell(tab.sheet, ar.r1 + k, tab.c1) else self.cell(tab.sheet, tab.r1, ar.c1 + k);
            if (kind == 0) {
                if (lookupEq(v, key)) {
                    found = k;
                    break;
                }
                continue;
            }
            if (v == .empty or !sameKind(v, key)) continue;
            const c = compare(v, key);
            if (kind > 0) {
                if (c == .gt) break;
                found = k;
            } else {
                if (c == .lt) break;
                found = k;
            }
        }
        const k = found orelse return error.NA;
        return .{ .number = @floatFromInt(k + 1) };
    }
};

fn pow(x: f64, y: f64) Fail!f64 {
    if (x == 0 and y == 0) return error.Num;
    if (x == 0 and y < 0) return error.Div0;
    if (x < 0 and y != @floor(y)) return error.Num;
    const r = std.math.pow(f64, x, y);
    if (std.math.isNan(r) or std.math.isInf(r)) return error.Num;
    return r;
}

// To 15 significant digits first, so 2.675 is 2.675:
fn tidy(x: f64) f64 {
    var b: [64]u8 = undefined;
    const s = std.fmt.formatFloat(&b, x, .{ .mode = .scientific, .precision = 14 }) catch return x;
    return std.fmt.parseFloat(f64, s) catch x;
}

fn roundTo(x: f64, digits_in: f64, f: Func) f64 {
    const d = std.math.clamp(digits_in, -15, 15);
    const p = std.math.pow(f64, 10, d);
    const y = tidy(@abs(x) * p);
    const r = switch (f) {
        .round => @floor(y + 0.5),
        .roundup => @ceil(y),
        else => @floor(y),
    };
    const out = tidy(r / p);
    return if (x < 0) -out else out;
}

pub fn parseNumber(s_in: []const u8) ?f64 {
    var s = std.mem.trim(u8, s_in, " ");
    if (s.len == 0) return null;
    var scale: f64 = 1;
    if (s[s.len - 1] == '%') {
        scale = 0.01;
        s = std.mem.trimRight(u8, s[0 .. s.len - 1], " ");
    }
    if (s.len == 0) return null;
    for (s) |c| {
        if (!(std.ascii.isDigit(c) or c == '.' or c == '-' or c == '+' or c == 'e' or c == 'E')) return null;
    }
    const v = std.fmt.parseFloat(f64, s) catch return null;
    if (std.math.isNan(v) or std.math.isInf(v)) return null;
    return v * scale;
}

fn toNumber(v: Value) Fail!f64 {
    return switch (v) {
        .number => |n| n,
        .boolean => |b| if (b) 1 else 0,
        .empty => 0,
        .string => |s| parseNumber(s) orelse error.Value,
        .err => |e| fail(e),
    };
}

fn toBool(v: Value) Fail!bool {
    return switch (v) {
        .number => |n| n != 0,
        .boolean => |b| b,
        .empty => false,
        .string => |s| if (std.ascii.eqlIgnoreCase(s, "TRUE")) true else if (std.ascii.eqlIgnoreCase(s, "FALSE")) false else error.Value,
        .err => |e| fail(e),
    };
}

fn rank(v: Value) u8 {
    return switch (v) {
        .empty, .number => 0,
        .string => 1,
        .boolean => 2,
        .err => 3,
    };
}

fn sameKind(a: Value, b: Value) bool {
    return rank(a) == rank(b);
}

// Numbers before text before booleans; text regardless of case
pub fn compare(a_in: Value, b_in: Value) std.math.Order {
    var a = a_in;
    var b = b_in;
    // Empty compares as the other side's zero:
    if (a == .empty) a = switch (b) {
        .string => .{ .string = "" },
        .boolean => .{ .boolean = false },
        else => .{ .number = 0 },
    };
    if (b == .empty) b = switch (a) {
        .string => .{ .string = "" },
        .boolean => .{ .boolean = false },
        else => .{ .number = 0 },
    };
    const ra = rank(a);
    const rb = rank(b);
    if (ra != rb) return std.math.order(ra, rb);
    return switch (a) {
        .number => |x| std.math.order(x, b.number),
        .string => |x| blk: {
            const n = @min(x.len, b.string.len);
            for (x[0..n], b.string[0..n]) |p, q| {
                const o = std.math.order(std.ascii.toLower(p), std.ascii.toLower(q));
                if (o != .eq) break :blk o;
            }
            break :blk std.math.order(x.len, b.string.len);
        },
        .boolean => |x| std.math.order(@intFromBool(x), @intFromBool(b.boolean)),
        else => .eq,
    };
}

fn lookupEq(v: Value, key: Value) bool {
    if (key == .string and v == .string) return wildMatch(key.string, v.string);
    if (v == .empty) return false;
    return sameKind(v, key) and compare(v, key) == .eq;
}

// * and ? with ~ escaping them, regardless of case:
pub fn wildMatch(pat: []const u8, s: []const u8) bool {
    var p: usize = 0;
    var i: usize = 0;
    var star_p: ?usize = null;
    var star_i: usize = 0;
    while (i < s.len) {
        if (p < pat.len and pat[p] == '~' and p + 1 < pat.len) {
            if (std.ascii.toLower(pat[p + 1]) == std.ascii.toLower(s[i])) {
                p += 2;
                i += 1;
                continue;
            }
        } else if (p < pat.len and pat[p] == '*') {
            star_p = p;
            star_i = i;
            p += 1;
            continue;
        } else if (p < pat.len and (pat[p] == '?' or std.ascii.toLower(pat[p]) == std.ascii.toLower(s[i]))) {
            p += 1;
            i += 1;
            continue;
        }
        if (star_p) |sp| {
            p = sp + 1;
            star_i += 1;
            i = star_i;
            continue;
        }
        return false;
    }
    while (p < pat.len and pat[p] == '*') p += 1;
    return p == pat.len;
}

// COUNTIF's criteria:
const Crit = struct {
    op: enum { eq, ne, lt, le, gt, ge } = .eq,
    v: Value,

    fn of(v: Value) Crit {
        const s = switch (v) {
            .string => |s| s,
            else => return .{ .v = v },
        };
        var c: Crit = .{ .v = .empty };
        var rest = s;
        const ops = [_]struct { []const u8, @TypeOf(c.op) }{ .{ "<=", .le }, .{ ">=", .ge }, .{ "<>", .ne }, .{ "<", .lt }, .{ ">", .gt }, .{ "=", .eq } };
        for (ops) |o| {
            if (std.mem.startsWith(u8, rest, o[0])) {
                c.op = o[1];
                rest = rest[o[0].len..];
                break;
            }
        }
        if (parseNumber(rest)) |n| {
            c.v = .{ .number = n };
        } else if (std.ascii.eqlIgnoreCase(rest, "TRUE") or std.ascii.eqlIgnoreCase(rest, "FALSE")) {
            c.v = .{ .boolean = std.ascii.eqlIgnoreCase(rest, "TRUE") };
        } else if (parseError(rest)) |e| {
            c.v = .{ .err = e };
        } else c.v = if (rest.len == 0) .empty else .{ .string = rest };
        return c;
    }

    fn matchesEmpty(c: Crit) bool {
        return c.matches(.empty);
    }

    fn matches(c: Crit, v: Value) bool {
        if (c.v == .empty) {
            const empty = v == .empty or (v == .string and v.string.len == 0);
            return if (c.op == .ne) !empty else c.op == .eq and empty;
        }
        if (c.op == .eq or c.op == .ne) {
            const eq = if (c.v == .string and v == .string) wildMatch(c.v.string, v.string) else (v != .empty and sameKind(v, c.v) and compare(v, c.v) == .eq);
            return if (c.op == .eq) eq else !eq;
        }
        if (v == .empty or !sameKind(v, c.v)) return false;
        const o = compare(v, c.v);
        return switch (c.op) {
            .lt => o == .lt,
            .le => o != .gt,
            .gt => o == .gt,
            .ge => o != .lt,
            else => false,
        };
    }
};

// MOVING REFERENCES

pub const Move = union(enum) {
    // Copies and shared formulas: relative parts move
    offset: struct { dr: i64, dc: i64 },
    // Rows or columns of one sheet put in (n > 0) or taken out:
    rows: struct { at: u32, n: i64 },
    cols: struct { at: u32, n: i64 },
};

// The formula with its references moved; for rows and cols, those
// on the sheet named sheet (no prefix: own tells)
pub fn moveRefs(a: Allocator, src: []const u8, m: Move, sheet: []const u8, own: bool) ![]const u8 {
    var out = std.ArrayList(u8).init(a);
    var lex = Lexer{ .s = src };
    var last: usize = 0;
    while (true) {
        const t = lex.next();
        if (t.kind == .end or t.kind == .bad) break;
        if (t.kind != .ref or t.ref.bad) continue;
        var r = t.ref;
        if (m != .offset) {
            const on_sheet = if (r.sheet) |s| sheetEq(s, r.quoted, sheet) else own;
            if (!on_sheet) continue;
        }
        try out.appendSlice(src[last..r.prefix_end]);
        last = r.end;
        if (!moveOne(&r, m)) {
            // The prefix goes too:
            out.items.len -= r.prefix_end - r.start;
            try out.appendSlice("#REF!");
            continue;
        }
        try printRef(&out, r);
    }
    try out.appendSlice(src[last..]);
    return out.toOwnedSlice();
}

fn sheetEq(written: []const u8, quoted: bool, name: []const u8) bool {
    if (!quoted) return std.ascii.eqlIgnoreCase(written, name);
    var buf: [256]u8 = undefined;
    if (written.len > buf.len) return false;
    const n = std.mem.replace(u8, written, "''", "'", &buf);
    return std.ascii.eqlIgnoreCase(buf[0 .. written.len - n], name);
}

fn shift(v: u32, d: i64, limit: u32) ?u32 {
    const x = @as(i64, v) + d;
    if (x < 0 or x >= limit) return null;
    return @intCast(x);
}

fn moveOne(r: *RefTok, m: Move) bool {
    switch (m) {
        .offset => |o| {
            if (r.kind != .rows) {
                if (!r.abs[0]) r.c1 = shift(r.c1, o.dc, max_cols) orelse return false;
                if (!r.abs[2]) r.c2 = shift(r.c2, o.dc, max_cols) orelse return false;
            }
            if (r.kind != .cols) {
                if (!r.abs[1]) r.r1 = shift(r.r1, o.dr, max_rows) orelse return false;
                if (!r.abs[3]) r.r2 = shift(r.r2, o.dr, max_rows) orelse return false;
            }
            order(r);
            return true;
        },
        .rows => |x| {
            if (r.kind == .cols) return true;
            return moveSpan(&r.r1, &r.r2, x.at, x.n, max_rows);
        },
        .cols => |x| {
            if (r.kind == .rows) return true;
            return moveSpan(&r.c1, &r.c2, x.at, x.n, max_cols);
        },
    }
}

// [a, b] after rows at.. put in (n > 0) or taken out:
fn moveSpan(a: *u32, b: *u32, at: u32, n: i64, limit: u32) bool {
    if (n > 0) {
        const k: u32 = @intCast(n);
        if (a.* >= at) a.* = @min(a.* + k, limit - 1);
        if (b.* >= at) b.* = @min(b.* + k, limit - 1);
        return true;
    }
    const k: u32 = @intCast(-n);
    const end = at + k; // taken out: [at, end)
    if (a.* >= at and b.* < end) return false;
    const na = if (a.* < at) a.* else if (a.* >= end) a.* - k else at;
    const nb = if (b.* < at) b.* else if (b.* >= end) b.* - k else at -| 1;
    a.* = na;
    b.* = @max(nb, na);
    return true;
}

fn printRef(out: *std.ArrayList(u8), r: RefTok) !void {
    var b: [8]u8 = undefined;
    switch (r.kind) {
        .cell, .area => {
            try out.writer().print("{s}{s}{s}{d}", .{ if (r.abs[0]) "$" else "", colName(&b, r.c1), if (r.abs[1]) "$" else "", r.r1 + 1 });
            if (r.kind == .area) {
                try out.writer().print(":{s}{s}{s}{d}", .{ if (r.abs[2]) "$" else "", colName(&b, r.c2), if (r.abs[3]) "$" else "", r.r2 + 1 });
            }
        },
        .cols => {
            try out.writer().print("{s}{s}:", .{ if (r.abs[0]) "$" else "", colName(&b, r.c1) });
            try out.writer().print("{s}{s}", .{ if (r.abs[2]) "$" else "", colName(&b, r.c2) });
        },
        .rows => try out.writer().print("{s}{d}:{s}{d}", .{ if (r.abs[1]) "$" else "", r.r1 + 1, if (r.abs[3]) "$" else "", r.r2 + 1 }),
    }
}

// FUNCTION PREFIXES: newer functions are written with "_xlfn."

const future = [_][]const u8{ "CONCAT", "TEXTJOIN", "IFS", "IFNA", "MAXIFS", "MINIFS", "SWITCH", "XLOOKUP", "XMATCH", "FILTER", "SORT", "UNIQUE", "SEQUENCE", "LET" };

// As stored (with), or as shown and typed (without):
pub fn withPrefixes(a: Allocator, src: []const u8, add_them: bool) ![]const u8 {
    var out = std.ArrayList(u8).init(a);
    var lex = Lexer{ .s = src };
    var last: usize = 0;
    while (true) {
        const t = lex.next();
        if (t.kind == .end or t.kind == .bad) break;
        if (t.kind != .func) continue;
        const has = std.ascii.startsWithIgnoreCase(t.s, "_xlfn.");
        if (!add_them and has) {
            try out.appendSlice(src[last..t.start]);
            last = t.start + 6;
        } else if (add_them and !has) {
            for (future) |f| {
                if (std.ascii.eqlIgnoreCase(t.s, f)) {
                    try out.appendSlice(src[last..t.start]);
                    try out.appendSlice("_xlfn.");
                    last = t.start;
                    break;
                }
            }
        }
    }
    try out.appendSlice(src[last..]);
    return out.toOwnedSlice();
}

// TESTS

const TestBook = struct {
    cells: std.AutoHashMap(u64, Value),

    fn get(ctx: *const anyopaque, sheet: u32, row: u32, col: u32) Value {
        const self: *const TestBook = @ptrCast(@alignCast(ctx));
        return self.cells.get((@as(u64, sheet) << 40) | (@as(u64, row) << 16) | col) orelse .empty;
    }

    fn used(_: *const anyopaque, _: u32) [2]u32 {
        return .{ 100, 30 };
    }

    fn sheetOf(_: *const anyopaque, name: []const u8) ?u32 {
        if (std.ascii.eqlIgnoreCase(name, "Data")) return 1;
        if (std.ascii.eqlIgnoreCase(name, "My Sheet")) return 2;
        return null;
    }

    fn definedOf(_: *const anyopaque, name: []const u8, _: u32) ?[]const u8 {
        if (std.ascii.eqlIgnoreCase(name, "Rate")) return "Data!$A$1";
        return null;
    }

    fn put(self: *TestBook, sheet: u32, cell: []const u8, v: Value) !void {
        const p = parseCell(cell).?;
        try self.cells.put((@as(u64, sheet) << 40) | (@as(u64, p.row) << 16) | p.col, v);
    }
};

fn testEval(tb: *TestBook, a: Allocator, src: []const u8) !Value {
    const names: Names = .{ .ctx = tb, .sheet = TestBook.sheetOf, .defined = TestBook.definedOf };
    const f = try compile(a, src, names, 0);
    const book: Book = .{ .ctx = tb, .value = TestBook.get, .used = TestBook.used, .now = 45351.5 };
    return eval(&f, book, a, 0, 4, 0);
}

fn expectNum(tb: *TestBook, a: Allocator, want: f64, src: []const u8) !void {
    const v = try testEval(tb, a, src);
    if (v != .number) {
        std.debug.print("{s}: {any}\n", .{ src, v });
        return error.TestUnexpected;
    }
    try std.testing.expectApproxEqAbs(want, v.number, 1e-9);
}

fn expectStr(tb: *TestBook, a: Allocator, want: []const u8, src: []const u8) !void {
    const v = try testEval(tb, a, src);
    if (v != .string) {
        std.debug.print("{s}: {any}\n", .{ src, v });
        return error.TestUnexpected;
    }
    try std.testing.expectEqualStrings(want, v.string);
}

fn expectErr(tb: *TestBook, a: Allocator, want: ErrorCode, src: []const u8) !void {
    const v = try testEval(tb, a, src);
    if (v != .err or v.err != want) {
        std.debug.print("{s}: {any}\n", .{ src, v });
        return error.TestUnexpected;
    }
}

test "evaluate" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var tb = TestBook{ .cells = std.AutoHashMap(u64, Value).init(a) };
    try tb.put(0, "A1", .{ .number = 1 });
    try tb.put(0, "A2", .{ .number = 2 });
    try tb.put(0, "A3", .{ .number = 3 });
    try tb.put(0, "A4", .{ .string = "x" });
    try tb.put(0, "B1", .{ .string = "apple" });
    try tb.put(0, "B2", .{ .string = "pear" });
    try tb.put(0, "B3", .{ .string = "plum" });
    try tb.put(0, "C1", .{ .number = 10 });
    try tb.put(0, "C2", .{ .number = 20 });
    try tb.put(0, "C3", .{ .number = 30 });
    try tb.put(1, "A1", .{ .number = 0.5 });
    try tb.put(2, "B2", .{ .number = 7 });
    try expectNum(&tb, a, 7, "1+2*3");
    try expectNum(&tb, a, 4, "-2^2");
    try expectNum(&tb, a, 64, "2^3^2");
    try expectNum(&tb, a, 0.05, "5%");
    try expectNum(&tb, a, 6, "SUM(A1:A4)");
    try expectNum(&tb, a, 2, "AVERAGE(A1:A3)");
    try expectNum(&tb, a, 3, "COUNT(A1:A4)");
    try expectNum(&tb, a, 4, "COUNTA(A1:A4)");
    try expectNum(&tb, a, 3, "MAX(A:A)");
    try expectNum(&tb, a, 2, "COUNTIF(A1:A4,\">1\")");
    try expectNum(&tb, a, 2, "COUNTIF(B1:B3,\"p*\")");
    try expectNum(&tb, a, 50, "SUMIF(B1:B3,\"p*\",C1:C3)");
    try expectNum(&tb, a, 25, "AVERAGEIF(A1:A3,\">=2\",C1:C3)");
    try expectNum(&tb, a, 30, "VLOOKUP(\"plum\",B1:C3,2,FALSE)");
    try expectNum(&tb, a, 30, "VLOOKUP(\"plum\",B1:C3,2,FALSE())");
    try expectNum(&tb, a, 20, "VLOOKUP(2.5,A1:C3,3)");
    try expectNum(&tb, a, 2, "MATCH(\"pear\",B1:B3,0)");
    try expectNum(&tb, a, 30, "INDEX(C1:C3,3)");
    try expectNum(&tb, a, 0.5, "Data!A1");
    try expectNum(&tb, a, 7, "'My Sheet'!B2");
    try expectNum(&tb, a, 0.5, "Rate");
    try expectNum(&tb, a, 2.68, "ROUND(2.675,2)");
    try expectNum(&tb, a, -3, "ROUND(-2.5,0)");
    try expectNum(&tb, a, 3.2, "ROUNDUP(3.11,1)");
    try expectNum(&tb, a, 3.1, "ROUNDDOWN(3.19,1)");
    try expectNum(&tb, a, -4, "INT(-3.5)");
    try expectNum(&tb, a, 1, "MOD(-3,2)");
    try expectNum(&tb, a, 3, "SQRT(9)");
    try expectNum(&tb, a, 8, "POWER(2,3)");
    try expectNum(&tb, a, 5, "LEN(\"h\u{e9}llo\")");
    try expectStr(&tb, a, "he", "LEFT(\"hello\",2)");
    try expectStr(&tb, a, "llo", "RIGHT(\"hello\",3)");
    try expectStr(&tb, a, "ell", "MID(\"hello\",2,3)");
    try expectStr(&tb, a, "HELLO", "UPPER(\"hello\")");
    try expectStr(&tb, a, "a b", "TRIM(\"  a   b \")");
    try expectStr(&tb, a, "apple1", "B1&A1");
    try expectStr(&tb, a, "applepearplum", "CONCAT(B1:B3)");
    try expectStr(&tb, a, "x-1", "CONCATENATE(A4,\"-\",A1)");
    try expectStr(&tb, a, "3.50", "TEXT(3.5,\"0.00\")");
    try expectStr(&tb, a, "2024-02-29", "TEXT(DATE(2024,2,29),\"yyyy-mm-dd\")");
    try expectNum(&tb, a, 12.5, "VALUE(\"12.5\")");
    try expectStr(&tb, a, "yes", "IF(A1<A2,\"yes\",\"no\")");
    try expectNum(&tb, a, 0, "IFERROR(1/0,0)");
    try expectStr(&tb, a, "FALSE", "AND(TRUE,A1>1)&\"\"");
    try expectStr(&tb, a, "TRUE", "OR(FALSE,A1=1)&\"\"");
    try expectStr(&tb, a, "TRUE", "NOT(FALSE)&\"\"");
    try expectNum(&tb, a, 45351, "TODAY()");
    try expectNum(&tb, a, 60, "DATE(1900,2,29)");
    try expectNum(&tb, a, 2024, "YEAR(45351)");
    try expectNum(&tb, a, 2, "MONTH(45351)");
    try expectNum(&tb, a, 29, "DAY(45351)");
    try expectNum(&tb, a, 3, "ABS(-3)");
    try expectNum(&tb, a, 3, "A3");
    // Implicit intersection with row 5's cell, empty:
    try expectNum(&tb, a, 0, "A1:A10");
    try expectErr(&tb, a, .div0, "1/0");
    try expectErr(&tb, a, .value, "A4+1");
    try expectErr(&tb, a, .ref, "Nowhere!A1");
    try expectErr(&tb, a, .name, "Unknown");
    try expectErr(&tb, a, .na, "VLOOKUP(\"kiwi\",B1:C3,2,FALSE)");
    try expectErr(&tb, a, .num, "SQRT(-1)");
    try expectErr(&tb, a, .ref, "VLOOKUP(\"plum\",B1:C3,3,FALSE)");
    try std.testing.expect((try compile(a, "FOO(1)", .{ .ctx = &tb, .sheet = TestBook.sheetOf, .defined = TestBook.definedOf }, 0)).unknown);
    try std.testing.expectError(error.Syntax, compile(a, "1+", .{ .ctx = &tb, .sheet = TestBook.sheetOf, .defined = TestBook.definedOf }, 0));
    try std.testing.expectError(error.Syntax, compile(a, "SUM(", .{ .ctx = &tb, .sheet = TestBook.sheetOf, .defined = TestBook.definedOf }, 0));
}

test "move references" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const off: Move = .{ .offset = .{ .dr = 1, .dc = 1 } };
    try std.testing.expectEqualStrings("B2+$A$1+C$1+$A3", try moveRefs(a, "A1+$A$1+B$1+$A2", off, "", true));
    try std.testing.expectEqualStrings("SUM(B2:C4)&\"A1\"", try moveRefs(a, "SUM(A1:B3)&\"A1\"", off, "", true));
    try std.testing.expectEqualStrings("Data!B2", try moveRefs(a, "Data!A1", off, "", true));
    try std.testing.expectEqualStrings("#REF!", try moveRefs(a, "A1", .{ .offset = .{ .dr = -1, .dc = 0 } }, "", true));
    try std.testing.expectEqualStrings("B:B+3:3", try moveRefs(a, "A:A+2:2", off, "", true));
    const ins: Move = .{ .rows = .{ .at = 1, .n = 2 } };
    try std.testing.expectEqualStrings("A1+A4+SUM(A1:A7)+Data!A2", try moveRefs(a, "A1+A2+SUM(A1:A5)+Data!A2", ins, "Sheet1", true));
    try std.testing.expectEqualStrings("Sheet1!A4", try moveRefs(a, "Sheet1!A2", ins, "sheet1", false));
    const del: Move = .{ .rows = .{ .at = 1, .n = -2 } };
    try std.testing.expectEqualStrings("A1+#REF!+A2+SUM(A1:A3)", try moveRefs(a, "A1+A2+A4+SUM(A1:A5)", del, "S", true));
    const delc: Move = .{ .cols = .{ .at = 0, .n = -1 } };
    try std.testing.expectEqualStrings("#REF!+A1+SUM(A1:B1)", try moveRefs(a, "A1+B1+SUM(A1:C1)", delc, "S", true));
    try std.testing.expectEqualStrings("'My Sheet'!B1", try moveRefs(a, "'My Sheet'!A1", .{ .cols = .{ .at = 0, .n = 1 } }, "My Sheet", false));
    try std.testing.expectEqualStrings("LOG10(A1)", try moveRefs(a, "LOG10(A1)", .{ .offset = .{ .dr = 0, .dc = 0 } }, "", true));
}

test "prefixes and cells" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("_xlfn.CONCAT(A1)", try withPrefixes(a, "CONCAT(A1)", true));
    try std.testing.expectEqualStrings("CONCAT(A1)", try withPrefixes(a, "_xlfn.CONCAT(A1)", false));
    var b: [16]u8 = undefined;
    try std.testing.expectEqualStrings("AB12", cellName(&b, 11, 27));
    try std.testing.expectEqualStrings("XFD", colName(&b, 16383));
    try std.testing.expectEqual(@as(u32, 16383), parseCell("XFD1").?.col);
    try std.testing.expect(parseCell("A0") == null);
    try std.testing.expect(wildMatch("a*c", "ABBC"));
    try std.testing.expect(!wildMatch("a?c", "abbc"));
    try std.testing.expect(wildMatch("~*", "*"));
}
