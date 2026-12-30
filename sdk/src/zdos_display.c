/* zdos_media.h's display: pictures in common pixel formats converted, scaled
   and dithered to what the screen shows (gfx begin_rgb / draw_rgb, or on
   a BIOS without VESA begin / palette / draw), with an arrow pointer
   drawn in; with ZWIN running, in a window of its own. */
#include <stdlib.h>
#include <string.h>
#include "zdos.h"
#include "zdos_media.h"
#include "zdos_zwin.h"

/* zdos_input.c's: ZWIN's events fed in instead of ZDOS's keys and mouse */
extern void (*zdos_input_source)(void);
void zdos_input_feed_key(bool down, uint16_t code, uint16_t mods);
void zdos_input_feed_text(uint32_t c, uint16_t mods);
void zdos_input_feed_mouse(int x, int y, uint32_t buttons);
void zdos_input_feed_wheel(int dy);
void zdos_input_feed_focus(bool on);
void zdos_input_feed_quit(void);
void zdos_input_feed_resize(int width, int height);

enum { OUT_RGB, OUT_PAL8, OUT_332, OUT_VGA16, OUT_WINDOW };

static struct {
    bool on;
    int w, h, format;
    int out_w, out_h, kind, colors;
    int screen_h;      /* the screen's height in output pixels: the pointer's choice */
    uint32_t *rgb;     /* OUT_RGB's picture */
    uint8_t *idx;      /* the others' */
    int *xmap;         /* each output column's source column */
    uint32_t pal[256]; /* INDEX8's palette, 0xRRGGBB */
    uint8_t black, gray, white;
    bool cursor;
    int cx, cy;
    int shape;         /* zdos_display_pointer's, the arrow until then */
} d = {.shape = ZDOS_POINTER_ARROW};

static int pixel_size(int format) {
    return format == ZDOS_PIXELS_INDEX8 ? 1 : format == ZDOS_PIXELS_RGB565 ? 2 : 4;
}

/* w x h into sw x sh: scaled up by a whole number, or shrunk with
   its shape kept */
static void fit(int w, int h, int sw, int sh, bool up, int *ow, int *oh) {
    if (w <= sw && h <= sh) {
        int k = up ? (sw / w < sh / h ? sw / w : sh / h) : 1;
        *ow = w * k;
        *oh = h * k;
    } else if ((int64_t)w * sh > (int64_t)h * sw) {
        *ow = sw;
        *oh = (int)((int64_t)h * sw / w);
    } else {
        *oh = sh;
        *ow = (int)((int64_t)w * sh / h);
    }
    if (*ow < 1) *ow = 1;
    if (*oh < 1) *oh = 1;
}

static void release(void) {
    free(d.rgb);
    free(d.idx);
    free(d.xmap);
    d.rgb = NULL;
    d.idx = NULL;
    d.xmap = NULL;
}

/* The fixed palettes: 3-3-2 (256 colors), and for 16 colors 2 levels of
   red and blue, 4 of green (index r * 8 + g * 2 + b) */
static void fixed_palette(void) {
    uint8_t rgb[256 * 3];
    int n = d.kind == OUT_332 ? 256 : 16;
    for (int i = 0; i < n; i++) {
        if (d.kind == OUT_332) {
            rgb[i * 3] = (uint8_t)((i >> 5) * 255 / 7);
            rgb[i * 3 + 1] = (uint8_t)(((i >> 2) & 7) * 255 / 7);
            rgb[i * 3 + 2] = (uint8_t)((i & 3) * 255 / 3);
        } else {
            rgb[i * 3] = (uint8_t)((i >> 3) * 255);
            rgb[i * 3 + 1] = (uint8_t)(((i >> 1) & 3) * 85);
            rgb[i * 3 + 2] = (uint8_t)((i & 1) * 255);
        }
    }
    zdos->gfx->palette(0, (uint32_t)n, rgb);
}

static bool window_open(int width, int height, int format);
static void window_close(void);
static void window_present(const void *pixels, int pitch);
static void window_cursor(bool shown);

bool zdos_display_open(int width, int height, int format) {
    zdos_screen_info s;
    if (width <= 0 || height <= 0 || format < 0 || format > ZDOS_PIXELS_INDEX8) {
        zdos->gfx->begin(0, 0); /* fails with INVALID_ARGUMENT */
        return false;
    }
    if (window_open(width, height, format)) return true;
    if (!zdos->gfx->screen(&s)) return false;
    release();
    d.on = false;
    int ow, oh;
    bool ok = false;
    if (s.true_color) {
        fit(width, height, (int)s.width, (int)s.height, false, &ow, &oh);
        ok = zdos->gfx->begin_rgb((uint32_t)ow, (uint32_t)oh);
        d.kind = OUT_RGB;
        d.colors = 0;
    } else {
        /* BIOS without VESA: 13h, else 12h (13h shrunk if it fails): */
        if (width > 320 || height > 200) {
            fit(width, height, 640, 480, true, &ow, &oh);
            ok = zdos->gfx->begin((uint32_t)ow, (uint32_t)oh);
            d.kind = OUT_VGA16;
            d.colors = 16;
        }
        if (!ok) {
            fit(width, height, 320, 200, true, &ow, &oh);
            ok = zdos->gfx->begin((uint32_t)ow, (uint32_t)oh);
            d.kind = format == ZDOS_PIXELS_INDEX8 ? OUT_PAL8 : OUT_332;
            d.colors = 256;
        }
    }
    if (!ok) return false;
    d.w = width;
    d.h = height;
    d.format = format;
    d.out_w = ow;
    d.out_h = oh;
    // The screen in the picture's pixels. True color: the screen holds
    // the picture scaled up by a whole number, or BIOS sets a VESA mode
    // at least its size; in the VGA's modes the picture fills the mode:
    if (d.kind == OUT_RGB) {
        int kw = (int)s.width / ow, kh = (int)s.height / oh;
        int k = kw < kh ? kw : kh;
        d.screen_h = (int)s.height / (k > 1 ? k : 1);
    } else {
        d.screen_h = d.kind == OUT_VGA16 ? 480 : 200;
    }
    if (d.kind == OUT_RGB) {
        d.rgb = malloc((size_t)ow * (size_t)oh * 4);
    } else {
        d.idx = malloc((size_t)ow * (size_t)oh);
    }
    if (ow != width) {
        d.xmap = malloc((size_t)ow * sizeof(int));
        if (d.xmap != NULL) {
            for (int x = 0; x < ow; x++) d.xmap[x] = (int)((int64_t)x * width / ow);
        }
    }
    if ((d.rgb == NULL && d.idx == NULL) || (ow != width && d.xmap == NULL)) {
        release();
        zdos->gfx->end();
        return false;
    }
    if (d.kind == OUT_332 || d.kind == OUT_VGA16) {
        fixed_palette();
    } else if (d.kind == OUT_PAL8) {
        uint8_t rgb[256 * 3];
        for (int i = 0; i < 256; i++) {
            rgb[i * 3] = (uint8_t)(d.pal[i] >> 16);
            rgb[i * 3 + 1] = (uint8_t)(d.pal[i] >> 8);
            rgb[i * 3 + 2] = (uint8_t)d.pal[i];
        }
        zdos->gfx->palette(0, 256, rgb);
    }
    d.on = true;
    zdos_input_area(width, height);
    return true;
}

void zdos_display_close(void) {
    window_close();
    if (!d.on) return;
    d.on = false;
    release();
    zdos->gfx->end();
}

void zdos_display_get(zdos_display_info *info) {
    info->width = d.on ? d.w : 0;
    info->height = d.on ? d.h : 0;
    info->out_w = d.on ? d.out_w : 0;
    info->out_h = d.on ? d.out_h : 0;
    info->true_color = d.on && (d.kind == OUT_RGB || d.kind == OUT_WINDOW);
    info->colors = d.on ? d.colors : 0;
    info->windowed = d.on && d.kind == OUT_WINDOW;
}

/* The palette entries nearest black, the pointer's gray and white */
static void find_black_white(void) {
    int best_b = 1 << 30, best_w = -1, best_g = 1 << 30;
    for (int i = 0; i < 256; i++) {
        uint32_t c = d.pal[i];
        int r = (int)((c >> 16) & 255), g = (int)((c >> 8) & 255), b = (int)(c & 255);
        int sum = r + g + b;
        int dist = (r - 123) * (r - 123) + (g - 123) * (g - 123) + (b - 123) * (b - 123);
        if (sum < best_b) best_b = sum, d.black = (uint8_t)i;
        if (sum > best_w) best_w = sum, d.white = (uint8_t)i;
        if (dist < best_g) best_g = dist, d.gray = (uint8_t)i;
    }
}

void zdos_display_palette(int first, int count, const uint8_t *rgb) {
    if (first < 0 || count <= 0 || first >= 256) return;
    if (count > 256 - first) count = 256 - first;
    for (int i = 0; i < count; i++) {
        d.pal[first + i] = (uint32_t)rgb[i * 3] << 16 | (uint32_t)rgb[i * 3 + 1] << 8 | rgb[i * 3 + 2];
    }
    find_black_white();
    if (d.on && d.kind == OUT_PAL8) zdos->gfx->palette((uint32_t)first, (uint32_t)count, rgb);
}

void zdos_display_cursor(int x, int y, bool shown) {
    d.cx = x;
    d.cy = y;
    d.cursor = shown;
    window_cursor(shown);
}

static uint32_t to_rgb(const uint8_t *row, int x, int format) {
    switch (format) {
        case ZDOS_PIXELS_XRGB8888: return ((const uint32_t *)row)[x] & 0xFFFFFF;
        case ZDOS_PIXELS_XBGR8888: {
            uint32_t p = ((const uint32_t *)row)[x];
            return (p & 0xFF) << 16 | (p & 0xFF00) | ((p >> 16) & 0xFF);
        }
        case ZDOS_PIXELS_RGB565: {
            uint32_t p = ((const uint16_t *)row)[x];
            uint32_t r = p >> 11, g = (p >> 5) & 63, b = p & 31;
            return (r << 3 | r >> 2) << 16 | (g << 2 | g >> 4) << 8 | (b << 3 | b >> 2);
        }
        default: return d.pal[row[x]];
    }
}

/* Ordered (4 x 4 Bayer) dithering of one component to levels steps */
static const uint8_t bayer[4][4] = {{0, 8, 2, 10}, {12, 4, 14, 6}, {3, 11, 1, 9}, {15, 7, 13, 5}};

static inline uint32_t dither(uint32_t c, int levels, int t) {
    return (c * (uint32_t)(levels - 1) * 16 + (uint32_t)t * 255 + 128) / 4080;
}

static uint8_t to_index(uint32_t c, int x, int y) {
    int t = bayer[y & 3][x & 3];
    uint32_t r = (c >> 16) & 255, g = (c >> 8) & 255, b = c & 255;
    if (d.kind == OUT_332) return (uint8_t)(dither(r, 8, t) << 5 | dither(g, 8, t) << 2 | dither(b, 4, t));
    return (uint8_t)(dither(r, 2, t) << 3 | dither(g, 4, t) << 1 | dither(b, 2, t));
}

/* ZDOS's pointers, as apps/zdos/gfx.zig draws them (icons/cursor.gif,
   icons/cursorsm.gif): ' ' transparent, '#' black, '+' gray, '.' white
   (Windows': white outlined black); the tip, at the top left, is
   the point. The small one on screens of 480 lines or fewer. */
static const char *const arrow[] = {
    "#                     ", "##                    ", "#.#                   ",
    "#..#                  ", "#...#                 ", "#....#                ",
    "#.....#               ", "#......#              ", "#.......#             ",
    "#........#            ", "#.........#           ", "#..........#          ",
    "#...........#         ", "#........###          ", "#.......#             ",
    "#..##...#             ", "#.# #....#            ", "##   #...#            ",
    "     #....#           ", "      #...#           ", "      #...#           ",
    "       ###            ",
};

static const char *const small_arrow[] = {
    "#               ", "##              ", "#.#             ",
    "#..#            ", "#...#           ", "#....#          ",
    "#.....#         ", "#......#        ", "#.......#       ",
    "#........#      ", "#.....###       ", "#.#...#         ",
    "## #...#        ", "   #...#        ", "    #..#        ",
    "     ##         ",
};

/* A link's hand (icons/pointer.gif, the finger's tip the point) and
   text's I-beam (its middle), as gfx.zig's; on small screens too */
static const char *const hand[] = {
    "                      ", "     ##               ",
    "    #..#              ", "    #..#              ",
    "    #..#              ", "    #..#              ",
    "    #..### ##         ", "    #..#..#..##       ",
    "    #..#..#..#.#      ", "    #..#..#..#..#     ",
    "### #..#..#..#..#     ", "#..##........#..#     ",
    "#...#...........#     ", " #..............#     ",
    "  #.............#     ", "  #.............#     ",
    "   #............#     ", "   #...........#      ",
    "    #..........#      ", "    #..........#      ",
    "     ##########       ", "                      ",
};

static const char *const ibeam[] = {
    "### ###", "#..#..#", "###.###", "  #.#  ", "  #.#  ", "  #.#  ", "  #.#  ",
    "  #.#  ", "  #.#  ", "  #.#  ", "  #.#  ", "  #.#  ", "  #.#  ", "  #.#  ",
    "  #.#  ", "###.###", "#..#..#", "### ###",
};

#define ROWS(a) (int)(sizeof(a) / sizeof(a[0]))

static void draw_cursor(void) {
    bool low_res = d.screen_h <= 480; /* the screen's, not the picture's */
    const char *const *shape = low_res ? small_arrow : arrow;
    int rows = low_res ? ROWS(small_arrow) : ROWS(arrow), hx = 0, hy = 0;
    if (d.shape == ZDOS_POINTER_NONE) return;
    if (d.shape == ZDOS_POINTER_HAND) shape = hand, rows = ROWS(hand), hx = 5, hy = 1;
    if (d.shape == ZDOS_POINTER_TEXT) shape = ibeam, rows = ROWS(ibeam), hx = 3, hy = 9;
    int ox = (int)((int64_t)d.cx * d.out_w / d.w) - hx, oy = (int)((int64_t)d.cy * d.out_h / d.h) - hy;
    /* 0xRRGGBB, or the output's indexes (16 colors: no gray, black) */
    uint32_t black = 0, gray = 0x7B7B7B, white = 0xFFFFFF;
    if (d.kind == OUT_PAL8) black = d.black, gray = d.gray, white = d.white;
    else if (d.kind == OUT_332) black = 0, gray = 3 << 5 | 3 << 2 | 1, white = 255;
    else if (d.kind == OUT_VGA16) black = 0, gray = 0, white = 15;
    for (int r = 0; r < rows; r++) {
        int y = oy + r;
        if (y < 0 || y >= d.out_h) continue;
        for (int c = 0; shape[r][c] != '\0'; c++) {
            int x = ox + c;
            char p = shape[r][c];
            if (x < 0 || x >= d.out_w || p == ' ') continue;
            uint32_t v = p == '#' ? black : p == '+' ? gray : white;
            if (d.rgb != NULL) d.rgb[(size_t)y * d.out_w + x] = v;
            else d.idx[(size_t)y * d.out_w + x] = (uint8_t)v;
        }
    }
}

void zdos_display_present(const void *pixels, int pitch) {
    if (!d.on || pixels == NULL) return;
    if (d.kind == OUT_WINDOW) {
        window_present(pixels, pitch);
        return;
    }
    if (pitch <= 0) pitch = d.w * pixel_size(d.format);
    const uint8_t *src = pixels;
    int w = d.out_w, h = d.out_h;
    bool scaled = d.out_w != d.w || d.out_h != d.h;
    if (d.kind == OUT_RGB && d.format == ZDOS_PIXELS_XRGB8888 && !scaled && !d.cursor && pitch == d.w * 4) {
        zdos->gfx->draw_rgb(pixels); /* ZDOS's own format: shown as it is */
        return;
    }
    for (int y = 0; y < h; y++) {
        const uint8_t *row = src + (size_t)(scaled ? (int)((int64_t)y * d.h / h) : y) * (size_t)pitch;
        if (d.kind == OUT_RGB) {
            uint32_t *out = d.rgb + (size_t)y * w;
            if (!scaled && d.format == ZDOS_PIXELS_XRGB8888) {
                memcpy(out, row, (size_t)w * 4);
            } else {
                for (int x = 0; x < w; x++) out[x] = to_rgb(row, d.xmap ? d.xmap[x] : x, d.format);
            }
        } else {
            uint8_t *out = d.idx + (size_t)y * w;
            if (d.kind == OUT_PAL8) {
                if (!scaled) memcpy(out, row, (size_t)w);
                else for (int x = 0; x < w; x++) out[x] = row[d.xmap ? d.xmap[x] : x];
            } else {
                for (int x = 0; x < w; x++) out[x] = to_index(to_rgb(row, d.xmap ? d.xmap[x] : x, d.format), x, y);
            }
        }
    }
    if (d.cursor) draw_cursor();
    if (d.rgb != NULL) zdos->gfx->draw_rgb(d.rgb);
    else zdos->gfx->draw(d.idx);
}

bool zdos_display_texture(uint32_t texture) {
    if (!d.on || !texture || d.kind != OUT_RGB || d.out_w != d.w || d.out_h != d.h || d.cursor) return false;
    return zdos->gpu->show(0, texture, (const int32_t[4]){0, 0, d.w, d.h}, 0, 0);
}

/* IN A ZWIN WINDOW: the picture kept (0x00RRGGBB) and scaled into the
   window's, centred on black; ZWIN's pointer over it unless the program
   hides its own; F11 full screen and back */

static struct {
    bool tried, connected, on, full, pointer, quit;
    zwin_client c;
    zwin_window win;
    uint32_t *frame;   /* the picture, w x h */
    int ox, oy, ow, oh; /* its place in the window */
    int *xmap;         /* each window column's picture column */
    uint32_t buttons;
    int zoom;          /* the first picture's scale: the one kept */
    int asked_w, asked_h; /* the last size ZDOS_EVENT_RESIZE gave */
    int want;          /* the program's choice (zdos_display_fullscreen):
                          1 full, 0 a window, -1 none (by the size) */
} z = {.want = -1};

/* The picture's place in the window: scaled up by a whole number, or
   shrunk with its shape kept */
static bool place(void) {
    fit(d.w, d.h, z.win.width, z.win.height, true, &z.ow, &z.oh);
    z.ox = (z.win.width - z.ow) / 2;
    z.oy = (z.win.height - z.oh) / 2;
    free(z.xmap);
    z.xmap = malloc((size_t)z.ow * sizeof(int));
    if (z.xmap == NULL) return false;
    for (int x = 0; x < z.ow; x++) z.xmap[x] = (int)((int64_t)x * d.w / z.ow);
    d.out_w = z.ow;
    d.out_h = z.oh;
    return true;
}

/* The kept picture into the window; all: the black around it too */
static void blit(bool all) {
    if (z.win.pixels == NULL || z.xmap == NULL) return;
    if (all) memset(z.win.pixels, 0, (size_t)z.win.width * (size_t)z.win.height * 4);
    for (int y = 0; y < z.oh; y++) {
        const uint32_t *row = z.frame + (size_t)((int64_t)y * d.h / z.oh) * (size_t)d.w;
        uint32_t *out = z.win.pixels + (size_t)(z.oy + y) * (size_t)z.win.width + z.ox;
        for (int x = 0; x < z.ow; x++) out[x] = row[z.xmap[x]];
    }
    if (all) zwin_present(&z.c, &z.win, 0, 0, z.win.width, z.win.height);
    else zwin_present(&z.c, &z.win, z.ox, z.oy, z.ow, z.oh);
}

static void relayout(void) {
    if (place()) blit(true);
}

/* After the window's size changed: the picture size that fills it at
   the first scale, for programs that follow it */
static void suggest(void) {
    int w = z.win.width / z.zoom, h = z.win.height / z.zoom;
    if (w < 1 || h < 1 || (w == d.w && h == d.h) || (w == z.asked_w && h == z.asked_h)) return;
    z.asked_w = w;
    z.asked_h = h;
    zdos_input_feed_resize(w, h);
}

static void full_screen(bool on) {
    if (on == z.full || !zwin_fullscreen(&z.c, &z.win, on)) return;
    z.full = on;
    relayout();
    suggest();
}

/* A window x, y in the picture's pixels, kept inside it */
static void to_picture(int x, int y, int *px, int *py) {
    *px = z.ow > 0 ? (int)((int64_t)(x - z.ox) * d.w / z.ow) : 0;
    *py = z.oh > 0 ? (int)((int64_t)(y - z.oy) * d.h / z.oh) : 0;
    if (*px < 0) *px = 0;
    if (*py < 0) *py = 0;
    if (*px >= d.w) *px = d.w - 1;
    if (*py >= d.h) *py = d.h - 1;
}

/* ZWIN's events as zdos_input's (zdos_input_poll's pump calls it) */
static void window_events(void) {
    zwin_event e;
    while (z.on && zwin_next_event(&z.c, &e)) {
        int px, py;
        switch (e.kind) {
            case ZWIN_KEY_DOWN:
            case ZWIN_KEY_UP:
                /* F11 alone: full screen or back, not the program's;
                   one that chooses its own (SDL 1.2's games: Alt+Enter)
                   gets it as any key: */
                if (e.a == 0x57 && z.want < 0 && !(e.b & (ZDOS_MOD_CTRL | ZDOS_MOD_ALT | ZDOS_MOD_SHIFT))) {
                    if (e.kind == ZWIN_KEY_DOWN) full_screen(!z.full);
                    break;
                }
                zdos_input_feed_key(e.kind == ZWIN_KEY_DOWN, (uint16_t)e.a, (uint16_t)e.b);
                break;
            case ZWIN_CHAR: zdos_input_feed_text(e.a, (uint16_t)e.b); break;
            case ZWIN_MOUSE_MOVE:
                to_picture(e.x, e.y, &px, &py);
                zdos_input_feed_mouse(px, py, z.buttons);
                break;
            case ZWIN_BUTTON_DOWN:
            case ZWIN_BUTTON_UP:
                /* a: 1 left, 2 right, 4 middle, as ZDOS_MOUSE_*: */
                z.buttons = e.kind == ZWIN_BUTTON_DOWN ? z.buttons | e.a : z.buttons & ~e.a;
                to_picture(e.x, e.y, &px, &py);
                zdos_input_feed_mouse(px, py, z.buttons);
                break;
            /* ZWIN's clicks away from the user, zdos_input's toward: */
            case ZWIN_WHEEL: zdos_input_feed_wheel(-(int32_t)e.a); break;
            case ZWIN_SIZE:
                if (zwin_refresh(&z.c, &z.win)) {
                    relayout();
                    suggest();
                }
                break;
            case ZWIN_ACTIVATE:
                /* a game's own full screen left (Alt+Tab): minimized,
                   the desktop shown, as on Windows: */
                if (!e.a && z.full && z.want == 1) zwin_minimize(&z.c, &z.win);
                zdos_input_feed_focus(e.a != 0);
                break;
            case ZWIN_CLOSE:
                if (z.quit) exit(0);
                z.quit = true;
                zdos_input_feed_quit();
                break;
            default: break;
        }
    }
}

/* The window's title: the program's file name, as a tab's */
static void program_title(char *out, size_t size) {
    char path[300];
    size_t n = zdos->programs->program_path(path, sizeof(path) - 1);
    path[n < sizeof(path) ? n : 0] = '\0';
    const char *base = path;
    for (const char *p = path; *p; p++) {
        if (*p == '\\' || *p == '/' || *p == ':') base = p + 1;
    }
    size_t len = strlen(base);
    const char *dot = strrchr(base, '.');
    if (dot != NULL) len = (size_t)(dot - base);
    if (len >= size) len = size - 1;
    memcpy(out, base, len);
    out[len] = '\0';
}

/* In a window when ZWIN runs, unless a full-screen program (a
   space of its own): full screen at once if the picture would
   fill most of the screen anyway (larger ones shrunk), else
   scaled up by a whole number to most of the work area */
static bool window_open(int width, int height, int format) {
    if (!z.tried) {
        z.tried = true;
        z.connected = zdos_program_kind() != ZDOS_PROGRAM_FULLSCREEN && zwin_connect(&z.c);
    }
    if (!z.connected) return false;
    uint32_t *frame = malloc((size_t)width * (size_t)height * 4);
    if (frame == NULL) return false;
    if (!z.on) {
        zwin_reply info;
        if (!zwin_info(&z.c, &info)) {
            free(frame);
            return false;
        }
        int sw = info.width, sh = info.height;
        int aw = info.work[2] - info.work[0], ah = info.work[3] - info.work[1];
        if (aw <= 0 || ah <= 0) aw = sw, ah = sh;
        int fw, fh, ww = width, wh = height;
        fit(width, height, sw, sh, true, &fw, &fh);
        bool full = fw * 100 >= sw * 85 || fh * 100 >= sh * 85;
        for (int k = 2; width * k * 100 <= aw * 85 && height * k * 100 <= ah * 85; k++) ww = width * k, wh = height * k;
        if (ww > aw || wh > ah) fit(width, height, aw, ah, false, &ww, &wh);
        char title[64];
        program_title(title, sizeof(title));
        if (!zwin_create(&z.c, &z.win, title, -1, -1, ww, wh, 0)) {
            free(frame);
            return false;
        }
        zwin_show(&z.c, &z.win, true);
        z.on = true;
        z.full = false;
        z.pointer = true;
        z.quit = false;
        zdos_input_source = window_events;
        if (z.want >= 0) full = z.want == 1;
        if (full && zwin_fullscreen(&z.c, &z.win, true)) z.full = true;
    }
    free(z.frame);
    z.frame = frame;
    memset(z.frame, 0, (size_t)width * (size_t)height * 4);
    release();
    d.w = width;
    d.h = height;
    d.format = format;
    d.kind = OUT_WINDOW;
    d.colors = 0;
    d.screen_h = z.win.height;
    d.on = true;
    bool first = z.zoom == 0;
    relayout();
    if (first) z.zoom = z.ow / width > 1 ? z.ow / width : 1;
    zdos_input_area(width, height);
    return true;
}

void zdos_display_pointer(int shape) {
    if (shape < 0 || shape > ZDOS_POINTER_TEXT) shape = ZDOS_POINTER_ARROW;
    d.shape = shape;
    if (!z.on) return;
    static const uint32_t zwin_of[] = {ZWIN_POINTER_NONE, ZWIN_POINTER_ARROW, ZWIN_POINTER_HAND, ZWIN_POINTER_TEXT};
    zwin_set_pointer(&z.c, zwin_of[shape]);
    z.pointer = shape != ZDOS_POINTER_NONE;
}

void zdos_display_fullscreen(bool on) {
    z.want = on;
    if (z.on) full_screen(on);
}

static void window_close(void) {
    if (!z.on) return;
    zdos_input_source = NULL;
    if (!z.pointer) zwin_show_pointer(&z.c, true);
    zwin_destroy(&z.c, &z.win);
    z.on = false;
    free(z.frame);
    free(z.xmap);
    z.frame = NULL;
    z.xmap = NULL;
    z.zoom = 0;
    z.asked_w = z.asked_h = 0;
    d.on = false;
}

static void window_cursor(bool shown) {
    if (!z.on || shown == z.pointer) return;
    z.pointer = shown;
    zwin_show_pointer(&z.c, shown);
}

static void window_present(const void *pixels, int pitch) {
    if (pitch <= 0) pitch = d.w * pixel_size(d.format);
    const uint8_t *src = pixels;
    for (int y = 0; y < d.h; y++) {
        const uint8_t *row = src + (size_t)y * (size_t)pitch;
        uint32_t *out = z.frame + (size_t)y * (size_t)d.w;
        for (int x = 0; x < d.w; x++) out[x] = to_rgb(row, x, d.format);
    }
    blit(false);
}
