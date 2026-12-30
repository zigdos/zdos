// Graphics for Zig programs: the 256-color picture, key events, the
// mouse and its cursor (group gfx).
const zdos = @import("zdos.zig");

const Error = zdos.Error;
pub const KeyEvent = @import("abi").KeyEvent;
pub const Mouse = @import("abi").Mouse;
pub const MouseButton = @import("abi").MouseButton;

fn api() *const zdos.Api {
    return zdos.table();
}

pub fn begin(width: u32, height: u32) Error!void {
    return zdos.check(api().gfx.begin(width, height));
}

// Shown 4:3, as a DOS screen did (320 x 200 has tall pixels), for DOS ports.
// UEFI only; on BIOS the monitor gives the shape.
pub fn beginDosAspect(width: u32, height: u32) Error!void {
    return zdos.check(api().gfx.begin_dos_aspect(width, height));
}

pub fn palette(first: u8, colors: []const [3]u8) void {
    api().gfx.palette(first, @intCast(colors.len), @ptrCast(colors.ptr));
}

pub fn draw(pixels: []const u8) void {
    api().gfx.draw(pixels.ptr);
}

pub fn end() void {
    api().gfx.end();
}

pub const ScreenInfo = @import("abi").ScreenInfo;

// A picture of the screen's size is shown 1:1, smaller ones
// scaled by a whole number.
pub const ScreenSize = @import("abi").ScreenSize;

// Smallest first, as many as fit in buf.
pub fn modes(buf: []ScreenSize) []ScreenSize {
    const n = api().gfx.modes(buf.ptr, buf.len);
    return buf[0..@min(n, buf.len)];
}

// One of modes, at once; NotSupported: no GPU driver that can
pub fn setMode(width: u32, height: u32) Error!void {
    return zdos.check(api().gfx.set_mode(width, height));
}

pub fn canSetMode() bool {
    return api().gfx.set_mode(0, 0);
}

pub fn screen() Error!ScreenInfo {
    var info: ScreenInfo = undefined;
    try zdos.check(api().gfx.screen(&info));
    return info;
}

// drawRgb takes width * height pixels 0x00RRGGBB.
pub fn beginRgb(width: u32, height: u32) Error!void {
    return zdos.check(api().gfx.begin_rgb(width, height));
}

pub fn drawRgb(pixels: []const u32) void {
    api().gfx.draw_rgb(pixels.ptr);
}

// Only rectangle x, y, w, h of the picture goes to the screen.
pub fn drawRgbRect(pixels: []const u32, x: u32, y: u32, w: u32, h: u32) void {
    api().gfx.draw_rgb_rect(pixels.ptr, x, y, w, h);
}

// TABS: each program in graphics has one; Alt+Tab / Win+Tab brings the
// next to the front, which alone is shown and gets input

// A game may pause while not.
pub fn visible() bool {
    return api().gfx.visible();
}

// Its program's name until set.
pub fn setTitle(title: []const u8) void {
    api().gfx.set_title(title.ptr, title.len);
}

// KEY EVENTS

// Since the last call, UTF-8 with the layout applied.
pub fn textInput(buf: []u8) []u8 {
    return buf[0..api().gfx.text_input(buf.ptr, buf.len)];
}

pub fn keyEvent() Error!?KeyEvent {
    var e: KeyEvent = undefined;
    if (api().gfx.key_event(&e)) return e;
    if (zdos.lastErrorCode() == .not_supported) return error.NotSupported;
    return null;
}

// WAITING FOR INPUT

pub const wait_forever = @import("abi").wait_forever;

// False: timed out. Unread input wakes it again.
pub fn waitInput(ms: u32) Error!bool {
    if (api().gfx.wait_input(ms)) return true;
    return switch (zdos.lastErrorCode()) {
        .none => false,
        else => zdos.lastError(),
    };
}

// MOUSE

pub fn mouse() Error!Mouse {
    var m: Mouse = undefined;
    if (api().gfx.mouse(&m)) return m;
    return zdos.lastError();
}

// THE POINTER: ' ' transparent, '#' black, '.' white (Windows': white
// outlined black), '+' gray; an arrow's point its top left.

// icons/cursorsm.gif: screens of 480 lines or fewer
pub const arrow_small = [_][]const u8{
    "#               ",
    "##              ",
    "#.#             ",
    "#..#            ",
    "#...#           ",
    "#....#          ",
    "#.....#         ",
    "#......#        ",
    "#.......#       ",
    "#........#      ",
    "#.....###       ",
    "#.#...#         ",
    "## #...#        ",
    "   #...#        ",
    "    #..#        ",
    "     ##         ",
};

// icons/cursor.gif: 0.75x and 1.0x
pub const arrow = [_][]const u8{
    "#                     ",
    "##                    ",
    "#.#                   ",
    "#..#                  ",
    "#...#                 ",
    "#....#                ",
    "#.....#               ",
    "#......#              ",
    "#.......#             ",
    "#........#            ",
    "#.........#           ",
    "#..........#          ",
    "#...........#         ",
    "#........###          ",
    "#.......#             ",
    "#..##...#             ",
    "#.# #....#            ",
    "##   #...#            ",
    "     #....#           ",
    "      #...#           ",
    "      #...#           ",
    "       ###            ",
};

// icons/cursorbig.gif: 1.25x to 2.0x, doubled at 3.0x
pub const arrow_big = [_][]const u8{
    "#                               ",
    "##                              ",
    "#.#                             ",
    "#..#                            ",
    "#...#                           ",
    "#....#                          ",
    "#.....#                         ",
    "#......#                        ",
    "#.......#                       ",
    "#........#                      ",
    "#.........#                     ",
    "#..........#                    ",
    "#...........#                   ",
    "#............#                  ",
    "#.............#                 ",
    "#..............#                ",
    "#...............#               ",
    "#................#              ",
    "#.................#             ",
    "#...........########            ",
    "#..........#                    ",
    "#..........#                    ",
    "#....#......#                   ",
    "#...# #.....#                   ",
    "#..#  #......#                  ",
    "#.#    #.....#                  ",
    "##     #......#                 ",
    "#       #.....#                 ",
    "        #......#                ",
    "         #...###                ",
    "         #.##                   ",
    "          #                     ",
};

// RESIZING: icons/resize.gif and resizeangle.gif (and their big ones),
// the point in the middle; up-down is left-right turned, the other
// diagonal this one mirrored (resizeAt)
pub const resize_horizontal = [_][]const u8{
    "                      ",
    "                      ",
    "                      ",
    "                      ",
    "                      ",
    "     #          #     ",
    "    #.#        #.#    ",
    "   #..#        #..#   ",
    "  #...#        #...#  ",
    " #....##########....# ",
    "#....................#",
    "#....................#",
    " #....##########....# ",
    "  #...#        #...#  ",
    "   #..#        #..#   ",
    "    #.#        #.#    ",
    "     #          #     ",
    "                      ",
    "                      ",
    "                      ",
    "                      ",
    "                      ",
};

pub const resize_horizontal_big = [_][]const u8{
    "                                ",
    "                                ",
    "                                ",
    "                                ",
    "                                ",
    "                                ",
    "                                ",
    "                                ",
    "       #                #       ",
    "      #.#              #.#      ",
    "     #..#              #..#     ",
    "    #...#              #...#    ",
    "   #....#              #....#   ",
    "  #.....################.....#  ",
    " #............................# ",
    "#..............................#",
    "#..............................#",
    " #............................# ",
    "  #.....################.....#  ",
    "   #....#              #....#   ",
    "    #...#              #...#    ",
    "     #..#              #..#     ",
    "      #.#              #.#      ",
    "       #                #       ",
    "                                ",
    "                                ",
    "                                ",
    "                                ",
    "                                ",
    "                                ",
    "                                ",
    "                                ",
};

// The top left and bottom right corners'
pub const resize_diagonal = [_][]const u8{
    "                      ",
    "                      ",
    "  #########           ",
    "  #........#          ",
    "  #.......#           ",
    "  #......#            ",
    "  #.....#             ",
    "  #......#            ",
    "  #...#...#           ",
    "  #..# #...#          ",
    "  #.#   #...#     #   ",
    "   #     #...#   #.#  ",
    "          #...# #..#  ",
    "           #...#...#  ",
    "            #......#  ",
    "             #.....#  ",
    "            #......#  ",
    "           #.......#  ",
    "          #........#  ",
    "           #########  ",
    "                      ",
    "                      ",
};

pub const resize_diagonal_big = [_][]const u8{
    "                                ",
    "                                ",
    "                                ",
    "                                ",
    "    ###########                 ",
    "    #..........#                ",
    "    #.........#                 ",
    "    #........#                  ",
    "    #.......#                   ",
    "    #........#                  ",
    "    #.........#                 ",
    "    #..........#                ",
    "    #...#.......#               ",
    "    #..# #.......#              ",
    "    #.#   #.......#             ",
    "     #     #.......#            ",
    "            #.......#     #     ",
    "             #.......#   #.#    ",
    "              #.......# #..#    ",
    "               #.......#...#    ",
    "                #..........#    ",
    "                 #.........#    ",
    "                  #........#    ",
    "                   #.......#    ",
    "                  #........#    ",
    "                 #.........#    ",
    "                #..........#    ",
    "                 ###########    ",
    "                                ",
    "                                ",
    "                                ",
    "                                ",
};

pub const PointerSize = enum { small, normal, big };

// THE HAND (links): icons/pointer.gif, and pointerbig.gif from 1.25x,
// its finger's tip the point
pub const hand = [_][]const u8{
    "                      ",
    "     ##               ",
    "    #..#              ",
    "    #..#              ",
    "    #..#              ",
    "    #..#              ",
    "    #..### ##         ",
    "    #..#..#..##       ",
    "    #..#..#..#.#      ",
    "    #..#..#..#..#     ",
    "### #..#..#..#..#     ",
    "#..##........#..#     ",
    "#...#...........#     ",
    " #..............#     ",
    "  #.............#     ",
    "  #.............#     ",
    "   #............#     ",
    "   #...........#      ",
    "    #..........#      ",
    "    #..........#      ",
    "     ##########       ",
    "                      ",
};

pub const hand_big = [_][]const u8{
    "                                ",
    "                                ",
    "       ###                      ",
    "      #...#                     ",
    "      #...#                     ",
    "      #...#                     ",
    "      #...#                     ",
    "      #...#                     ",
    "      #...#                     ",
    "      #...#### ###              ",
    "      #...#...#...##            ",
    "      #...#...#...#.#           ",
    "      #...#...#...#..#          ",
    "      #...#...#...#...#         ",
    "      #...#...#...#...#         ",
    "####  #...#...#...#...#         ",
    "#...# #...........#...#         ",
    "#....##...............#         ",
    "#.....#...............#         ",
    " #....................#         ",
    "  #...................#         ",
    "   #..................#         ",
    "   #..................#         ",
    "    #.................#         ",
    "    #.................#         ",
    "     #...............#          ",
    "      #..............#          ",
    "      #.............#           ",
    "       #............#           ",
    "        ############            ",
    "                                ",
    "                                ",
};

// THE I-BEAM (text), its middle the point
pub const ibeam = [_][]const u8{
    "### ###",
    "#..#..#",
    "###.###",
    "  #.#  ",
    "  #.#  ",
    "  #.#  ",
    "  #.#  ",
    "  #.#  ",
    "  #.#  ",
    "  #.#  ",
    "  #.#  ",
    "  #.#  ",
    "  #.#  ",
    "  #.#  ",
    "  #.#  ",
    "###.###",
    "#..#..#",
    "### ###",
};

pub const ibeam_big = [_][]const u8{
    "####  ####",
    "#...##...#",
    "####..####",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "   #..#   ",
    "####..####",
    "#...##...#",
    "####  ####",
};

// A client's own shape: its rows and the point in them
pub const Art = struct { rows: []const []const u8, x: i32, y: i32 };

pub fn handOf(size: PointerSize) Art {
    return if (size == .big) .{ .rows = &hand_big, .x = 8, .y = 2 } else .{ .rows = &hand, .x = 5, .y = 1 };
}

pub fn ibeamOf(size: PointerSize) Art {
    return if (size == .big) .{ .rows = &ibeam_big, .x = 4, .y = 13 } else .{ .rows = &ibeam, .x = 3, .y = 9 };
}

pub const PointerLook = struct { size: PointerSize, k: i32 };

// The pointer for a scale (dpi) and screen; k: each pixel's square
pub fn pointerSize(dpi: u32, screen_height: i32) PointerLook {
    if (dpi >= 288) return .{ .size = .big, .k = 2 };
    if (dpi >= 120) return .{ .size = .big, .k = 1 };
    if (screen_height <= 480) return .{ .size = .small, .k = 1 };
    return .{ .size = .normal, .k = 1 };
}

pub fn arrowOf(size: PointerSize) []const []const u8 {
    return switch (size) {
        .small => &arrow_small,
        .normal => &arrow,
        .big => &arrow_big,
    };
}

pub const ResizeShape = enum { horizontal, vertical, diagonal, antidiagonal };

// A resizing shape's side (its point the middle); a small arrow's
// screen has the normal ones
pub fn resizeSide(size: PointerSize) usize {
    return if (size == .big) 32 else 22;
}

// The shape's character at (x, y)
pub fn resizeAt(size: PointerSize, shape: ResizeShape, x: usize, y: usize) u8 {
    const h: []const []const u8 = if (size == .big) &resize_horizontal_big else &resize_horizontal;
    const d: []const []const u8 = if (size == .big) &resize_diagonal_big else &resize_diagonal;
    const n = resizeSide(size);
    return switch (shape) {
        .horizontal => h[y][x],
        .vertical => h[x][y],
        .diagonal => d[y][x],
        .antidiagonal => d[y][n - 1 - x],
    };
}

pub fn drawArrow(picture: []u8, width: usize, x: i32, y: i32, black: u8, gray: u8, white: u8) void {
    drawCursor(&arrow, picture, width, x, y, black, gray, white);
}

pub fn drawSmallArrow(picture: []u8, width: usize, x: i32, y: i32, black: u8, gray: u8, white: u8) void {
    drawCursor(&arrow_small, picture, width, x, y, black, gray, white);
}

fn drawCursor(shape: anytype, picture: []u8, width: usize, x: i32, y: i32, black: u8, gray: u8, white: u8) void {
    const height = picture.len / width;
    for (shape, 0..) |row, dy| {
        const py = y + @as(i32, @intCast(dy));
        if (py < 0 or py >= height) continue;
        for (row, 0..) |c, dx| {
            const px = x + @as(i32, @intCast(dx));
            if (px < 0 or px >= width or c == ' ') continue;
            picture[@as(usize, @intCast(py)) * width + @as(usize, @intCast(px))] = switch (c) {
                '#' => black,
                '+' => gray,
                else => white,
            };
        }
    }
}
