// METAFILES, EFFECTS, IMAGE ITEMS: none here, NotImplemented
const zdos = @import("zdos");
const T = zdos.gdiplus_api;
const core = @import("../gdiplus.zig");
const cc = core.cc;
const Status = T.Status;
const P = T.P;
const PP = T.PP;
const CP = T.CP;
const WS = T.WS;
const PointF = T.PointF;
const RectF = T.RectF;

fn none(out: PP) Status {
    if (out) |o| o.* = null;
    return T.NotImplemented;
}

// METAFILES

pub fn GdipCreateMetafileFromEmf(_: usize, _: i32, out: PP) callconv(cc) Status {
    return none(out);
}

pub fn GdipCreateMetafileFromWmf(_: usize, _: i32, _: CP, out: PP) callconv(cc) Status {
    return none(out);
}

pub fn GdipCreateMetafileFromFile(_: WS, out: PP) callconv(cc) Status {
    return none(out);
}

pub fn GdipCreateMetafileFromWmfFile(_: WS, _: CP, out: PP) callconv(cc) Status {
    return none(out);
}

pub fn GdipCreateMetafileFromStream(_: P, out: PP) callconv(cc) Status {
    return none(out);
}

pub fn GdipRecordMetafile(_: usize, _: i32, _: ?*const RectF, _: i32, _: WS, out: PP) callconv(cc) Status {
    return none(out);
}

pub fn GdipRecordMetafileI(_: usize, _: i32, _: ?*const T.Rect, _: i32, _: WS, out: PP) callconv(cc) Status {
    return none(out);
}

pub fn GdipRecordMetafileFileName(_: WS, _: usize, _: i32, _: ?*const RectF, _: i32, _: WS, out: PP) callconv(cc) Status {
    return none(out);
}

pub fn GdipRecordMetafileFileNameI(_: WS, _: usize, _: i32, _: ?*const T.Rect, _: i32, _: WS, out: PP) callconv(cc) Status {
    return none(out);
}

pub fn GdipRecordMetafileStream(_: P, _: usize, _: i32, _: ?*const RectF, _: i32, _: WS, out: PP) callconv(cc) Status {
    return none(out);
}

pub fn GdipRecordMetafileStreamI(_: P, _: usize, _: i32, _: ?*const T.Rect, _: i32, _: WS, out: PP) callconv(cc) Status {
    return none(out);
}

pub fn GdipConvertToEmfPlus(_: CP, _: P, _: ?*i32, _: i32, _: WS, out: PP) callconv(cc) Status {
    return none(out);
}

pub fn GdipConvertToEmfPlusToFile(_: CP, _: P, _: ?*i32, _: WS, _: i32, _: WS, out: PP) callconv(cc) Status {
    return none(out);
}

pub fn GdipConvertToEmfPlusToStream(_: CP, _: P, _: ?*i32, _: P, _: i32, _: WS, out: PP) callconv(cc) Status {
    return none(out);
}

pub fn GdipGetHemfFromMetafile(_: P, out: ?*usize) callconv(cc) Status {
    if (out) |o| o.* = 0;
    return T.NotImplemented;
}

pub fn GdipEmfToWmfBits(_: usize, _: u32, _: ?[*]u8, _: i32, _: i32) callconv(cc) u32 {
    return 0;
}

pub fn GdipGetMetafileHeaderFromEmf(_: usize, _: ?*anyopaque) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipGetMetafileHeaderFromFile(_: WS, _: ?*anyopaque) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipGetMetafileHeaderFromMetafile(_: P, _: ?*anyopaque) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipGetMetafileHeaderFromStream(_: P, _: ?*anyopaque) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipGetMetafileDownLevelRasterizationLimit(_: CP, out: ?*u32) callconv(cc) Status {
    if (out) |o| o.* = 0;
    return T.NotImplemented;
}

pub fn GdipSetMetafileDownLevelRasterizationLimit(_: P, _: u32) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipPlayMetafileRecord(_: CP, _: i32, _: u32, _: u32, _: ?[*]const u8) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipEnumerateMetafileDestPoint(_: P, _: CP, _: ?*const PointF, _: CP, _: P, _: CP) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipEnumerateMetafileDestPointI(_: P, _: CP, _: ?*const T.Point, _: CP, _: P, _: CP) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipEnumerateMetafileDestPoints(_: P, _: CP, _: ?[*]const PointF, _: i32, _: CP, _: P, _: CP) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipEnumerateMetafileDestPointsI(_: P, _: CP, _: ?[*]const T.Point, _: i32, _: CP, _: P, _: CP) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipEnumerateMetafileDestRect(_: P, _: CP, _: ?*const RectF, _: CP, _: P, _: CP) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipEnumerateMetafileDestRectI(_: P, _: CP, _: ?*const T.Rect, _: CP, _: P, _: CP) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipEnumerateMetafileSrcRectDestPoint(_: P, _: CP, _: ?*const PointF, _: ?*const RectF, _: i32, _: CP, _: P, _: CP) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipEnumerateMetafileSrcRectDestPointI(_: P, _: CP, _: ?*const T.Point, _: ?*const T.Rect, _: i32, _: CP, _: P, _: CP) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipEnumerateMetafileSrcRectDestPoints(_: P, _: CP, _: ?[*]const PointF, _: i32, _: ?*const RectF, _: i32, _: CP, _: P, _: CP) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipEnumerateMetafileSrcRectDestPointsI(_: P, _: CP, _: ?[*]const T.Point, _: i32, _: ?*const T.Rect, _: i32, _: CP, _: P, _: CP) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipEnumerateMetafileSrcRectDestRect(_: P, _: CP, _: ?*const RectF, _: ?*const RectF, _: i32, _: CP, _: P, _: CP) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipEnumerateMetafileSrcRectDestRectI(_: P, _: CP, _: ?*const T.Rect, _: ?*const T.Rect, _: i32, _: CP, _: P, _: CP) callconv(cc) Status {
    return T.NotImplemented;
}

// EFFECTS

pub fn GdipCreateEffect(_: T.GUID, out: PP) callconv(cc) Status {
    return none(out);
}

pub fn GdipDeleteEffect(e: P) callconv(cc) Status {
    if (e == null) return T.InvalidParameter;
    return T.NotImplemented;
}

pub fn GdipGetEffectParameterSize(_: P, out: ?*u32) callconv(cc) Status {
    if (out) |o| o.* = 0;
    return T.NotImplemented;
}

pub fn GdipGetEffectParameters(_: P, _: ?*u32, _: ?*anyopaque) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipSetEffectParameters(_: P, _: CP, _: u32) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipBitmapApplyEffect(_: P, _: P, _: ?*anyopaque, _: i32, aux: ?*?*anyopaque, size: ?*i32) callconv(cc) Status {
    if (aux) |o| o.* = null;
    if (size) |o| o.* = 0;
    return T.NotImplemented;
}

pub fn GdipBitmapCreateApplyEffect(_: ?[*]P, _: i32, _: P, _: ?*anyopaque, _: ?*anyopaque, out: PP, _: i32, aux: ?*?*anyopaque, size: ?*i32) callconv(cc) Status {
    if (aux) |o| o.* = null;
    if (size) |o| o.* = 0;
    return none(out);
}

pub fn GdipDrawImageFX(_: P, _: P, _: ?*RectF, _: P, _: P, _: P, _: i32) callconv(cc) Status {
    return T.NotImplemented;
}

// IMAGE ITEMS

pub fn GdipFindFirstImageItem(_: P, _: ?*anyopaque) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipFindNextImageItem(_: P, _: ?*anyopaque) callconv(cc) Status {
    return T.NotImplemented;
}

pub fn GdipGetImageItemData(_: P, _: ?*anyopaque) callconv(cc) Status {
    return T.NotImplemented;
}
