// HOST TESTS (zig build test): the libraries' pure parts through
// their export tables, as programs call them
const std = @import("std");

test {
    _ = @import("shlwapi/tests.zig");
    _ = @import("user/tests.zig");
    _ = @import("kernel/tests.zig");
    _ = @import("oleaut/tests.zig");
    _ = @import("ole/tests.zig");
    _ = @import("wininet/tests.zig");
    _ = @import("ws2/tests.zig");
    _ = @import("advapi/tests.zig");
    _ = @import("gdi/tests.zig");
    _ = @import("gdiplus/tests.zig");
    _ = @import("shell/tests.zig");
    _ = @import("d3d/tests.zig");
    _ = @import("d3dxof/tests.zig");
    _ = @import("xinput.zig");
    _ = @import("dinput/pads.zig");
}
