// D3DXOF.ZDL: COM interfaces for DirectX (.x) files: registering
// templates, reading objects, and saving.
// The format itself is in d3dxof/file.zig.
const std = @import("std");
const zdos = @import("zdos");
const abi = @import("abi");
const xf = @import("d3dxof/file.zig");
const w = zdos.win32;
const Api = zdos.d3dxof_api.Api;
const GUID = zdos.ole_api.GUID;

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("d3dxof/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

const cc = w.cc;
const a = zdos.allocator;
const HRESULT = i32;
const DWORD = u32;
const P = ?*anyopaque;
const guid = w.guid;

pub const zdos_library: Api = blk: {
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| @field(t, f.name) = &@field(@This(), f.name);
    break :blk t;
};

const OK: HRESULT = 0;

fn err(code: u32) HRESULT {
    return @bitCast(0x88760000 | code);
}

const BADOBJECT = err(850);
const BADVALUE = err(851);
const BADALLOC = err(854);
const NOTFOUND = err(855);
const FILENOTFOUND = err(857);
const RESOURCENOTFOUND = err(858);
const BADFILETYPE = err(861);
const BADFILEVERSION = err(862);
const BADFILEFLOATSIZE = err(863);
const BADFILECOMPRESSIONTYPE = err(864);
const PARSEERROR = err(866);
const NOTEMPLATE = err(867);
const BADDATAREFERENCE = err(869);
const NOMOREOBJECTS = err(871);

fn errorOf(e: xf.Error) HRESULT {
    return switch (e) {
        error.NotXFile => BADFILETYPE,
        error.BadVersion => BADFILEVERSION,
        error.BadFloatSize => BADFILEFLOATSIZE,
        error.Compressed => BADFILECOMPRESSIONTYPE,
        error.Syntax => PARSEERROR,
        error.UnknownTemplate => NOTEMPLATE,
        error.UnknownReference => BADDATAREFERENCE,
        error.OutOfMemory => BADALLOC,
    };
}

const CLSID_CDirectXFile = guid(0x4516EC43, 0x8F20, 0x11D0, .{ 0x9B, 0x6D, 0x00, 0x00, 0xC0, 0x78, 0x1B, 0xC3 });

fn iid(n: u32) GUID {
    return guid(0x3D82AB40 + n, 0x62DA, 0x11CF, .{ 0xAB, 0x39, 0x00, 0x20, 0xAF, 0x71, 0xE4, 0x33 });
}

const IID_IUnknown = guid(0, 0, 0, .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 });
const IID_IClassFactory = guid(1, 0, 0, .{ 0xC0, 0, 0, 0, 0, 0, 0, 0x46 });
const IID_File = iid(0);
const IID_Enum = iid(1);
const IID_Save = iid(2);
const IID_Object = iid(3);
const IID_Data = iid(4);
const IID_Reference = iid(5);

// OBJECTS: each is its own COM pointer, the vtable first

fn Base(comptime T: type, comptime ids: []const GUID) type {
    return struct {
        pub fn QueryInterface(x: *T, id: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return w.E_POINTER;
            o.* = null;
            const ok = w.sameGuid(id, IID_IUnknown) or for (ids) |q| {
                if (w.sameGuid(id, q)) break true;
            } else false;
            if (!ok) return w.E_NOINTERFACE;
            x.refs += 1;
            o.* = x;
            return OK;
        }
        pub fn AddRef(x: *T) callconv(cc) u32 {
            x.refs += 1;
            return x.refs;
        }
        pub fn Release(x: *T) callconv(cc) u32 {
            x.refs -= 1;
            if (x.refs > 0) return x.refs;
            x.destroy();
            a.destroy(x);
            return 0;
        }
    };
}

fn vtable(comptime names: []const []const u8, comptime spaces: anytype) [names.len]*const anyopaque {
    comptime {
        var t: [names.len]*const anyopaque = undefined;
        for (names, 0..) |n, i| {
            t[i] = for (spaces) |S| {
                if (@hasDecl(S, n)) break @ptrCast(&@field(S, n));
            } else @compileError("no method " ++ n);
        }
        return t;
    }
}

const unknown = [_][]const u8{ "QueryInterface", "AddRef", "Release" };

// FILE OBJECT: keeps the registered templates

const XFile = extern struct {
    vtbl: *const anyopaque = @ptrCast(&vt),
    refs: u32 = 1,
    templates: *std.ArrayListUnmanaged([]u8),

    fn destroy(x: *XFile) void {
        for (x.templates.items) |t| a.free(t);
        x.templates.deinit(a);
        a.destroy(x.templates);
    }

    const base = Base(XFile, &.{IID_File});
    const vt = vtable(&(unknown ++ [_][]const u8{ "CreateEnumObject", "CreateSaveObject", "RegisterTemplates" }), .{ calls, base });

    // A parser that knows them and the standard templates
    fn parser(x: *XFile) xf.Error!*Shared {
        const s = try a.create(Shared);
        s.* = .{ .file = .init(a) };
        errdefer s.drop();
        s.file.strict = true;
        try s.file.read(xf.standard);
        for (x.templates.items) |t| try s.file.read(t);
        return s;
    }

    const calls = struct {
        pub fn CreateEnumObject(x: *XFile, source: P, how: DWORD, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return BADVALUE;
            o.* = null;
            const from = source orelse return BADVALUE;
            var own: ?[]u8 = null;
            defer if (own) |b| a.free(b);
            // DXFILELOAD_FROMFILE 0, FROMRESOURCE 1, FROMMEMORY 2:
            const bytes: []const u8 = switch (how) {
                0 => blk: {
                    own = readFile(std.mem.span(@as([*:0]const u8, @ptrCast(from)))) orelse return FILENOTFOUND;
                    break :blk own.?;
                },
                1 => resource(@ptrCast(@alignCast(from))) orelse return RESOURCENOTFOUND,
                2 => blk: {
                    const m: *const extern struct { p: [*]const u8, n: DWORD } = @ptrCast(@alignCast(from));
                    break :blk m.p[0..m.n];
                },
                else => return BADVALUE,
            };
            const s = x.parser() catch |e| return errorOf(e);
            s.file.read(bytes) catch |e| {
                s.drop();
                return errorOf(e);
            };
            const n = a.create(Enum) catch {
                s.drop();
                return BADALLOC;
            };
            n.* = .{ .shared = s };
            o.* = n;
            return OK;
        }
        pub fn CreateSaveObject(x: *XFile, path: ?[*:0]const u8, format: DWORD, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return BADVALUE;
            o.* = null;
            const p = std.mem.span(path orelse return BADVALUE);
            const s = x.parser() catch |e| return errorOf(e);
            const n = a.create(Save) catch {
                s.drop();
                return BADALLOC;
            };
            // DXFILEFORMAT_TEXT 1, COMPRESSED 2 (saved uncompressed):
            const writer = a.create(xf.Writer) catch {
                s.drop();
                a.destroy(n);
                return BADALLOC;
            };
            writer.* = .{ .a = a, .binary = format & 1 == 0 };
            n.* = .{ .shared = s, .writer = writer, .path = (a.dupeZ(u8, p) catch return BADALLOC).ptr };
            writer.header() catch return BADALLOC;
            o.* = n;
            return OK;
        }
        pub fn RegisterTemplates(x: *XFile, data: ?[*]const u8, size: DWORD) callconv(cc) HRESULT {
            const bytes = (data orelse return BADVALUE)[0..size];
            var f = xf.File.init(a);
            defer f.deinit();
            // new templates may use those registered before:
            f.read(xf.standard) catch |e| return errorOf(e);
            for (x.templates.items) |t| f.read(t) catch |e| return errorOf(e);
            f.read(bytes) catch |e| return errorOf(e);
            const copy = a.dupe(u8, bytes) catch return BADALLOC;
            x.templates.append(a, copy) catch return BADALLOC;
            return OK;
        }
    };
};

fn readFile(path: []const u8) ?[]u8 {
    const f = zdos.open(path, .read) catch return null;
    defer f.close();
    const b = a.alloc(u8, @intCast(f.size() catch return null)) catch return null;
    var n: usize = 0;
    while (n < b.len) {
        const k = f.read(b[n..]) catch 0;
        if (k == 0) {
            a.free(b);
            return null;
        }
        n += k;
    }
    return b;
}

fn resource(r: *const extern struct { module: w.HANDLE, name: ?[*:0]const u8, kind: ?[*:0]const u8 }) ?[]const u8 {
    const k = zdos.library(zdos.kernel_api.Api, "KERNEL") catch return null;
    const h = k.FindResourceA(r.module, r.name, r.kind);
    if (h == 0) return null;
    const p = k.LockResource(k.LoadResource(r.module, h)) orelse return null;
    return @as([*]const u8, @ptrCast(p))[0..k.SizeofResource(r.module, h)];
}

// A parsed file, kept while any of its objects is in use
const Shared = struct {
    file: xf.File,
    refs: u32 = 1,

    fn drop(s: *Shared) void {
        s.refs -= 1;
        if (s.refs > 0) return;
        s.file.deinit();
        a.destroy(s);
    }
};

// ENUM OBJECT: the top objects of a file, in order

const Enum = extern struct {
    vtbl: *const anyopaque = @ptrCast(&vt),
    refs: u32 = 1,
    next: u32 = 0,
    shared: *Shared,

    fn destroy(x: *Enum) void {
        x.shared.drop();
    }

    const base = Base(Enum, &.{IID_Enum});
    const vt = vtable(&(unknown ++ [_][]const u8{ "GetNextDataObject", "GetDataObjectById", "GetDataObjectByName" }), .{ calls, base });

    const calls = struct {
        pub fn GetNextDataObject(x: *Enum, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return BADVALUE;
            o.* = null;
            const list = x.shared.file.objects.items;
            if (x.next >= list.len) return NOMOREOBJECTS;
            x.next += 1;
            return give(x.shared, list[x.next - 1], o);
        }
        pub fn GetDataObjectById(x: *Enum, id: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return BADVALUE;
            o.* = null;
            for (x.shared.file.named.items) |q| if (q.guid) |g| {
                if (w.sameGuid(id, @bitCast(g))) return give(x.shared, q, o);
            };
            return NOTFOUND;
        }
        pub fn GetDataObjectByName(x: *Enum, name: ?[*:0]const u8, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return BADVALUE;
            o.* = null;
            return give(x.shared, x.shared.file.find(std.mem.span(name orelse return BADVALUE)) orelse return NOTFOUND, o);
        }
    };
};

fn give(s: *Shared, q: *const xf.Object, o: *P) HRESULT {
    const n = a.create(Data) catch return BADALLOC;
    n.* = .{ .shared = s, .object = q };
    s.refs += 1;
    o.* = n;
    return OK;
}

// GetName output: the size, and the name if given a buffer
fn nameOut(name: []const u8, buf: ?[*]u8, size: ?*DWORD) HRESULT {
    const n = size orelse return BADVALUE;
    const need: DWORD = @intCast(if (name.len == 0) 0 else name.len + 1);
    if (buf) |b| {
        if (n.* < need) return BADVALUE;
        @memcpy(b[0..name.len], name);
        if (n.* > name.len) b[name.len] = 0;
    }
    n.* = need;
    return OK;
}

// DATA: an object read from the file or created for saving; a
// reference ({name}) gives it through Resolve

const Data = extern struct {
    vtbl: *const anyopaque = @ptrCast(&vt),
    refs: u32 = 1,
    next: u32 = 0,
    shared: *Shared,
    object: *const xf.Object,

    fn destroy(x: *Data) void {
        x.shared.drop();
    }

    const base = Base(Data, &.{ IID_Object, IID_Data });
    const vt = vtable(&(unknown ++ [_][]const u8{ "GetName", "GetId", "GetData", "GetType", "GetNextObject", "AddDataObject", "AddDataReference", "AddBinaryObject" }), .{ calls, named, base });

    // Objects created for saving are changed through this
    fn own(x: *Data) *xf.Object {
        return @constCast(x.object);
    }

    fn add(x: *Data, c: xf.Child) HRESULT {
        const o = x.own();
        const al = x.shared.file.arena.allocator();
        const n = al.alloc(xf.Child, o.children.len + 1) catch return BADALLOC;
        @memcpy(n[0..o.children.len], o.children);
        n[o.children.len] = c;
        o.children = n;
        return OK;
    }

    const calls = struct {
        pub fn GetData(x: *Data, member: ?[*:0]const u8, size: ?*DWORD, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return BADVALUE;
            const q = x.object;
            var at: usize = 0;
            var end = q.data.len;
            if (member) |m| {
                at = q.member(std.mem.span(m)) orelse return NOTFOUND;
                for (q.members) |s| if (s > at and s < end) {
                    end = s;
                };
            }
            o.* = @constCast(q.data.ptr + at);
            if (size) |s| s.* = @intCast(end - at);
            return OK;
        }
        pub fn GetType(x: *Data, out: ?*?*const GUID) callconv(cc) HRESULT {
            (out orelse return BADVALUE).* = @ptrCast(&x.object.template.guid);
            return OK;
        }
        pub fn GetNextObject(x: *Data, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return BADVALUE;
            o.* = null;
            if (x.next >= x.object.children.len) return NOMOREOBJECTS;
            const c = x.object.children[x.next];
            x.next += 1;
            if (!c.reference) return give(x.shared, c.object, o);
            const n = a.create(Reference) catch return BADALLOC;
            n.* = .{ .shared = x.shared, .object = c.object };
            x.shared.refs += 1;
            o.* = n;
            return OK;
        }
        pub fn AddDataObject(x: *Data, p: ?*Data) callconv(cc) HRESULT {
            const q = p orelse return BADVALUE;
            if (q.vtbl != @as(*const anyopaque, @ptrCast(&vt)) or q.shared != x.shared) return BADOBJECT;
            return x.add(.{ .object = q.object });
        }
        pub fn AddDataReference(x: *Data, name: ?[*:0]const u8, id: ?*const GUID) callconv(cc) HRESULT {
            const al = x.shared.file.arena.allocator();
            if (name) |n| if (x.shared.file.find(std.mem.span(n))) |o| return x.add(.{ .object = o, .reference = true });
            if (id) |g| for (x.shared.file.named.items) |q| if (q.guid) |e| {
                if (w.sameGuid(g, @bitCast(e))) return x.add(.{ .object = q, .reference = true });
            };
            // not found: an object saved later:
            const n = al.create(xf.Object) catch return BADALLOC;
            n.* = .{ .template = x.object.template, .name = al.dupe(u8, std.mem.span(name orelse return BADVALUE)) catch return BADALLOC };
            return x.add(.{ .object = n, .reference = true });
        }
        pub fn AddBinaryObject(_: *Data, _: ?[*:0]const u8, _: ?*const GUID, _: ?[*:0]const u8, _: P, _: DWORD) callconv(cc) HRESULT {
            return w.E_NOTIMPL;
        }
    };
};

// Methods shared by data and references
const named = struct {
    pub fn GetName(x: *Data, buf: ?[*]u8, size: ?*DWORD) callconv(cc) HRESULT {
        return nameOut(x.object.name, buf, size);
    }
    pub fn GetId(x: *Data, out: ?*GUID) callconv(cc) HRESULT {
        (out orelse return BADVALUE).* = @bitCast(x.object.guid orelse std.mem.zeroes(xf.GUID));
        return OK;
    }
};

const Reference = extern struct {
    vtbl: *const anyopaque = @ptrCast(&vt),
    refs: u32 = 1,
    next: u32 = 0,
    shared: *Shared,
    object: *const xf.Object,

    fn destroy(x: *Reference) void {
        x.shared.drop();
    }

    const base = Base(Reference, &.{ IID_Object, IID_Reference });
    const vt = vtable(&(unknown ++ [_][]const u8{ "GetName", "GetId", "Resolve" }), .{ calls, named, base });

    const calls = struct {
        pub fn Resolve(x: *Reference, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return BADVALUE;
            o.* = null;
            return give(x.shared, x.object, o);
        }
    };
};

// SAVING: built in memory, the file written on release

const Save = extern struct {
    vtbl: *const anyopaque = @ptrCast(&vt),
    refs: u32 = 1,
    shared: *Shared,
    writer: *xf.Writer,
    path: [*:0]u8,

    fn destroy(x: *Save) void {
        _ = x.flush();
        x.writer.out.deinit(a);
        a.destroy(x.writer);
        a.free(std.mem.span(x.path));
        x.shared.drop();
    }

    fn flush(x: *Save) HRESULT {
        const f = zdos.open(std.mem.span(x.path), .write) catch return FILENOTFOUND;
        defer f.close();
        f.writeAll(x.writer.out.items) catch return BADALLOC;
        return OK;
    }

    const base = Base(Save, &.{IID_Save});
    const vt = vtable(&(unknown ++ [_][]const u8{ "SaveTemplates", "CreateDataObject", "SaveData" }), .{ calls, base });

    fn templateOf(x: *Save, id: ?*const GUID) ?*const xf.Template {
        for (x.shared.file.templates.items) |t| if (w.sameGuid(id, @bitCast(t.guid))) return t;
        return null;
    }

    const calls = struct {
        pub fn SaveTemplates(x: *Save, n: DWORD, ids: ?[*]const ?*const GUID) callconv(cc) HRESULT {
            for ((ids orelse return BADVALUE)[0..n]) |id| x.writer.template(x.templateOf(id) orelse return NOTEMPLATE) catch return BADALLOC;
            return OK;
        }
        pub fn CreateDataObject(x: *Save, kind: ?*const GUID, name: ?[*:0]const u8, id: ?*const GUID, size: DWORD, data: ?[*]const u8, out: ?*P) callconv(cc) HRESULT {
            const o = out orelse return BADVALUE;
            o.* = null;
            const t = x.templateOf(kind) orelse return NOTEMPLATE;
            const al = x.shared.file.arena.allocator();
            const q = al.create(xf.Object) catch return BADALLOC;
            q.* = .{ .template = t };
            if (name) |n| q.name = al.dupe(u8, std.mem.span(n)) catch return BADALLOC;
            if (id) |g| q.guid = @bitCast(g.*);
            if (data) |p| q.data = al.dupe(u8, p[0..size]) catch return BADALLOC;
            if (q.name.len > 0 or id != null) x.shared.file.named.append(al, q) catch return BADALLOC;
            return give(x.shared, q, o);
        }
        pub fn SaveData(x: *Save, p: ?*Data) callconv(cc) HRESULT {
            const q = p orelse return BADVALUE;
            if (q.vtbl != @as(*const anyopaque, @ptrCast(&Data.vt))) return BADOBJECT;
            x.writer.object(&x.shared.file, q.object) catch return BADALLOC;
            return OK;
        }
    };
};

// EXPORTS

pub fn DirectXFileCreate(out: ?*P) callconv(cc) HRESULT {
    const o = out orelse return BADVALUE;
    o.* = null;
    const list = a.create(std.ArrayListUnmanaged([]u8)) catch return BADALLOC;
    list.* = .empty;
    const x = a.create(XFile) catch {
        a.destroy(list);
        return BADALLOC;
    };
    x.* = .{ .templates = list };
    o.* = x;
    return OK;
}

pub fn DllCanUnloadNow() callconv(cc) HRESULT {
    return w.S_FALSE;
}

const Factory = extern struct { vtbl: *const anyopaque };
var factory: Factory = .{ .vtbl = @ptrCast(&vtable(&(unknown ++ [_][]const u8{ "CreateInstance", "LockServer" }), .{factory_calls})) };

const factory_calls = struct {
    pub fn QueryInterface(f: *Factory, id: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
        const o = out orelse return w.E_POINTER;
        o.* = null;
        if (!w.sameGuid(id, IID_IUnknown) and !w.sameGuid(id, IID_IClassFactory)) return w.E_NOINTERFACE;
        o.* = f;
        return OK;
    }
    pub fn AddRef(_: *Factory) callconv(cc) u32 {
        return 2;
    }
    pub fn Release(_: *Factory) callconv(cc) u32 {
        return 1;
    }
    pub fn CreateInstance(_: *Factory, outer: P, id: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
        const o = out orelse return w.E_POINTER;
        o.* = null;
        if (outer != null) return w.CLASS_E_NOAGGREGATION;
        var p: P = null;
        const r = DirectXFileCreate(&p);
        if (r != OK) return r;
        const x: *XFile = @ptrCast(@alignCast(p.?));
        defer _ = XFile.base.Release(x);
        return XFile.base.QueryInterface(x, id, out);
    }
    pub fn LockServer(_: *Factory, _: w.BOOL) callconv(cc) HRESULT {
        return OK;
    }
};

pub fn DllGetClassObject(clsid: ?*const GUID, id: ?*const GUID, out: ?*P) callconv(cc) HRESULT {
    const o = out orelse return w.E_POINTER;
    o.* = null;
    if (!w.sameGuid(clsid, CLSID_CDirectXFile)) return w.CLASS_E_CLASSNOTAVAILABLE;
    return factory_calls.QueryInterface(&factory, id, out);
}

// not exported in zig build test, where all library exports
// would clash
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
