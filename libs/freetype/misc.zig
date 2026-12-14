// Lists, and the FreeType functions for other font formats and modules
// (here only failing)
const t = @import("types.zig");

// LISTS

pub fn FT_List_Find(l: ?*t.List, data: ?*anyopaque) callconv(.c) ?*t.ListNode {
    var n = (l orelse return null).head;
    while (n) |x| : (n = x.next) {
        if (x.data == data) return x;
    }
    return null;
}

pub fn FT_List_Add(l: ?*t.List, node: ?*t.ListNode) callconv(.c) void {
    const list = l orelse return;
    const n = node orelse return;
    n.next = null;
    n.prev = list.tail;
    if (list.tail) |x| x.next = n else list.head = n;
    list.tail = n;
}

pub fn FT_List_Insert(l: ?*t.List, node: ?*t.ListNode) callconv(.c) void {
    const list = l orelse return;
    const n = node orelse return;
    n.prev = null;
    n.next = list.head;
    if (list.head) |x| x.prev = n else list.tail = n;
    list.head = n;
}

pub fn FT_List_Remove(l: ?*t.List, node: ?*t.ListNode) callconv(.c) void {
    const list = l orelse return;
    const n = node orelse return;
    if (n.prev) |p| p.next = n.next else list.head = n.next;
    if (n.next) |x| x.prev = n.prev else list.tail = n.prev;
}

pub fn FT_List_Up(l: ?*t.List, node: ?*t.ListNode) callconv(.c) void {
    const list = l orelse return;
    const n = node orelse return;
    if (list.head == n) return;
    FT_List_Remove(list, n);
    FT_List_Insert(list, n);
}

const Iterator = *const fn (?*t.ListNode, ?*anyopaque) callconv(.c) t.Err;
const Destructor = *const fn (?*t.Memory, ?*anyopaque, ?*anyopaque) callconv(.c) void;

pub fn FT_List_Iterate(l: ?*t.List, it: ?Iterator, user: ?*anyopaque) callconv(.c) t.Err {
    const list = l orelse return t.err_invalid_argument;
    const f = it orelse return t.err_invalid_argument;
    var n = list.head;
    while (n) |x| {
        n = x.next;
        const e = f(x, user);
        if (e != 0) return e;
    }
    return 0;
}

pub fn FT_List_Finalize(l: ?*t.List, destroy: ?Destructor, m: ?*t.Memory, user: ?*anyopaque) callconv(.c) void {
    const list = l orelse return;
    var n = list.head;
    while (n) |x| {
        n = x.next;
        if (destroy) |d| d(m, x.data, user);
        if (m) |mm| mm.free(mm, x);
    }
    list.* = .{};
}

// TRACES AND MODULES

pub fn FT_Trace_Set_Level(_: ?[*:0]const u8) callconv(.c) void {}

pub fn FT_Trace_Set_Default_Level() callconv(.c) void {}

pub fn FT_Set_Log_Handler(_: ?*const anyopaque) callconv(.c) void {}

pub fn FT_Set_Default_Log_Handler() callconv(.c) void {}

pub fn FT_Error_String(_: t.Err) callconv(.c) ?[*:0]const u8 {
    return null;
}

pub fn FT_Add_Module(l: ?*anyopaque, _: ?*const anyopaque) callconv(.c) t.Err {
    return if (l == null) t.err_invalid_library else t.err_unimplemented;
}

pub fn FT_Get_Module(_: ?*anyopaque, _: ?[*:0]const u8) callconv(.c) ?*anyopaque {
    return null;
}

pub fn FT_Remove_Module(l: ?*anyopaque, _: ?*anyopaque) callconv(.c) t.Err {
    return if (l == null) t.err_invalid_library else t.err_invalid_argument;
}

pub fn FT_Set_Debug_Hook(_: ?*anyopaque, _: c_uint, _: ?*const anyopaque) callconv(.c) void {}

pub fn FT_Get_TrueType_Engine_Type(_: ?*anyopaque) callconv(.c) c_uint {
    return 0;
}

pub fn FT_Get_Renderer(_: ?*anyopaque, _: c_uint) callconv(.c) ?*anyopaque {
    return null;
}

pub fn FT_Set_Renderer(_: ?*anyopaque, _: ?*anyopaque, _: c_uint, _: ?*anyopaque) callconv(.c) t.Err {
    return t.err_invalid_argument;
}

// COMPRESSED STREAMS

pub fn FT_Stream_OpenGzip(_: ?*t.Stream, _: ?*t.Stream) callconv(.c) t.Err {
    return t.err_unimplemented;
}

pub fn FT_Gzip_Uncompress(_: ?*t.Memory, _: ?[*]u8, _: ?*c_ulong, _: ?[*]const u8, _: c_ulong) callconv(.c) t.Err {
    return t.err_unimplemented;
}

pub fn FT_Stream_OpenLZW(_: ?*t.Stream, _: ?*t.Stream) callconv(.c) t.Err {
    return t.err_unimplemented;
}

pub fn FT_Stream_OpenBzip2(_: ?*t.Stream, _: ?*t.Stream) callconv(.c) t.Err {
    return t.err_unimplemented;
}

// OTHER FORMATS

pub fn FT_Get_BDF_Charset_ID(_: ?*t.FaceRec, _: ?*?[*:0]const u8, _: ?*?[*:0]const u8) callconv(.c) t.Err {
    return t.err_invalid_argument;
}

pub fn FT_Get_BDF_Property(_: ?*t.FaceRec, _: ?[*:0]const u8, _: ?*anyopaque) callconv(.c) t.Err {
    return t.err_invalid_argument;
}

pub fn FT_Get_CID_Registry_Ordering_Supplement(_: ?*t.FaceRec, _: ?*?[*:0]const u8, _: ?*?[*:0]const u8, _: ?*c_int) callconv(.c) t.Err {
    return t.err_invalid_argument;
}

pub fn FT_Get_CID_Is_Internally_CID_Keyed(_: ?*t.FaceRec, k: ?*u8) callconv(.c) t.Err {
    if (k) |p| p.* = 0;
    return t.err_invalid_argument;
}

pub fn FT_Get_CID_From_Glyph_Index(_: ?*t.FaceRec, _: c_uint, _: ?*c_uint) callconv(.c) t.Err {
    return t.err_invalid_argument;
}

pub fn FT_Get_PFR_Metrics(_: ?*t.FaceRec, _: ?*c_uint, _: ?*c_uint, _: ?*t.Fixed, _: ?*t.Fixed) callconv(.c) t.Err {
    return t.err_unknown_format;
}

pub fn FT_Get_PFR_Kerning(_: ?*t.FaceRec, _: c_uint, _: c_uint, v: ?*t.Vector) callconv(.c) t.Err {
    if (v) |p| p.* = .{};
    return t.err_unknown_format;
}

pub fn FT_Get_PFR_Advance(_: ?*t.FaceRec, _: c_uint, _: ?*t.Pos) callconv(.c) t.Err {
    return t.err_unknown_format;
}

pub fn FT_Get_WinFNT_Header(_: ?*t.FaceRec, _: ?*anyopaque) callconv(.c) t.Err {
    return t.err_invalid_argument;
}

pub fn FT_Get_PS_Font_Info(_: ?*t.FaceRec, _: ?*anyopaque) callconv(.c) t.Err {
    return t.err_invalid_argument;
}

pub fn FT_Get_PS_Font_Private(_: ?*t.FaceRec, _: ?*anyopaque) callconv(.c) t.Err {
    return t.err_invalid_argument;
}

pub fn FT_Get_PS_Font_Value(_: ?*t.FaceRec, _: c_uint, _: c_uint, _: ?*anyopaque, _: c_long) callconv(.c) c_long {
    return -1;
}

pub fn FT_TrueTypeGX_Validate(_: ?*t.FaceRec, _: c_uint, _: ?*anyopaque, _: c_uint) callconv(.c) t.Err {
    return t.err_unimplemented;
}

pub fn FT_TrueTypeGX_Free(_: ?*t.FaceRec, _: ?*anyopaque) callconv(.c) void {}

pub fn FT_ClassicKern_Validate(_: ?*t.FaceRec, _: c_uint, _: ?*anyopaque) callconv(.c) t.Err {
    return t.err_unimplemented;
}

pub fn FT_ClassicKern_Free(_: ?*t.FaceRec, _: ?*anyopaque) callconv(.c) void {}

pub fn FT_OpenType_Validate(_: ?*t.FaceRec, _: c_uint, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque, _: ?*anyopaque) callconv(.c) t.Err {
    return t.err_unimplemented;
}

pub fn FT_OpenType_Free(_: ?*t.FaceRec, _: ?*anyopaque) callconv(.c) void {}
