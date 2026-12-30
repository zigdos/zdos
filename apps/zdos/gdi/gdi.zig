// GDI's core (docs/GUI.md): pictures, clipping regions, drawing,
// scaling, fonts and the theme. GDI.ZDL and ZWIN are built on it.
const region = @import("region.zig");
const surface = @import("surface.zig");
const fonts = @import("fonts.zig");
const theme = @import("theme.zig");

pub const Rect = region.Rect;
pub const Region = region.Region;
pub const cut = region.cut;
pub const Surface = surface.Surface;
pub const Canvas = surface.Canvas;
pub const mix = surface.mix;
pub const Scale = @import("scale.zig").Scale;
pub const dpis = @import("scale.zig").dpis;
pub const Zfn = @import("zfn.zig").Zfn;
pub const Fonts = fonts.Fonts;
pub const Font = fonts.Font;
pub const FontSpec = fonts.Spec;
pub const Theme = theme.Theme;
pub const dark = theme.dark;
pub const light = theme.light;
pub const frame = @import("frame.zig");
pub const scrollbar = @import("scrollbar.zig");
pub const icons = @import("icons.zig");
pub const disk = @import("disk.zig");
