// The FreeType public types and constants, laid out as its C headers
pub const Pos = c_long;
pub const Fixed = c_long;
pub const Err = c_int;

pub const Vector = extern struct { x: Pos = 0, y: Pos = 0 };
pub const BBox = extern struct { xMin: Pos = 0, yMin: Pos = 0, xMax: Pos = 0, yMax: Pos = 0 };
pub const Matrix = extern struct { xx: Fixed, xy: Fixed, yx: Fixed, yy: Fixed };
pub const identity: Matrix = .{ .xx = 0x10000, .xy = 0, .yx = 0, .yy = 0x10000 };

pub const Finalizer = *const fn (?*anyopaque) callconv(.c) void;
pub const Generic = extern struct { data: ?*anyopaque = null, finalizer: ?Finalizer = null };

pub const ListNode = extern struct { prev: ?*ListNode, next: ?*ListNode, data: ?*anyopaque };
pub const List = extern struct { head: ?*ListNode = null, tail: ?*ListNode = null };

pub const Bitmap = extern struct {
    rows: c_uint = 0,
    width: c_uint = 0,
    pitch: c_int = 0,
    buffer: ?[*]u8 = null,
    num_grays: c_ushort = 0,
    pixel_mode: u8 = 0,
    palette_mode: u8 = 0,
    palette: ?*anyopaque = null,
};

pub const Outline = extern struct {
    n_contours: c_ushort = 0,
    n_points: c_ushort = 0,
    points: ?[*]Vector = null,
    tags: ?[*]u8 = null,
    contours: ?[*]c_ushort = null,
    flags: c_int = 0,
};

pub const AllocFn = *const fn (*Memory, c_long) callconv(.c) ?*anyopaque;
pub const FreeFn = *const fn (*Memory, ?*anyopaque) callconv(.c) void;
pub const ReallocFn = *const fn (*Memory, c_long, c_long, ?*anyopaque) callconv(.c) ?*anyopaque;
pub const Memory = extern struct { user: ?*anyopaque, alloc: AllocFn, free: FreeFn, realloc: ReallocFn };

pub const StreamDesc = extern union { value: c_long, pointer: ?*anyopaque };
pub const ReadFn = *const fn (*Stream, c_ulong, ?[*]u8, c_ulong) callconv(.c) c_ulong;
pub const CloseFn = *const fn (*Stream) callconv(.c) void;
pub const Stream = extern struct {
    base: ?[*]u8 = null,
    size: c_ulong = 0,
    pos: c_ulong = 0,
    descriptor: StreamDesc = .{ .value = 0 },
    pathname: StreamDesc = .{ .value = 0 },
    read: ?ReadFn = null,
    close: ?CloseFn = null,
    memory: ?*Memory = null,
    cursor: ?[*]u8 = null,
    limit: ?[*]u8 = null,
};

pub const Parameter = extern struct { tag: c_ulong, data: ?*anyopaque };
pub const OpenArgs = extern struct {
    flags: c_uint,
    memory_base: ?[*]const u8,
    memory_size: c_long,
    pathname: ?[*:0]const u8,
    stream: ?*Stream,
    driver: ?*anyopaque,
    num_params: c_int,
    params: ?[*]Parameter,
};

pub const SizeMetrics = extern struct {
    x_ppem: c_ushort = 0,
    y_ppem: c_ushort = 0,
    x_scale: Fixed = 0,
    y_scale: Fixed = 0,
    ascender: Pos = 0,
    descender: Pos = 0,
    height: Pos = 0,
    max_advance: Pos = 0,
};

pub const SizeRec = extern struct {
    face: *FaceRec,
    generic: Generic = .{},
    metrics: SizeMetrics = .{},
    internal: ?*anyopaque = null,
};

pub const SizeRequest = extern struct {
    type: c_uint,
    width: c_long,
    height: c_long,
    horiResolution: c_uint,
    vertResolution: c_uint,
};

pub const CharMapRec = extern struct {
    face: *FaceRec,
    encoding: c_uint,
    platform_id: c_ushort,
    encoding_id: c_ushort,
};

pub const GlyphMetrics = extern struct {
    width: Pos = 0,
    height: Pos = 0,
    horiBearingX: Pos = 0,
    horiBearingY: Pos = 0,
    horiAdvance: Pos = 0,
    vertBearingX: Pos = 0,
    vertBearingY: Pos = 0,
    vertAdvance: Pos = 0,
};

pub const BitmapSize = extern struct { height: c_short, width: c_short, size: Pos, x_ppem: Pos, y_ppem: Pos };

pub const GlyphSlotRec = extern struct {
    library: *anyopaque,
    face: *FaceRec,
    next: ?*GlyphSlotRec = null,
    glyph_index: c_uint = 0,
    generic: Generic = .{},
    metrics: GlyphMetrics = .{},
    linearHoriAdvance: Fixed = 0,
    linearVertAdvance: Fixed = 0,
    advance: Vector = .{},
    format: c_uint = 0,
    bitmap: Bitmap = .{},
    bitmap_left: c_int = 0,
    bitmap_top: c_int = 0,
    outline: Outline = .{},
    num_subglyphs: c_uint = 0,
    subglyphs: ?*anyopaque = null,
    control_data: ?*anyopaque = null,
    control_len: c_long = 0,
    lsb_delta: Pos = 0,
    rsb_delta: Pos = 0,
    other: ?*anyopaque = null,
    internal: ?*anyopaque = null,
};

pub const FaceRec = extern struct {
    num_faces: c_long = 0,
    face_index: c_long = 0,
    face_flags: c_long = 0,
    style_flags: c_long = 0,
    num_glyphs: c_long = 0,
    family_name: ?[*:0]const u8 = null,
    style_name: ?[*:0]const u8 = null,
    num_fixed_sizes: c_int = 0,
    available_sizes: ?[*]BitmapSize = null,
    num_charmaps: c_int = 0,
    charmaps: ?[*]*CharMapRec = null,
    generic: Generic = .{},
    bbox: BBox = .{},
    units_per_EM: c_ushort = 0,
    ascender: c_short = 0,
    descender: c_short = 0,
    height: c_short = 0,
    max_advance_width: c_short = 0,
    max_advance_height: c_short = 0,
    underline_position: c_short = 0,
    underline_thickness: c_short = 0,
    glyph: ?*GlyphSlotRec = null,
    size: ?*SizeRec = null,
    charmap: ?*CharMapRec = null,
    driver: ?*anyopaque = null,
    memory: ?*Memory = null,
    stream: ?*Stream = null,
    sizes_list: List = .{},
    autohint: Generic = .{},
    extensions: ?*anyopaque = null,
    internal: ?*anyopaque = null,
};

pub const GlyphClass = extern struct {
    glyph_size: c_long,
    glyph_format: c_uint,
    glyph_init: ?*const anyopaque = null,
    glyph_done: ?*const anyopaque = null,
    glyph_copy: ?*const anyopaque = null,
    glyph_transform: ?*const anyopaque = null,
    glyph_bbox: ?*const anyopaque = null,
    glyph_prepare: ?*const anyopaque = null,
};

pub const GlyphRec = extern struct {
    library: *anyopaque,
    clazz: ?*const GlyphClass,
    format: c_uint,
    advance: Vector,
};
pub const BitmapGlyphRec = extern struct { root: GlyphRec, left: c_int, top: c_int, bitmap: Bitmap };
pub const OutlineGlyphRec = extern struct { root: GlyphRec, outline: Outline };

pub const MoveFn = *const fn (*const Vector, ?*anyopaque) callconv(.c) c_int;
pub const ConicFn = *const fn (*const Vector, *const Vector, ?*anyopaque) callconv(.c) c_int;
pub const CubicFn = *const fn (*const Vector, *const Vector, *const Vector, ?*anyopaque) callconv(.c) c_int;
pub const OutlineFuncs = extern struct {
    move_to: ?MoveFn,
    line_to: ?MoveFn,
    conic_to: ?ConicFn,
    cubic_to: ?CubicFn,
    shift: c_int,
    delta: Pos,
};

pub const Span = extern struct { x: c_short, len: c_ushort, coverage: u8 };
pub const SpanFn = *const fn (c_int, c_int, [*]const Span, ?*anyopaque) callconv(.c) void;
pub const RasterParams = extern struct {
    target: ?*const Bitmap,
    source: ?*const anyopaque,
    flags: c_int,
    gray_spans: ?SpanFn,
    black_spans: ?SpanFn,
    bit_test: ?*const anyopaque,
    bit_set: ?*const anyopaque,
    user: ?*anyopaque,
    clip_box: BBox,
};

pub const SfntName = extern struct {
    platform_id: c_ushort,
    encoding_id: c_ushort,
    language_id: c_ushort,
    name_id: c_ushort,
    string: ?[*]const u8,
    string_len: c_uint,
};

pub const VarAxis = extern struct {
    name: ?[*:0]const u8,
    minimum: Fixed,
    def: Fixed,
    maximum: Fixed,
    tag: c_ulong,
    strid: c_uint,
};
pub const VarNamedStyle = extern struct { coords: [*]Fixed, strid: c_uint, psid: c_uint };
pub const MMVar = extern struct {
    num_axis: c_uint,
    num_designs: c_uint,
    num_namedstyles: c_uint,
    axis: [*]VarAxis,
    namedstyle: [*]VarNamedStyle,
};

pub const PaletteData = extern struct {
    num_palettes: c_ushort,
    palette_name_ids: ?[*]const c_ushort,
    palette_flags: ?[*]const c_ushort,
    num_palette_entries: c_ushort,
    palette_entry_name_ids: ?[*]const c_ushort,
};

// TRUETYPE TABLES (tttables.h)

pub const TTHeader = extern struct {
    Table_Version: Fixed = 0,
    Font_Revision: Fixed = 0,
    CheckSum_Adjust: c_long = 0,
    Magic_Number: c_long = 0,
    Flags: c_ushort = 0,
    Units_Per_EM: c_ushort = 0,
    Created: [2]c_ulong = .{ 0, 0 },
    Modified: [2]c_ulong = .{ 0, 0 },
    xMin: c_short = 0,
    yMin: c_short = 0,
    xMax: c_short = 0,
    yMax: c_short = 0,
    Mac_Style: c_ushort = 0,
    Lowest_Rec_PPEM: c_ushort = 0,
    Font_Direction: c_short = 0,
    Index_To_Loc_Format: c_short = 0,
    Glyph_Data_Format: c_short = 0,
};

pub const TTHoriHeader = extern struct {
    Version: Fixed = 0,
    Ascender: c_short = 0,
    Descender: c_short = 0,
    Line_Gap: c_short = 0,
    advance_Width_Max: c_ushort = 0,
    min_Left_Side_Bearing: c_short = 0,
    min_Right_Side_Bearing: c_short = 0,
    xMax_Extent: c_short = 0,
    caret_Slope_Rise: c_short = 0,
    caret_Slope_Run: c_short = 0,
    caret_Offset: c_short = 0,
    Reserved: [4]c_short = .{ 0, 0, 0, 0 },
    metric_Data_Format: c_short = 0,
    number_Of_HMetrics: c_ushort = 0,
    long_metrics: ?*anyopaque = null,
    short_metrics: ?*anyopaque = null,
};

pub const TTOS2 = extern struct {
    version: c_ushort = 0xFFFF,
    xAvgCharWidth: c_short = 0,
    usWeightClass: c_ushort = 0,
    usWidthClass: c_ushort = 0,
    fsType: c_ushort = 0,
    ySubscriptXSize: c_short = 0,
    ySubscriptYSize: c_short = 0,
    ySubscriptXOffset: c_short = 0,
    ySubscriptYOffset: c_short = 0,
    ySuperscriptXSize: c_short = 0,
    ySuperscriptYSize: c_short = 0,
    ySuperscriptXOffset: c_short = 0,
    ySuperscriptYOffset: c_short = 0,
    yStrikeoutSize: c_short = 0,
    yStrikeoutPosition: c_short = 0,
    sFamilyClass: c_short = 0,
    panose: [10]u8 = .{0} ** 10,
    ulUnicodeRange1: c_ulong = 0,
    ulUnicodeRange2: c_ulong = 0,
    ulUnicodeRange3: c_ulong = 0,
    ulUnicodeRange4: c_ulong = 0,
    achVendID: [4]u8 = .{0} ** 4,
    fsSelection: c_ushort = 0,
    usFirstCharIndex: c_ushort = 0,
    usLastCharIndex: c_ushort = 0,
    sTypoAscender: c_short = 0,
    sTypoDescender: c_short = 0,
    sTypoLineGap: c_short = 0,
    usWinAscent: c_ushort = 0,
    usWinDescent: c_ushort = 0,
    ulCodePageRange1: c_ulong = 0,
    ulCodePageRange2: c_ulong = 0,
    sxHeight: c_short = 0,
    sCapHeight: c_short = 0,
    usDefaultChar: c_ushort = 0,
    usBreakChar: c_ushort = 0,
    usMaxContext: c_ushort = 0,
    usLowerOpticalPointSize: c_ushort = 0,
    usUpperOpticalPointSize: c_ushort = 0,
};

pub const TTPostscript = extern struct {
    FormatType: Fixed = 0,
    italicAngle: Fixed = 0,
    underlinePosition: c_short = 0,
    underlineThickness: c_short = 0,
    isFixedPitch: c_ulong = 0,
    minMemType42: c_ulong = 0,
    maxMemType42: c_ulong = 0,
    minMemType1: c_ulong = 0,
    maxMemType1: c_ulong = 0,
};

pub const TTMaxProfile = extern struct {
    version: Fixed = 0,
    numGlyphs: c_ushort = 0,
    maxPoints: c_ushort = 0,
    maxContours: c_ushort = 0,
    maxCompositePoints: c_ushort = 0,
    maxCompositeContours: c_ushort = 0,
    maxZones: c_ushort = 0,
    maxTwilightPoints: c_ushort = 0,
    maxStorage: c_ushort = 0,
    maxFunctionDefs: c_ushort = 0,
    maxInstructionDefs: c_ushort = 0,
    maxStackElements: c_ushort = 0,
    maxSizeOfInstructions: c_ushort = 0,
    maxComponentElements: c_ushort = 0,
    maxComponentDepth: c_ushort = 0,
};

// CACHE (ftcache.h)

pub const FaceId = ?*anyopaque;
pub const Requester = *const fn (FaceId, *anyopaque, ?*anyopaque, *?*FaceRec) callconv(.c) Err;
pub const Scaler = extern struct { face_id: FaceId, width: c_uint, height: c_uint, pixel: c_int, x_res: c_uint, y_res: c_uint };
pub const ImageType = extern struct { face_id: FaceId, width: c_uint, height: c_uint, flags: i32 };
pub const SBitRec = extern struct {
    width: u8 = 0,
    height: u8 = 0,
    left: i8 = 0,
    top: i8 = 0,
    format: u8 = 0,
    max_grays: u8 = 0,
    pitch: c_short = 0,
    xadvance: i8 = 0,
    yadvance: i8 = 0,
    buffer: ?[*]u8 = null,
};

// ERRORS (fterrdef.h)

pub const ok: Err = 0;
pub const err_cannot_open = 0x01;
pub const err_unknown_format = 0x02;
pub const err_invalid_format = 0x03;
pub const err_invalid_argument = 0x06;
pub const err_unimplemented = 0x07;
pub const err_invalid_table = 0x08;
pub const err_missing_module = 0x0B;
pub const err_missing_property = 0x0C;
pub const err_invalid_glyph_index = 0x10;
pub const err_invalid_glyph_format = 0x12;
pub const err_cannot_render = 0x13;
pub const err_invalid_outline = 0x14;
pub const err_invalid_composite = 0x15;
pub const err_invalid_pixel_size = 0x17;
pub const err_invalid_handle = 0x20;
pub const err_invalid_library = 0x21;
pub const err_invalid_face = 0x23;
pub const err_invalid_size = 0x24;
pub const err_invalid_slot = 0x25;
pub const err_invalid_charmap = 0x26;
pub const err_invalid_cache = 0x27;
pub const err_invalid_stream = 0x28;
pub const err_out_of_memory = 0x40;
pub const err_cannot_open_stream = 0x51;
pub const err_invalid_stream_read = 0x54;
pub const err_table_missing = 0x8E;
pub const err_missing_bitmap = 0x9D;
pub const err_missing_svg_hooks = 0x9E;
pub const err_bad_argument = 0x84;

// CONSTANTS

pub fn tag(comptime s: *const [4]u8) u32 {
    return @as(u32, s[0]) << 24 | @as(u32, s[1]) << 16 | @as(u32, s[2]) << 8 | s[3];
}

pub const load_no_scale: i32 = 1 << 0;
pub const load_no_hinting: i32 = 1 << 1;
pub const load_render: i32 = 1 << 2;
pub const load_no_bitmap: i32 = 1 << 3;
pub const load_vertical_layout: i32 = 1 << 4;
pub const load_no_recurse: i32 = 1 << 10;
pub const load_ignore_transform: i32 = 1 << 11;
pub const load_monochrome: i32 = 1 << 12;
pub const load_linear_design: i32 = 1 << 13;
pub const load_sbits_only: i32 = 1 << 14;
pub const load_color: i32 = 1 << 20;
pub const load_bitmap_metrics_only: i32 = 1 << 22;
pub const load_svg_only: i32 = 1 << 23;
pub const load_no_svg: i32 = 1 << 24;

pub fn targetMode(flags: i32) c_uint {
    return @intCast((flags >> 16) & 15);
}

pub const render_normal: c_uint = 0;
pub const render_light: c_uint = 1;
pub const render_mono: c_uint = 2;
pub const render_lcd: c_uint = 3;
pub const render_lcd_v: c_uint = 4;
pub const render_sdf: c_uint = 5;

pub const pixel_mono: u8 = 1;
pub const pixel_gray: u8 = 2;
pub const pixel_gray2: u8 = 3;
pub const pixel_gray4: u8 = 4;
pub const pixel_lcd: u8 = 5;
pub const pixel_lcd_v: u8 = 6;
pub const pixel_bgra: u8 = 7;

pub const format_none: c_uint = 0;
pub const format_bitmap: c_uint = tag("bits");
pub const format_outline: c_uint = tag("outl");
pub const format_svg: c_uint = tag("SVG ");
pub const format_composite: c_uint = tag("comp");

pub const enc_none: c_uint = 0;
pub const enc_unicode: c_uint = tag("unic");
pub const enc_symbol: c_uint = tag("symb");
pub const enc_sjis: c_uint = tag("sjis");
pub const enc_prc: c_uint = tag("gb  ");
pub const enc_big5: c_uint = tag("big5");
pub const enc_wansung: c_uint = tag("wans");
pub const enc_johab: c_uint = tag("joha");
pub const enc_apple_roman: c_uint = tag("armn");
pub const enc_adobe_standard: c_uint = tag("ADOB");
pub const enc_adobe_expert: c_uint = tag("ADBE");
pub const enc_adobe_custom: c_uint = tag("ADBC");

pub const face_scalable: c_long = 1 << 0;
pub const face_fixed_sizes: c_long = 1 << 1;
pub const face_fixed_width: c_long = 1 << 2;
pub const face_sfnt: c_long = 1 << 3;
pub const face_horizontal: c_long = 1 << 4;
pub const face_vertical: c_long = 1 << 5;
pub const face_kerning: c_long = 1 << 6;
pub const face_multiple_masters: c_long = 1 << 8;
pub const face_glyph_names: c_long = 1 << 9;
pub const face_external_stream: c_long = 1 << 10;
pub const face_hinter: c_long = 1 << 11;
pub const face_color: c_long = 1 << 14;
pub const face_variation: c_long = 1 << 15;
pub const face_svg: c_long = 1 << 16;
pub const face_sbix: c_long = 1 << 17;
pub const face_sbix_overlay: c_long = 1 << 18;
pub const style_italic: c_long = 1 << 0;
pub const style_bold: c_long = 1 << 1;

pub const outline_owner: c_int = 0x1;
pub const outline_even_odd: c_int = 0x2;
pub const outline_reverse_fill: c_int = 0x4;
pub const outline_overlap: c_int = 0x40;
pub const outline_high_precision: c_int = 0x100;

pub const tag_on: u8 = 1;
pub const tag_cubic: u8 = 2;

pub const open_memory: c_uint = 0x1;
pub const open_stream: c_uint = 0x2;
pub const open_pathname: c_uint = 0x4;

pub const size_nominal: c_uint = 0;
pub const size_real_dim: c_uint = 1;
pub const size_bbox: c_uint = 2;
pub const size_cell: c_uint = 3;
pub const size_scales: c_uint = 4;

pub const orientation_truetype: c_uint = 0;
pub const orientation_postscript: c_uint = 1;
pub const orientation_none: c_uint = 2;

pub const raster_aa: c_int = 0x1;
pub const raster_direct: c_int = 0x2;
pub const raster_clip: c_int = 0x4;

pub const kerning_default: c_uint = 0;
pub const kerning_unfitted: c_uint = 1;
pub const kerning_unscaled: c_uint = 2;

// OT-SVG (otsvg.h): the renderer hooks and the document of a glyph
pub const SvgHooks = extern struct {
    init_svg: ?*const fn (state: *?*anyopaque) callconv(.c) Err = null,
    free_svg: ?*const fn (state: *?*anyopaque) callconv(.c) void = null,
    render_svg: ?*const fn (slot: *GlyphSlotRec, state: *?*anyopaque) callconv(.c) Err = null,
    preset_slot: ?*const fn (slot: *GlyphSlotRec, cache: u8, state: *?*anyopaque) callconv(.c) Err = null,
};

pub const SvgDocument = extern struct {
    svg_document: ?[*]const u8 = null,
    svg_document_length: c_ulong = 0,
    metrics: SizeMetrics = .{},
    units_per_EM: c_ushort = 0,
    start_glyph_id: c_ushort = 0,
    end_glyph_id: c_ushort = 0,
    transform: Matrix = identity,
    delta: Vector = .{},
};
