// The types of FREETYPE.ZDL (libs/freetype/types.zig) against the
// FreeType C headers (sdk/include/freetype2): sizes, field offsets, and
// constants, checked at compile time for each CPU (freetype-tests.py)
const t = @import("types");
const c = @cImport({
    @cInclude("ft2build.h");
    @cInclude("freetype/freetype.h");
    @cInclude("freetype/ftglyph.h");
    @cInclude("freetype/ftrender.h");
    @cInclude("freetype/ftmm.h");
    @cInclude("freetype/ftsnames.h");
    @cInclude("freetype/ftcolor.h");
    @cInclude("freetype/ftcache.h");
    @cInclude("freetype/tttables.h");
    @cInclude("freetype/ftoutln.h");
});

fn same(comptime Z: type, comptime C: type) void {
    if (@sizeOf(Z) != @sizeOf(C)) @compileError("size of " ++ @typeName(Z));
    for (@typeInfo(Z).@"struct".fields) |f| {
        if (@offsetOf(Z, f.name) != @offsetOf(C, f.name)) @compileError(@typeName(Z) ++ "." ++ f.name);
    }
}

comptime {
    same(t.Vector, c.FT_Vector);
    same(t.BBox, c.FT_BBox);
    same(t.Matrix, c.FT_Matrix);
    same(t.Generic, c.FT_Generic);
    same(t.ListNode, c.FT_ListNodeRec);
    same(t.List, c.FT_ListRec);
    same(t.Bitmap, c.FT_Bitmap);
    same(t.Outline, c.FT_Outline);
    same(t.Memory, c.struct_FT_MemoryRec_);
    same(t.Stream, c.FT_StreamRec);
    same(t.Parameter, c.FT_Parameter);
    same(t.OpenArgs, c.FT_Open_Args);
    same(t.SizeMetrics, c.FT_Size_Metrics);
    same(t.SizeRec, c.FT_SizeRec);
    same(t.SizeRequest, c.FT_Size_RequestRec);
    same(t.CharMapRec, c.FT_CharMapRec);
    same(t.GlyphMetrics, c.FT_Glyph_Metrics);
    same(t.BitmapSize, c.FT_Bitmap_Size);
    same(t.GlyphSlotRec, c.FT_GlyphSlotRec);
    same(t.FaceRec, c.FT_FaceRec);
    same(t.GlyphClass, c.FT_Glyph_Class);
    same(t.GlyphRec, c.FT_GlyphRec);
    same(t.BitmapGlyphRec, c.FT_BitmapGlyphRec);
    same(t.OutlineGlyphRec, c.FT_OutlineGlyphRec);
    same(t.OutlineFuncs, c.FT_Outline_Funcs);
    same(t.Span, c.FT_Span);
    same(t.RasterParams, c.FT_Raster_Params);
    same(t.SfntName, c.FT_SfntName);
    same(t.VarAxis, c.FT_Var_Axis);
    same(t.VarNamedStyle, c.FT_Var_Named_Style);
    same(t.MMVar, c.FT_MM_Var);
    same(t.PaletteData, c.FT_Palette_Data);
    same(t.TTHeader, c.TT_Header);
    same(t.TTHoriHeader, c.TT_HoriHeader);
    same(t.TTOS2, c.TT_OS2);
    same(t.TTPostscript, c.TT_Postscript);
    same(t.TTMaxProfile, c.TT_MaxProfile);
    same(t.Scaler, c.FTC_ScalerRec);
    same(t.ImageType, c.FTC_ImageTypeRec);
    same(t.SBitRec, c.FTC_SBitRec);

    const pairs = .{
        .{ t.load_no_scale, c.FT_LOAD_NO_SCALE },                    .{ t.load_no_hinting, c.FT_LOAD_NO_HINTING },
        .{ t.load_render, c.FT_LOAD_RENDER },                        .{ t.load_vertical_layout, c.FT_LOAD_VERTICAL_LAYOUT },
        .{ t.load_ignore_transform, c.FT_LOAD_IGNORE_TRANSFORM },    .{ t.load_monochrome, c.FT_LOAD_MONOCHROME },
        .{ t.load_linear_design, c.FT_LOAD_LINEAR_DESIGN },          .{ t.load_sbits_only, c.FT_LOAD_SBITS_ONLY },
        .{ t.render_lcd_v, c.FT_RENDER_MODE_LCD_V },                 .{ t.pixel_bgra, c.FT_PIXEL_MODE_BGRA },
        .{ t.format_outline, c.FT_GLYPH_FORMAT_OUTLINE },            .{ t.format_bitmap, c.FT_GLYPH_FORMAT_BITMAP },
        .{ t.enc_unicode, c.FT_ENCODING_UNICODE },                   .{ t.enc_apple_roman, c.FT_ENCODING_APPLE_ROMAN },
        .{ t.enc_prc, c.FT_ENCODING_PRC },                           .{ t.enc_wansung, c.FT_ENCODING_WANSUNG },
        .{ t.face_variation, c.FT_FACE_FLAG_VARIATION },             .{ t.face_external_stream, c.FT_FACE_FLAG_EXTERNAL_STREAM },
        .{ t.outline_overlap, c.FT_OUTLINE_OVERLAP },                .{ t.outline_reverse_fill, c.FT_OUTLINE_REVERSE_FILL },
        .{ t.size_scales, c.FT_SIZE_REQUEST_TYPE_SCALES },           .{ t.orientation_none, c.FT_ORIENTATION_NONE },
        .{ t.raster_clip, c.FT_RASTER_FLAG_CLIP },                   .{ t.kerning_unscaled, c.FT_KERNING_UNSCALED },
        .{ t.err_cannot_open, c.FT_Err_Cannot_Open_Resource },       .{ t.err_unknown_format, c.FT_Err_Unknown_File_Format },
        .{ t.err_invalid_format, c.FT_Err_Invalid_File_Format },     .{ t.err_unimplemented, c.FT_Err_Unimplemented_Feature },
        .{ t.err_invalid_table, c.FT_Err_Invalid_Table },            .{ t.err_missing_module, c.FT_Err_Missing_Module },
        .{ t.err_missing_property, c.FT_Err_Missing_Property },      .{ t.err_invalid_glyph_format, c.FT_Err_Invalid_Glyph_Format },
        .{ t.err_cannot_render, c.FT_Err_Cannot_Render_Glyph },      .{ t.err_invalid_outline, c.FT_Err_Invalid_Outline },
        .{ t.err_invalid_composite, c.FT_Err_Invalid_Composite },    .{ t.err_invalid_pixel_size, c.FT_Err_Invalid_Pixel_Size },
        .{ t.err_invalid_library, c.FT_Err_Invalid_Library_Handle }, .{ t.err_invalid_face, c.FT_Err_Invalid_Face_Handle },
        .{ t.err_invalid_size, c.FT_Err_Invalid_Size_Handle },       .{ t.err_invalid_slot, c.FT_Err_Invalid_Slot_Handle },
        .{ t.err_invalid_charmap, c.FT_Err_Invalid_CharMap_Handle }, .{ t.err_invalid_cache, c.FT_Err_Invalid_Cache_Handle },
        .{ t.err_invalid_stream, c.FT_Err_Invalid_Stream_Handle },   .{ t.err_out_of_memory, c.FT_Err_Out_Of_Memory },
        .{ t.err_cannot_open_stream, c.FT_Err_Cannot_Open_Stream },  .{ t.err_invalid_stream_read, c.FT_Err_Invalid_Stream_Read },
        .{ t.err_table_missing, c.FT_Err_Table_Missing },            .{ t.err_invalid_argument, c.FT_Err_Invalid_Argument },
    };
    for (pairs, 0..) |p, i| {
        if (p[0] != p[1]) @compileError("constant " ++ @import("std").fmt.comptimePrint("{d}", .{i}));
    }
}
