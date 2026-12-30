// Desktop icons, drawn at any size in theme colors.
// Kind numbers are the indexes of the system image list.
const std = @import("std");
const surface = @import("surface.zig");
const region = @import("region.zig");
const theme = @import("theme.zig");
const Canvas = surface.Canvas;
const Rect = region.Rect;
const mix = surface.mix;

pub const Kind = enum(u8) { file, folder, program, drive, text, document, pdf, sheet, slides, picture, video, audio, archive, disc, font, data, code, script, settings, system, library, web, model, secure };

const Row = struct { Kind, []const u8 };

// By extension
const types = [_]Row{
    .{ .program, "app exe com appimage msi scr pif run pyz" },
    .{ .text, "txt text md markdown rst adoc org log nfo diz lst srt sub vtt ass me 1st" },
    .{ .document, "doc docx docm dot dotx odt ott rtf wri wpd abw tex xps oxps epub mobi azw azw3 fb2 cbz " ++
        "cbr cb7 djvu ps chm hlp eml msg" },
    .{ .pdf, "pdf" },
    .{ .sheet, "xls xlsx xlsm xlsb xlt xltx ods ots csv tsv wk1 wks" },
    .{ .slides, "ppt pptx pptm pps ppsx pot potx odp otp" },
    .{ .picture, "png jpg jpeg jpe jfif gif bmp dib ico icns cur ani tif tiff webp svg svgz tga pcx ppm " ++
        "pgm pbm pnm psd psb xcf kra heic heif avif jxl jp2 raw cr2 cr3 nef arw dng orf rw2 raf " ++
        "dds ktx hdr exr emf wmf eps ai drawio vsd vsdx cube" },
    .{ .video, "mp4 m4v mkv webm avi mov mpg mpeg mpe m1v m2v m2ts mts vob wmv asf flv f4v swf ogv 3gp " ++
        "3g2 rm rmvb divx mxf y4m ivf h264 h265 264 265 hevc ved" },
    .{ .audio, "wav mp3 mp2 flac ogg oga opus spx m4a m4b aac wma aif aiff aifc au snd voc mid midi kar " ++
        "smf rmi xm s3m it ac3 amr ape wv tta mpc mka caf cda dsf dff sf2 sfz m3u m3u8 pls wez" },
    .{ .archive, "zip zipx xar swm esd squashfs 7z rar tar gz tgz bz2 tbz tbz2 xz txz zst tzst br lz lz4 lzma lzh lha arj cab ace z " ++
        "cpio jar war ear deb rpm apk ipa pkg wim whl egg gem crate nupkg vsix xpi crx zoo arc " ++
        "pk3 001 r00 z01" },
    .{ .disc, "iso img ima nrg mdf mds cue dmg vhd vhdx vdi vmdk qcow qcow2 ova ovf toast dsk adf d64" },
    .{ .font, "ttf otf ttc otc woff woff2 eot fon fnt pfb pfm afm bdf pcf psf zfn" },
    .{ .data, "db db3 sqlite sqlite3 mdb accdb dbf dat bin json jsonl json5 jsonc geojson xml parquet " ++
        "avro arrow feather orc h5 hdf5 mat npy npz pkl onnx pt pth safetensors gguf pcap pcapng " ++
        "dmp gpx kml ics vcf torrent lock map mo pak wad res rom smc sfc gen smd nes gb gbc gba " ++
        "srm sav zkb zcp zpj" },
    .{ .code, "zig zon c h cc cpp cxx hh hpp hxx inl ixx cs csx vb fs fsi fsx java kt kts scala groovy " ++
        "gradle clj cljs go rs swift dart js mjs cjs jsx ts tsx vue svelte css scss sass less py " ++
        "pyw pyi pyx ipynb rb php lua pl pm tcl tk pas pp lpr dpr dfm bas asm nasm s inc m mm d " ++
        "di nim cr hs ml mli erl hrl ex exs elm lisp lsp el scm rkt r rmd jl v sv svh vhdl f for " ++
        "f77 f90 f95 f03 adb ads cob cbl ino sol cu cl glsl vert frag comp hlsl fx metal wgsl sql " ++
        "proto thrift graphql y l g4 cmake mk mak ninja bzl nix tf hcl dts dtsi ld lds def rc idl " ++
        "xsd xsl xslt jsp asp aspx sln csproj vcxproj xaml qml ac am m4 in po diff patch rej dba" },
    .{ .script, "bat cmd sh bash zsh fish csh ksh nu ps1 psm1 vbs vbe wsf awk sed exp" },
    .{ .settings, "ini cfg conf config cnf inf reg toml yaml yml properties props env desktop lnt lnk theme " ++
        "plist policy service rdp mod" },
    .{ .system, "sys drv vxd 386 efi ko kext rte bios acpi aml dtb dtbo elf hex uf2 fw" },
    .{ .library, "zdl dll so dylib ocx cpl ax lib a o rlib rmeta pdb tlb winmd pyd pyc class wasm" },
    .{ .web, "html htm xhtml shtml mht mhtml url webloc rss atom xht" },
    .{ .model, "x stl step stp iges igs brep ply 3ds blend fbx gltf glb dae usd usdz mtl md2 md3 dwg dxf " ++
        "dwf dgn ifc fcstd f3d sldprt sldasm ipt iam 3dm skp 3mf scad gcode ngc gbr kicad_pcb " ++
        "kicad_sch sch brd obj cadz p21" },
    .{ .secure, "kdbx kdb psafe3 key pub ppk pem crt cer der crl p7b p7s p8 p12 pfx gpg pgp asc sig " ++
        "minisig age enc csr jks keystore md5 sha1 sha256 sha512 keyx" },
};

// By whole name
const names = [_]Row{
    .{ .text, "readme license licence copying contributing makefile gnumakefile .gitignore .gitattributes .gitmodules authors changelog changes news notice todo install " ++
        "version" },
    .{ .code, "cmakelists.txt dockerfile containerfile jenkinsfile vagrantfile " ++
        "rakefile gemfile pkgbuild" },
    .{ .settings, "go.mod go.sum go.work" },
    .{ .secure, "id_rsa id_ecdsa id_ed25519 authorized_keys known_hosts" },
    .{ .system, "vmlinuz bzimage" },
};

fn find(table: []const Row, word: []const u8) ?Kind {
    for (table) |*t| {
        var it = std.mem.tokenizeScalar(u8, t[1], ' ');
        while (it.next()) |x| if (std.ascii.eqlIgnoreCase(x, word)) return t[0];
    }
    return null;
}

pub fn kindOf(name: []const u8) Kind {
    if (find(&names, name)) |k| return k;
    const ext = std.fs.path.extension(name);
    if (ext.len > 1) if (find(&types, ext[1..])) |k| return k;
    // libz.so.1:
    if (std.mem.indexOf(u8, name, ".so.") != null) return .library;
    // .bashrc, .profile:
    return if (ext.len == 0 and name.len > 1 and name[0] == '.') .settings else .file;
}

// Draws in a square of 32 units
const Pen = struct {
    c: *Canvas,
    x: f32,
    y: f32,
    k: f32,

    fn at(p: Pen, x: f32, y: f32) [2]f32 {
        return .{ p.x + x * p.k, p.y + y * p.k };
    }
    // To whole pixels; halves round inward, so centered shapes stay centered
    fn snap(p: Pen, l: f32, t: f32, r: f32, b: f32) Rect {
        const x: i32 = @intFromFloat(@floor(p.x + l * p.k + 0.5));
        const y: i32 = @intFromFloat(@floor(p.y + t * p.k + 0.5));
        return .{ .left = x, .top = y, .right = @max(x + 1, @as(i32, @intFromFloat(@ceil(p.x + r * p.k - 0.5)))), .bottom = @max(y + 1, @as(i32, @intFromFloat(@ceil(p.y + b * p.k - 0.5)))) };
    }
    // One unit in whole pixels
    fn unit(p: Pen) i32 {
        return @intFromFloat(@max(1, @round(p.k)));
    }
    fn box(p: Pen, l: f32, t: f32, r: f32, b: f32, color: u32) void {
        p.c.fill(p.snap(l, t, r, b), color);
    }
    fn round(p: Pen, l: f32, t: f32, r: f32, b: f32, radius: f32, color: u32) void {
        p.c.fillRound(p.snap(l, t, r, b), radius * p.k, color);
    }
    // A round box with an even edge; returns the inside
    fn framed(p: Pen, l: f32, t: f32, r: f32, b: f32, radius: f32, edge: u32, color: u32) Rect {
        const in = p.snap(l, t, r, b).inset(p.unit());
        p.round(l, t, r, b, radius, edge);
        p.c.fillRound(in, @max(0, radius - 1) * p.k, color);
        return in;
    }
    fn poly(p: Pen, points: []const [2]f32, color: u32) void {
        var q: [82][2]f32 = undefined;
        for (points, q[0..points.len]) |v, *o| o.* = p.at(v[0], v[1]);
        p.c.fillPoly(q[0..points.len], color);
    }
    fn line(p: Pen, points: []const [2]f32, w: f32, color: u32) void {
        var q: [48][2]f32 = undefined;
        for (points, q[0..points.len]) |v, *o| o.* = p.at(v[0], v[1]);
        p.c.polyline(q[0..points.len], @max(1.1, w * p.k), color);
    }
    fn oval(p: Pen, x: f32, y: f32, rx: f32, ry: f32, color: u32) void {
        var q: [40][2]f32 = undefined;
        arc(&q, x, y, rx, ry, 0, 1);
        p.poly(&q, color);
    }
    // Two ellipses in one even-odd outline; a wide polyline is far slower
    fn ring(p: Pen, x: f32, y: f32, rx: f32, ry: f32, w: f32, color: u32) void {
        const half = @max(1.1 / p.k, w) / 2;
        var q: [82][2]f32 = undefined;
        arc(q[0..41], x, y, rx + half, ry + half, 0, 41.0 / 40.0);
        arc(q[41..], x, y, rx - half, ry - half, 0, 41.0 / 40.0);
        p.poly(&q, color);
    }

    // A sheet with a folded corner
    fn page(p: Pen, color: u32, fold: u32, edge: u32) void {
        const o = p.snap(5, 1, 27, 31);
        const l: f32 = @floatFromInt(o.left);
        const t: f32 = @floatFromInt(o.top);
        const r: f32 = @floatFromInt(o.right);
        const b: f32 = @floatFromInt(o.bottom);
        const f = @round(8 * p.k);
        p.c.fillPoly(&.{ .{ l, t }, .{ r - f, t }, .{ r, t + f }, .{ r, b }, .{ l, b } }, edge);
        const w: f32 = @floatFromInt(p.unit());
        p.c.fillPoly(&.{ .{ l + w, t + w }, .{ r - f - w * 0.4, t + w }, .{ r - w, t + f + w * 0.4 }, .{ r - w, b - w }, .{ l + w, b - w } }, color);
        p.c.fillPoly(&.{ .{ r - f, t }, .{ r, t + f }, .{ r - f, t + f } }, edge);
        p.c.fillPoly(&.{ .{ r - f, t + w * 1.4 }, .{ r - w * 1.4, t + f }, .{ r - f, t + f } }, fold);
    }
    fn paper(p: Pen, color: u32) void {
        p.page(color, mix(color, 0xFFFFFF, 130), mix(color, 0x000000, 50));
    }
};

// Points along an ellipse; from and turns in whole turns
fn arc(q: [][2]f32, x: f32, y: f32, rx: f32, ry: f32, from: f32, turns: f32) void {
    for (q, 0..) |*o, i| {
        const v = (from + turns * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(q.len))) * std.math.tau;
        o.* = .{ x + rx * @cos(v), y + ry * @sin(v) };
    }
}

fn folder(c: *Canvas, t: *const theme.Theme, r: Rect) void {
    const rad = @max(1.0, @as(f32, @floatFromInt(r.width())) / 10);
    // the tab reaches under the body, past its round corner:
    const tab = Rect{ .left = r.left, .top = r.top + @divFloor(r.height(), 8), .right = r.left + @divFloor(r.width() * 2, 5), .bottom = r.top + @divFloor(r.height(), 2) };
    c.fillRound(tab, rad, mix(t.warning, 0x000000, 50));
    c.fillRound(.{ .left = r.left, .top = r.top + @divFloor(r.height(), 4), .right = r.right, .bottom = r.bottom - @divFloor(r.height(), 8) }, rad, t.warning);
}

pub fn draw(c: *Canvas, t: *const theme.Theme, kind: Kind, r: Rect, link: bool) void {
    const w: f32 = @floatFromInt(r.width());
    const rad = @max(1.0, w / 10);
    const p: Pen = .{ .c = c, .x = @floatFromInt(r.left), .y = @floatFromInt(r.top), .k = w / 32 };
    const white = 0xFFFFFF;
    switch (kind) {
        .folder => folder(c, t, r),
        .program => {
            // a terminal's green, darker on the light theme; its dots
            // dark grey on the dark
            const dark = std.mem.eql(u8, t.name, "dark");
            c.fillRound(r.inset(@divFloor(r.width(), 12)), rad * 1.5, if (dark) 0x00D000 else 0x007E00);
            // three dots where a title bar would be:
            const inner = r.inset(@divFloor(r.width(), 4));
            const d = @max(2, @divFloor(inner.height(), 5));
            const y = inner.top + @divFloor(@divFloor(inner.height(), 4) - d, 2);
            const step = @divFloor(inner.width() - d, 2);
            for (0..3) |k| {
                const dot = Rect.xywh(inner.left + @as(i32, @intCast(k)) * step, y, d, d);
                c.fillRound(dot, @as(f32, @floatFromInt(d)) / 2, if (dark) 0x303030 else 0xFFFFFF);
            }
        },
        .drive => {
            const body = Rect{ .left = r.left, .top = r.top + @divFloor(r.height(), 4), .right = r.right, .bottom = r.bottom - @divFloor(r.height(), 4) };
            c.fillRound(body, rad, mix(t.text, t.background, 90));
            // the light, bright on both themes:
            const led = Rect.xywh(body.right - @divFloor(body.width(), 5), body.top + @divFloor(body.height() * 2, 5), @max(2, @divFloor(r.width(), 10)), @max(2, @divFloor(r.width(), 10)));
            c.fillRound(led, @as(f32, @floatFromInt(led.width())) / 2, theme.dark.success);
        },
        .file => p.page(white, 0xDADADA, 0x8C8C8C),
        .text => {
            p.page(white, 0xDADADA, 0x8C8C8C);
            for (0..4) |i| {
                const y = 12 + 4 * @as(f32, @floatFromInt(i));
                p.box(9, y, if (i == 3) 18 else 23, y + 1.6, 0x9A9A9A);
            }
        },
        .document => {
            p.paper(0x2B6CC4);
            for (0..4) |i| {
                const y = 12 + 4 * @as(f32, @floatFromInt(i));
                p.box(9, y, if (i == 3) 18 else 23, y + 2.1, white);
            }
        },
        .pdf => {
            p.paper(0xCC2F2B);
            p.box(9, 12, 15.1, 18, white);
            p.box(17, 12, 23, 14, white);
            p.box(17, 16, 23, 18, white);
            p.box(9, 20, 23, 22, white);
            p.box(9, 24, 23, 26, white);
        },
        .sheet => {
            p.paper(0x1E8A4C);
            p.box(9, 12, 23, 26, white);
            for ([_]f32{ 1, 2 }) |i| {
                p.box(9, 11 + i * 5, 23, 12 + i * 5, 0x1E8A4C);
            }
            p.box(14, 12, 15, 26, 0x1E8A4C);
        },
        .slides => {
            p.paper(0xD9622B);
            // equal bars, equally apart, at any size:
            const bw = @max(1, @round(3 * p.k));
            const step = @round(5.5 * p.k);
            const mid = @round(p.x + 16 * p.k - bw / 2);
            for ([_]f32{ 20, 12, 16 }, [_]f32{ -1, 0, 1 }) |top, i| {
                var bar = p.snap(0, top, 1, 26);
                bar.left = @intFromFloat(mid + i * step);
                bar.right = bar.left + @as(i32, @intFromFloat(bw));
                c.fill(bar, white);
            }
        },
        .picture => {
            const in = p.framed(1, 4, 31, 28, 2, 0x8C8C8C, white).inset(p.unit());
            c.fill(in, 0x6FB7EA);
            p.oval(10, 12, 3, 3, 0xFFD54A);
            const b = (@as(f32, @floatFromInt(in.bottom)) - p.y) / p.k;
            const e = (@as(f32, @floatFromInt(in.right)) - p.x) / p.k;
            const l = (@as(f32, @floatFromInt(in.left)) - p.x) / p.k;
            p.poly(&.{ .{ 11, b }, .{ 20, 12 }, .{ e, 21 }, .{ e, b } }, 0x2F8F57);
            p.poly(&.{ .{ l, b }, .{ l, 22 }, .{ 10, 17 }, .{ 19, b } }, 0x46AE6F);
        },
        .video => {
            p.round(1, 4, 31, 28, 2, 0x3B4252);
            for (0..5) |i| {
                const x = 3.5 + 5.5 * @as(f32, @floatFromInt(i));
                p.box(x, 6, x + 3, 8.4, 0xE6E9EF);
                p.box(x, 23.6, x + 3, 26, 0xE6E9EF);
            }
            p.box(1, 10.4, 31, 21.6, 0x4C9BE8);
            p.poly(&.{ .{ 12.5, 11.4 }, .{ 21.5, 16 }, .{ 12.5, 20.6 } }, white);
        },
        .audio => {
            p.paper(0x8E44AD);
            p.oval(12, 24, 3.2, 2.6, white);
            p.oval(20.5, 22, 3.2, 2.6, white);
            // the stems and the beam:
            p.poly(&.{ .{ 13.4, 24 }, .{ 13.4, 12.8 }, .{ 23.7, 10.4 }, .{ 23.7, 22 }, .{ 21.9, 22 }, .{ 21.9, 14.4 }, .{ 15.2, 16 }, .{ 15.2, 24 } }, white);
        },
        .archive => {
            // three books, equally high at any size:
            const h: i32 = @intFromFloat(@round(28 * p.k / 3));
            const o = p.snap(1, 1, 31, 31);
            const top = r.top + @divFloor(r.height() - 3 * h, 2);
            for ([_]u32{ 0xC0392B, 0x2B6CC4, 0x1E8A4C }, 0..) |color, i| {
                const y = top + h * @as(i32, @intCast(i));
                const b = Rect{ .left = o.left, .top = y, .right = o.right, .bottom = y + h };
                c.fillRound(b, 1.5 * p.k, mix(color, 0x000000, 90));
                c.fillRound(.{ .left = b.left, .top = b.top, .right = b.right, .bottom = b.bottom - p.unit() }, 1.5 * p.k, color);
                // bands on the spine:
                for ([_]f32{ 4, 26 }) |x| {
                    var band = p.snap(x, 0, x + 2, 1);
                    band.top = b.top;
                    band.bottom = b.bottom - p.unit();
                    c.fill(band, mix(color, 0xFFFFFF, 130));
                }
            }
            // the zip: squares left and right in turn, clear of the edges:
            const sq: i32 = @intFromFloat(@max(1, @round(3 * p.k)));
            const x = r.left + @divFloor(r.width(), 2);
            c.fill(.{ .left = x - sq, .top = top, .right = x + sq, .bottom = top + 3 * h }, 0x2E3440);
            const rows = @divFloor(3 * h - 2 * p.unit(), sq);
            const first = top + @divFloor(3 * h - rows * sq, 2);
            for (0..@intCast(@max(0, rows))) |i| {
                const row: i32 = @intCast(i);
                c.fill(Rect.xywh(if (i % 2 == 0) x - sq else x, first + row * sq, sq, sq), 0xF2F2F2);
            }
        },
        .disc => {
            p.oval(16, 16, 15, 15, 0x7C8794);
            p.oval(16, 16, 14, 14, 0xCBD3DC);
            for ([_]f32{ 0.335, 0.835 }) |from| {
                var q: [9][2]f32 = undefined;
                arc(q[1..], 16, 16, 14, 14, from, 0.08);
                q[0] = .{ 16, 16 };
                p.poly(&q, 0xF3F6F9);
            }
            p.oval(16, 16, 5.5, 5.5, 0x4C9BE8);
            p.oval(16, 16, 2.2, 2.2, white);
        },
        .font => {
            p.paper(0x35495E);
            p.line(&.{ .{ 10, 26 }, .{ 16, 11.5 }, .{ 22, 26 } }, 2.4, white);
            p.line(&.{ .{ 12.2, 21.3 }, .{ 19.8, 21.3 } }, 2, white);
        },
        .data => {
            const half = 0.5 * 20.0 / 19.0;
            var side: [22][2]f32 = undefined;
            arc(side[0..20], 16, 25, 12, 4.5, 0, half);
            side[20] = .{ 4, 7 };
            side[21] = .{ 28, 7 };
            p.poly(&side, 0x1F9D94);
            // bands, flush with the sides:
            for ([_]f32{ 12.2, 18.2 }) |y| {
                var q: [40][2]f32 = undefined;
                arc(q[0..20], 16, y, 12, 4.5, 0, half);
                arc(q[20..], 16, y + 1.8, 12, 4.5, 0.5, -half);
                p.poly(&q, 0xD6F3F0);
            }
            p.oval(16, 7, 12, 4.5, 0x7FD6CF);
        },
        .code => {
            p.paper(0x4A56C4);
            p.line(&.{ .{ 13, 14 }, .{ 9, 19 }, .{ 13, 24 } }, 2.1, white);
            p.line(&.{ .{ 19, 14 }, .{ 23, 19 }, .{ 19, 24 } }, 2.1, white);
        },
        .script => {
            _ = p.framed(1, 4, 31, 28, 2.5, 0x8A929C, 0x20262E);
            p.line(&.{ .{ 7, 11 }, .{ 12, 16 }, .{ 7, 21 } }, 2.3, 0x59E07A);
            p.box(15, 20, 24, 22.2, white);
        },
        .settings => {
            p.paper(0x6B7680);
            for ([_]f32{ 13, 18.5, 24 }, [_]f32{ 19.5, 12.5, 17.5 }) |y, x| {
                p.box(9, y - 0.8, 23, y + 0.8, 0xDDE2E6);
                p.oval(x, y, 2.3, 2.3, white);
            }
        },
        .system => {
            // pins equally wide and apart; fewer and thicker when tiny:
            const tiny = p.k < 0.7;
            const pins: i32 = if (tiny) 3 else 4;
            const pin: i32 = @intFromFloat(@max(1, @round((if (tiny) @as(f32, 3.4) else 2) * p.k)));
            const pitch: i32 = if (tiny) 2 * pin else @intFromFloat(@round(5 * p.k));
            const body: f32 = if (p.k < 0.6) 4 else 5;
            const all = p.snap(body - 4, body - 4, 36 - body, 36 - body);
            const first = @divFloor(r.width() - (pins - 1) * pitch - pin + 1, 2);
            for (0..@intCast(pins)) |i| {
                const v = first + pitch * @as(i32, @intCast(i));
                c.fill(.{ .left = r.left + v, .top = all.top, .right = r.left + v + pin, .bottom = all.bottom }, 0xB9A15A);
                c.fill(.{ .left = all.left, .top = r.top + v, .right = all.right, .bottom = r.top + v + pin }, 0xB9A15A);
            }
            p.round(body, body, 32 - body, 32 - body, 2, 0x3D464F);
            p.box(10, 10, 22, 22, 0x6C7884);
            p.oval(12.6, 12.6, 1.2, 1.2, white);
        },
        .library => {
            p.paper(0x3F7F93);
            var q: [32][2]f32 = undefined;
            for (&q, 0..) |*o, i| {
                const v = (@as(f32, @floatFromInt(i)) - 0.5) / 32 * std.math.tau;
                const d: f32 = if (i % 4 < 2) 7.6 else 5.4;
                o.* = .{ 16 + d * @cos(v), 19 + d * @sin(v) };
            }
            p.poly(&q, white);
            p.oval(16, 19, 2.4, 2.4, 0x3F7F93);
        },
        .web => {
            p.oval(16, 16, 15, 15, 0x1D6FB8);
            p.oval(16, 16, 13.8, 13.8, 0x3C9BE6);
            p.ring(16, 16, 6, 13.8, 1.4, white);
            p.line(&.{ .{ 2.4, 16 }, .{ 29.6, 16 } }, 1.4, white);
            p.line(&.{ .{ 3.8, 9.5 }, .{ 28.2, 9.5 } }, 1.4, white);
            p.line(&.{ .{ 3.8, 22.5 }, .{ 28.2, 22.5 } }, 1.4, white);
            // the rim, over the line ends:
            p.ring(16, 16, 14.4, 14.4, 1.2, 0x1D6FB8);
        },
        .model => {
            // each face reaches under the next, no seams:
            p.poly(&.{ .{ 16, 1.5 }, .{ 29, 8.5 }, .{ 29, 9.5 }, .{ 16, 16.5 }, .{ 3, 9.5 }, .{ 3, 8.5 } }, 0xF3B562);
            p.poly(&.{ .{ 3, 8.5 }, .{ 16, 15.5 }, .{ 17, 14.96 }, .{ 17, 29.96 }, .{ 16, 30.5 }, .{ 3, 23.5 } }, 0xE08A2E);
            p.poly(&.{ .{ 29, 8.5 }, .{ 16, 15.5 }, .{ 16, 30.5 }, .{ 29, 23.5 } }, 0xB8651A);
        },
        .secure => {
            var q: [20][2]f32 = undefined;
            arc(q[1..19], 16, 10, 6.5, 7, 0.5, 0.5 * 18.0 / 17.0);
            q[0] = .{ 9.5, 15 };
            q[19] = .{ 22.5, 15 };
            p.line(&q, 3.2, 0x8A939C);
            p.round(5, 14, 27, 30, 2.5, 0xE0A526);
            p.oval(16, 20.5, 2.4, 2.4, 0x5A3F05);
            p.poly(&.{ .{ 15, 21 }, .{ 17, 21 }, .{ 17.8, 26 }, .{ 14.2, 26 } }, 0x5A3F05);
        },
    }
    if (link) arrow(c, r);
}

// A red cross at the icon's corner: a drive that isn't there
pub fn cross(c: *Canvas, r: Rect, color: u32) void {
    const d = @max(8, @divFloor(r.width() * 2, 5));
    const b = Rect.xywh(r.right - d, r.bottom - d, d, d);
    const w: f32 = @floatFromInt(d);
    c.fillRound(b, w / 2, color);
    const x: f32 = @floatFromInt(b.left);
    const y: f32 = @floatFromInt(b.top);
    c.polyline(&.{ .{ x + w * 0.3, y + w * 0.3 }, .{ x + w * 0.7, y + w * 0.7 } }, @max(1.2, w / 8), 0xFFFFFF);
    c.polyline(&.{ .{ x + w * 0.7, y + w * 0.3 }, .{ x + w * 0.3, y + w * 0.7 } }, @max(1.2, w / 8), 0xFFFFFF);
}

// A shortcut's arrow, bottom left of r
pub fn arrow(c: *Canvas, r: Rect) void {
    const w: f32 = @floatFromInt(r.width());
    const rad = @max(1.0, w / 10);
    {
        const b = Rect.xywh(r.left, r.bottom - @divFloor(r.height(), 3), @divFloor(r.width(), 3), @divFloor(r.height(), 3));
        c.fillRound(b, rad / 2, 0xFFFFFF);
        const x0: f32 = @floatFromInt(b.left);
        const y0: f32 = @floatFromInt(b.top);
        const bw: f32 = @floatFromInt(b.width());
        c.polyline(&.{ .{ x0 + bw * 0.3, y0 + bw * 0.75 }, .{ x0 + bw * 0.7, y0 + bw * 0.3 } }, @max(1.2, bw / 8), 0x141312);
        c.polyline(&.{ .{ x0 + bw * 0.4, y0 + bw * 0.3 }, .{ x0 + bw * 0.7, y0 + bw * 0.3 }, .{ x0 + bw * 0.7, y0 + bw * 0.6 } }, @max(1.2, bw / 8), 0x141312);
    }
}
