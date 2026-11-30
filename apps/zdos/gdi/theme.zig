// The look: colors by role and sizes in logical units (docs/GUI.md).
pub const Theme = struct {
    name: []const u8,
    background: u32, // windows, the desktop
    text: u32,
    text_dim: u32, // disabled, hints
    face: u32, // buttons
    field: u32, // edit fields, lists
    list: u32, // a big list's (a file manager's)
    face_hover: u32, // menu bars, panels, lists: grey
    face_pressed: u32,
    button_hover: u32, // buttons, check boxes: Windows' blue in light
    button_pressed: u32,
    border: u32, // fields, separators
    panel: u32, // the top panel, title bars
    title_active: u32,
    title_inactive: u32,
    border_inactive: u32, // around an inactive window
    default_face: u32, // the important button (OK)
    default_text: u32,
    focus: u32, // the keyboard's ring
    selection: u32,
    selection_text: u32,
    success: u32,
    error_: u32,
    warning: u32,
    text_weight: u16, // light text on dark looks thinner

    // Sizes, 1/96 inch: Windows' (Segoe UI 9), bigger by the scale
    pub const title_height = 28;
    pub const panel_height = 28;
    pub const button_height = 23;
    pub const button_padding = 10; // left and right of its text
    pub const row_height = 20; // lists, menus
    pub const field_height = 23;
    pub const check_size = 13;
    pub const radius = 2; // buttons, fields, menus, panels: corners
    pub const caption_width = 24; // close, minimize, maximize
    pub const caption_height = 20;
    pub const gap = 7;
    pub const text_size = 12; // UI text, px at 1.0x
    pub const small_size = 11;
    pub const heading_size = 17;
};

pub const dark: Theme = .{
    .name = "dark",
    .background = 0x141312,
    .text = 0xC0C4C4,
    .text_dim = 0x6E7070,
    .face = 0x2A2927,
    .field = 0x1C1B19,
    .list = 0x141312,
    .face_hover = 0x34332F,
    .face_pressed = 0x1E1D1B,
    .button_hover = 0x34332F,
    .button_pressed = 0x1E1D1B,
    .border = 0x3A3936,
    .panel = 0x201F1D,
    .title_active = 0x2A2927,
    .title_inactive = 0x1A1918,
    .border_inactive = 0x2A2927,
    .default_face = 0x1F5299,
    .default_text = 0xE8ECEC,
    .focus = 0x8FB8DE,
    .selection = 0x1C3A66,
    .selection_text = 0xE8ECEC,
    .success = 0x22FF22,
    .error_ = 0xF02020,
    .warning = 0xFFAA00,
    .text_weight = 450,
};

pub const light: Theme = .{
    .name = "light",
    .background = 0xF2F1EF,
    .text = 0x1A1A1A,
    .text_dim = 0x8A8A88,
    .face = 0xFFFFFF, // white, framed, as Windows' buttons
    .field = 0xFFFFFF,
    .list = 0xFFFFFF,
    .face_hover = 0xE0DFDC,
    .face_pressed = 0xD4D3D0,
    .button_hover = 0xE5F1FB,
    .button_pressed = 0xCCE4F7,
    .border = 0xA6A5A1,
    .panel = 0xE6E5E2,
    .title_active = 0xC2C1BE,
    .title_inactive = 0xE2E1DE,
    .border_inactive = 0xC8C7C4,
    .default_face = 0x2A64A8,
    .default_text = 0xFFFFFF,
    .focus = 0x1F4F8C,
    .selection = 0x224879,
    .selection_text = 0xFFFFFF,
    .success = 0x14A014,
    .error_ = 0xD01818,
    .warning = 0xC07800,
    .text_weight = 400,
};
