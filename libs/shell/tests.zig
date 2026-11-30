// SHELL.ZDL's command lines as a program reads its own: quoted paths,
// escaped quotes, backslashes
const std = @import("std");
const t = @import("../test_util.zig");
const lib = @import("../shell.zig").zdos_library;
const W = t.W;

test "command lines: Windows' quoting" {
    t.host();
    var n: i32 = 0;
    // prog.exe "C:\My Files\a.txt" -x "say \"hi\"" C:\dir\ "a\\" end
    const v = lib.CommandLineToArgvW(W("prog.exe \"C:\\My Files\\a.txt\" -x \"say \\\"hi\\\"\" C:\\dir\\ \"a\\\\\" end"), &n).?;
    try t.eq(@as(i32, 7), n);
    try t.eqW("prog.exe", v[0]);
    try t.eqW("C:\\My Files\\a.txt", v[1]);
    try t.eqW("-x", v[2]);
    try t.eqW("say \"hi\"", v[3]); // \" a quote
    try t.eqW("C:\\dir\\", v[4]); // a backslash not before a quote: itself
    try t.eqW("a\\", v[5]); // \\" one backslash, the quote closing
    try t.eqW("end", v[6]);
    _ = lib.CommandLineToArgvW(W("a  \"\"  b"), &n);
    try t.eq(@as(i32, 3), n); // an empty quoted argument counts
}
