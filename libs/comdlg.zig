// COMDLG.ZDL: Win32's common dialogs (comdlg32's) on SHELL and USER.
// One copy per program.
const zdos = @import("zdos");
const abi = @import("abi");
const w = zdos.win32;
const Api = zdos.comdlg_api.Api;
const font = @import("comdlg/font.zig");
const color = @import("comdlg/color.zig");
const files = @import("comdlg/files.zig");
const find = @import("comdlg/find.zig");

comptime {
    _ = zdos;
    w.checkExports(Api, @embedFile("comdlg/exports.def"));
}

pub const zdos_file_version = [4]u8{ 0, 1, 0, 0 };

const cc = w.cc;

pub const zdos_library: Api = blk: {
    var t: Api = undefined;
    t.slots = abi.slotsOf(Api);
    for (@typeInfo(Api).@"struct".fields[1..]) |f| @field(t, f.name) = &@field(@This(), f.name);
    break :blk t;
};

// Not here yet (print dialogs ...): cancelled at once, as when the
// user closes the dialog
fn cancelled(_: ?*anyopaque) callconv(cc) w.BOOL {
    return 0;
}

const GetOpenFileNameW = files.GetOpenFileNameW;
const GetOpenFileNameA = files.GetOpenFileNameA;
const GetSaveFileNameW = files.GetSaveFileNameW;
const GetSaveFileNameA = files.GetSaveFileNameA;
const ChooseFontW = font.ChooseFontW;
const ChooseColorW = color.ChooseColorW;
const ChooseColorA = cancelled;
const ChooseFontA = cancelled;
const PrintDlgW = cancelled;
const PrintDlgA = cancelled;
const PageSetupDlgW = cancelled;
const FindTextW = find.FindTextW;
const FindTextA = find.FindTextA;
const ReplaceTextW = find.ReplaceTextW;
const ReplaceTextA = find.ReplaceTextA;
const GetFileTitleW = find.GetFileTitleW;
const GetFileTitleA = find.GetFileTitleA;

// PrintDlgEx: S_OK with the action cancelled
const PRINTDLGEXW = extern struct {
    lStructSize: u32,
    hwndOwner: w.HWND,
    hDevMode: w.HANDLE,
    hDevNames: w.HANDLE,
    hDC: w.HANDLE,
    Flags: u32,
    Flags2: u32,
    ExclusionFlags: u32,
    nPageRanges: u32,
    nMaxPageRanges: u32,
    lpPageRanges: ?*anyopaque,
    nMinPage: u32,
    nMaxPage: u32,
    nCopies: u32,
    hInstance: w.HANDLE,
    lpPrintTemplateName: ?*const anyopaque,
    lpCallback: ?*anyopaque,
    nPropertyPages: u32,
    lphPropertyPages: ?*anyopaque,
    nStartPage: u32,
    dwResultAction: u32,
};

fn PrintDlgExW(p: ?*anyopaque) callconv(cc) i32 {
    // E_INVALIDARG:
    const d: *PRINTDLGEXW = @ptrCast(@alignCast(p orelse return @bitCast(@as(u32, 0x80070057))));
    d.hDC = 0;
    d.dwResultAction = 0; // PD_RESULT_CANCEL
    return 0;
}

fn CommDlgExtendedError() callconv(cc) u32 {
    return files.last_error;
}

// exported, except in zig build test (where every library's would
// clash):
comptime {
    if (!@import("builtin").is_test) @export(zdos.named(Api, zdos_library), .{ .name = "zdos_library" });
}
