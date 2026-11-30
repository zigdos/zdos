// OLD METAFILES (GDI32's, Windows 3's format): none made, none read,
// as where Windows can't make one
const w = @import("zdos").win32;
const cc = w.cc;
const HDC = w.HDC;
const BOOL = w.BOOL;

pub fn CreateMetaFileA(_: ?[*:0]const u8) callconv(cc) HDC {
    return 0;
}

pub fn CloseMetaFile(_: HDC) callconv(cc) w.HGDIOBJ {
    return 0;
}

pub fn DeleteMetaFile(_: w.HGDIOBJ) callconv(cc) BOOL {
    return 0;
}

pub fn EnumMetaFile(_: HDC, _: w.HGDIOBJ, _: ?*const anyopaque, _: isize) callconv(cc) BOOL {
    return 0;
}

pub fn GetMetaFileBitsEx(_: w.HGDIOBJ, _: u32, _: ?*anyopaque) callconv(cc) u32 {
    return 0;
}

pub fn SetMetaFileBitsEx(_: u32, _: ?*const anyopaque) callconv(cc) w.HGDIOBJ {
    return 0;
}

pub fn CopyMetaFileA(_: w.HGDIOBJ, _: ?[*:0]const u8) callconv(cc) w.HGDIOBJ {
    return 0;
}

pub fn CopyMetaFileW(_: w.HGDIOBJ, _: ?[*:0]const u16) callconv(cc) w.HGDIOBJ {
    return 0;
}

pub fn CreateMetaFileW(_: ?[*:0]const u16) callconv(cc) HDC {
    return 0;
}

pub fn PlayMetaFile(_: HDC, _: w.HGDIOBJ) callconv(cc) BOOL {
    return 0;
}

pub fn PlayMetaFileRecord(_: HDC, _: ?*anyopaque, _: ?*const anyopaque, _: w.UINT) callconv(cc) BOOL {
    return 0;
}

// An old metafile from a file: none read (as an unreadable file)
pub fn GetMetaFileW(_: ?[*:0]const u16) callconv(cc) w.HGDIOBJ {
    return 0;
}

pub fn GetMetaFileA(_: ?[*:0]const u8) callconv(cc) w.HGDIOBJ {
    return 0;
}
