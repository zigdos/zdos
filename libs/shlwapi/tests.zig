// SHLWAPI.ZDL's paths, strings and URLs as programs use them: an
// installer's and a file manager's paths, an editor's file types,
// sorting names, sizes in a status bar, settings parsed
const std = @import("std");
const t = @import("../test_util.zig");
const lib = @import("../shlwapi.zig").zdos_library;
const W = t.W;

test "paths: combined, canonical, relative" {
    var out: [260]u16 = undefined;
    _ = lib.PathCombineW(&out, W("C:\\APPS"), W("..\\LIBS\\X.ZDL"));
    try t.eqW("C:\\LIBS\\X.ZDL", &out);
    _ = lib.PathCombineW(&out, W("C:\\APPS"), W("D:\\DATA"));
    try t.eqW("D:\\DATA", &out);
    _ = lib.PathCanonicalizeW(&out, W("C:\\a\\.\\b\\..\\c\\"));
    try t.eqW("C:\\a\\c\\", &out);
    try t.ok(lib.PathRelativePathToW(&out, W("C:\\a\\b"), 0x10, W("C:\\a\\c\\d.txt"), 0));
    try t.eqW("..\\c\\d.txt", &out);
    try t.ok(lib.PathRelativePathToW(&out, W("C:\\a\\b.txt"), 0, W("C:\\a\\c.txt"), 0));
    try t.eqW(".\\c.txt", &out);
    try t.no(lib.PathRelativePathToW(&out, W("C:\\a"), 0x10, W("D:\\a"), 0));
}

test "paths: parts of a file name" {
    const p = W("C:\\Docs\\report.tar.gz");
    try t.eqW("report.tar.gz", lib.PathFindFileNameW(p).?);
    try t.eqW(".gz", lib.PathFindExtensionW(p).?);
    try t.eqW("", lib.PathFindExtensionW(W("C:\\a.b\\noext")).?);
    var b = t.buf("C:\\Docs\\report.txt");
    try t.ok(lib.PathRemoveFileSpecW(&b));
    try t.eqW("C:\\Docs", &b);
    b = t.buf("C:\\report.txt");
    _ = lib.PathRemoveFileSpecW(&b);
    try t.eqW("C:\\", &b);
    b = t.buf("C:\\Docs");
    _ = lib.PathAddBackslashW(&b);
    try t.eqW("C:\\Docs\\", &b);
    _ = lib.PathAppendW(&b, W("sub\\f.txt"));
    try t.eqW("C:\\Docs\\sub\\f.txt", &b);
    try t.ok(lib.PathRenameExtensionW(&b, W(".bak")));
    try t.eqW("C:\\Docs\\sub\\f.bak", &b);
    lib.PathStripPathW(&b);
    try t.eqW("f.bak", &b);
    try t.eq(@as(i32, 3), lib.PathGetDriveNumberW(W("d:\\x")));
}

test "paths: kinds" {
    try t.ok(lib.PathIsRelativeW(W("a\\b")));
    try t.no(lib.PathIsRelativeW(W("C:\\a")));
    try t.no(lib.PathIsRelativeW(W("\\a")));
    try t.ok(lib.PathIsRootW(W("C:\\")));
    try t.no(lib.PathIsRootW(W("C:\\a")));
    try t.ok(lib.PathIsUNCW(W("\\\\server\\share\\f")));
    try t.ok(lib.PathIsURLW(W("https://example.org/")));
    try t.no(lib.PathIsURLW(W("C:\\x")));
    try t.ok(lib.PathIsPrefixW(W("C:\\a"), W("C:\\a\\b")));
    try t.ok(lib.PathIsSameRootW(W("C:\\a"), W("c:\\b")));
}

test "paths: wildcards, quotes, arguments" {
    try t.ok(lib.PathMatchSpecW(W("Readme.TXT"), W("*.txt")));
    try t.ok(lib.PathMatchSpecW(W("a.c"), W("*.h;*.c")));
    try t.no(lib.PathMatchSpecW(W("a.cpp"), W("*.c")));
    try t.ok(lib.PathMatchSpecW(W("ab"), W("a?")));
    var b = t.buf("C:\\Program Files\\x.exe");
    try t.ok(lib.PathQuoteSpacesW(&b));
    try t.eqW("\"C:\\Program Files\\x.exe\"", &b);
    try t.ok(lib.PathUnquoteSpacesW(&b));
    try t.eqW("C:\\Program Files\\x.exe", &b);
    try t.eqW("-a b", lib.PathGetArgsW(W("\"C:\\a b\\p.exe\" -a b")).?);
    b = t.buf("p.exe -x");
    lib.PathRemoveArgsW(&b);
    try t.eqW("p.exe", &b);
}

test "strings: compare, search, trim" {
    try t.ok(lib.StrCmpLogicalW(W("file2"), W("file10")) < 0);
    try t.ok(lib.StrCmpLogicalW(W("File10"), W("file9")) > 0);
    try t.eq(@as(i32, 0), lib.StrCmpIW(W("ABC"), W("abc")));
    try t.ok(lib.StrCmpNW(W("abcd"), W("abcz"), 3) == 0);
    const hay = W("Hello World");
    try t.eqW("World", lib.StrStrIW(hay, W("WORLD")).?);
    try t.ok(lib.StrStrW(hay, W("world")) == null);
    try t.eqW("lo World", lib.StrChrW(hay, 'l').? + 1);
    var b = t.buf("  hi there \t");
    try t.ok(lib.StrTrimW(&b, W(" \t")));
    try t.eqW("hi there", &b);
}

test "strings: numbers and sizes" {
    var v: i32 = 0;
    try t.ok(lib.StrToIntExW(W("0x1A"), 1, &v));
    try t.eq(@as(i32, 26), v);
    try t.ok(lib.StrToIntExW(W("  -42xyz"), 0, &v));
    try t.eq(@as(i32, -42), v);
    try t.eq(@as(i32, 123), lib.StrToIntW(W("123abc")));
    var out: [32]u16 = undefined;
    _ = lib.StrFormatByteSizeW(1536, &out, 32);
    try t.eqW("1.50 KB", &out);
    _ = lib.StrFormatByteSizeW(532, &out, 32);
    try t.eqW("532 bytes", &out);
    _ = lib.StrFormatKBSizeW(1048576, &out, 32);
    try t.eqW("1,024 KB", &out);
}

test "urls: files and escapes" {
    var out: [260]u16 = undefined;
    var n: u32 = out.len;
    try t.eq(@as(i32, 0), lib.UrlCreateFromPathW(W("C:\\a b\\f.txt"), &out, &n, 0));
    try t.eqW("file:///C:/a%20b/f.txt", &out);
    n = out.len;
    try t.eq(@as(i32, 0), lib.PathCreateFromUrlW(W("file:///C:/a%20b/f.txt"), &out, &n, 0));
    try t.eqW("C:\\a b\\f.txt", &out);
    n = out.len;
    try t.eq(@as(i32, 0), lib.UrlEscapeW(W("http://h/a b?c d"), &out, &n, 0));
    try t.eqW("http://h/a%20b?c d", &out);
    var b = t.buf("http://h/a%20b");
    n = 0;
    try t.eq(@as(i32, 0), lib.UrlUnescapeW(&b, null, &n, 0x00100000)); // URL_UNESCAPE_INPLACE
    try t.eqW("http://h/a b", &b);
}

test "colours: HLS round trip" {
    var h: u16 = 0;
    var l: u16 = 0;
    var s: u16 = 0;
    lib.ColorRGBToHLS(0x0000FF, &h, &l, &s); // red (0x00BBGGRR)
    try t.eq(@as(u16, 0), h);
    try t.eq(@as(u16, 120), l);
    try t.eq(@as(u16, 240), s);
    try t.eq(@as(u32, 0x0000FF), lib.ColorHLSToRGB(h, l, s));
}
