/*
  Simple DirectMedia Layer: the ZDOS video backend. With ZDOS's window
  server (ZWIN) running, windows are ZWIN's (sdk/src/zdos_zwin.h): their
  pictures are SDL's framebuffers, events come from ZWIN; full-screen
  ones ZWIN's full screen. Without ZWIN a window is the SDK's display
  and input glue (sdk/src/zdos_media.h): one in ZDOS's tab, scaled.
  SDL's software renderer draws into them, or OPENGL.ZDL
  (SDL_zdosopengl.c).

  This software is provided 'as-is', under the zlib license (LICENSE.txt in
  SDL's sources).
*/
#include "../../SDL_internal.h"

#ifdef SDL_VIDEO_DRIVER_ZDOS

#include "SDL_video.h"
#include "SDL_mouse.h"
#include "../SDL_sysvideo.h"
#include "../../events/SDL_events_c.h"
#include "../../events/SDL_keyboard_c.h"
#include "../../events/SDL_mouse_c.h"
#include "SDL_zdosopengl.h"

#include "zdos.h"
#include "zdos_media.h"
#include "zdos_zwin.h"

uint16_t zdos_key_to_hid(uint16_t code); /* sdk/src/zdos_input.c */

/* ZWIN's, when it runs */
static zwin_client zwin;
static SDL_bool zwin_on;

typedef struct {
    zwin_window w;
    SDL_bool shown;
    SDL_bool full; /* full screen (ZWIN's picture: the screen) */
} ZDOS_WindowData;

static ZDOS_WindowData *zwinData(SDL_Window *window)
{
    return (ZDOS_WindowData *)window->driverdata;
}

#define ZDOS_SURFACE "_SDL_ZDOSSurface"

static SDL_bool cursor_shown;
static int tab_w, tab_h; /* the open tab's picture */

static void ZDOS_InitMouse(void);

static int ZDOS_VideoInit(_THIS)
{
    zdos_screen_info screen;
    zdos_screen_size sizes[64];
    SDL_DisplayMode mode;
    size_t n, i;

    if (!zdos->gfx->screen(&screen)) {
        return SDL_SetError("No graphics here: %s", zdos_error_message(zdos->programs->last_error()));
    }
    SDL_zero(mode);
    mode.format = SDL_PIXELFORMAT_RGB888;
    mode.w = (int)screen.width;
    mode.h = (int)screen.height;
    /* a full-screen program: a space of its own, as without ZWIN */
    zwin_on = zdos_program_kind() != ZDOS_PROGRAM_FULLSCREEN && zwin_connect(&zwin) ? SDL_TRUE : SDL_FALSE;
    if (SDL_AddBasicVideoDisplay(&mode) < 0) {
        return -1;
    }
    /* The firmware's modes: a picture of any of them is scaled to the screen */
    n = zdos->gfx->modes(sizes, SDL_arraysize(sizes));
    for (i = 0; i < n && i < SDL_arraysize(sizes); i++) {
        mode.w = (int)sizes[i].width;
        mode.h = (int)sizes[i].height;
        SDL_AddDisplayMode(&_this->displays[0], &mode);
    }
    ZDOS_InitMouse();
    return 0;
}

static void ZDOS_VideoQuit(_THIS)
{
    zdos_display_close();
    tab_w = tab_h = 0;
    if (zwin_on) {
        zwin_disconnect(&zwin);
        zwin_on = SDL_FALSE;
    }
}

static int ZDOS_SetDisplayMode(_THIS, SDL_VideoDisplay *display, SDL_DisplayMode *mode)
{
    return 0; /* nothing to switch: the window's picture is scaled */
}

static int ZDOS_CreateWindow(_THIS, SDL_Window *window)
{
    /* In ZWIN a window, full screen too (SDL_ShowWindow makes it so,
       ZDOS_SetWindowFullscreen); without, a full-screen tab: */
    if (zwin_on) {
        ZDOS_WindowData *data = (ZDOS_WindowData *)SDL_calloc(1, sizeof(*data));
        uint32_t flags = ZWIN_HIDDEN;
        int x = SDL_WINDOWPOS_ISUNDEFINED(window->x) || SDL_WINDOWPOS_ISCENTERED(window->x) ? -1 : window->x;
        int y = SDL_WINDOWPOS_ISUNDEFINED(window->y) || SDL_WINDOWPOS_ISCENTERED(window->y) ? -1 : window->y;
        if (!data) {
            return SDL_OutOfMemory();
        }
        if (window->flags & SDL_WINDOW_BORDERLESS) {
            flags |= ZWIN_POPUP;
        }
        if (!(window->flags & SDL_WINDOW_RESIZABLE)) {
            flags |= ZWIN_FIXED | ZWIN_NO_MAXIMIZE;
        }
        if (window->flags & SDL_WINDOW_ALWAYS_ON_TOP) {
            flags |= ZWIN_TOP;
        }
        if (!zwin_create(&zwin, &data->w, window->title, x, y, window->w, window->h, flags)) {
            SDL_free(data);
            return SDL_SetError("ZWIN refused the window");
        }
        window->driverdata = data;
        window->x = data->w.x;
        window->y = data->w.y;
        return 0;
    }
    {
        /* one window in the tab (ZWIN's apart): */
        SDL_Window *other;
        for (other = _this->windows; other; other = other->next) {
            if (other != window && !zwinData(other)) {
                return SDL_SetError("ZDOS shows one full-screen window");
            }
        }
    }
    window->x = 0;
    window->y = 0;
    SDL_SetMouseFocus(window);
    SDL_SetKeyboardFocus(window);
    return 0;
}

static void ZDOS_SetWindowTitle(_THIS, SDL_Window *window)
{
    const char *title = window->title ? window->title : "";
    if (zwinData(window)) {
        zwin_set_title(&zwin, &zwinData(window)->w, title);
    }
    /* a space keeps the program's file name, as other spaces */
}

static void ZDOS_DestroyWindow(_THIS, SDL_Window *window)
{
    ZDOS_WindowData *data = zwinData(window);
    if (data) {
        zwin_destroy(&zwin, &data->w);
        SDL_free(data);
        window->driverdata = NULL;
        return;
    }
    zdos_display_close();
    tab_w = tab_h = 0;
}

static void ZDOS_ShowWindow(_THIS, SDL_Window *window)
{
    if (zwinData(window)) {
        zwin_show(&zwin, &zwinData(window)->w, SDL_TRUE);
    }
}

static void ZDOS_HideWindow(_THIS, SDL_Window *window)
{
    if (zwinData(window)) {
        zwin_show(&zwin, &zwinData(window)->w, SDL_FALSE);
    }
}

static void ZDOS_RaiseWindow(_THIS, SDL_Window *window)
{
    if (zwinData(window)) {
        zwin_activate(&zwin, &zwinData(window)->w);
    }
}

static void ZDOS_SetWindowPosition(_THIS, SDL_Window *window)
{
    ZDOS_WindowData *data = zwinData(window);
    if (data) {
        zwin_move(&zwin, &data->w, window->x, window->y, data->w.width, data->w.height);
    }
}

/* SDL minimizes a real full-screen window that loses the focus
   (Alt+Tab), as on Windows: the desktop shows, the panel brings
   it back */
static void ZDOS_MinimizeWindow(_THIS, SDL_Window *window)
{
    ZDOS_WindowData *data = zwinData(window);
    if (data) {
        zwin_minimize(&zwin, &data->w);
        SDL_SendWindowEvent(window, SDL_WINDOWEVENT_MINIMIZED, 0, 0);
    }
}

static void ZDOS_RestoreWindow(_THIS, SDL_Window *window)
{
    ZDOS_WindowData *data = zwinData(window);
    if (data) {
        zwin_restore(&zwin, &data->w);
    }
}

static void ZDOS_SetWindowSize(_THIS, SDL_Window *window)
{
    ZDOS_WindowData *data = zwinData(window);
    if (data) {
        zwin_move(&zwin, &data->w, data->w.x, data->w.y, window->w, window->h);
    }
}

/* Full screen in ZWIN: the window over the whole screen, no frame,
   over the panel (ZWIN_OP_FULLSCREEN; an older ZWIN: the client area
   moved over the screen). A mode of another size (SDL_WINDOW_FULLSCREEN)
   is drawn in a picture of its own, scaled to the screen. Back: the
   windowed size told to SDL at once (its own resize event uses the
   full screen's). */
static void ZDOS_SetWindowFullscreen(_THIS, SDL_Window *window, SDL_VideoDisplay *display, SDL_bool fullscreen)
{
    ZDOS_WindowData *data = zwinData(window);
    if (!data) {
        return; /* a full-screen tab already */
    }
    if (fullscreen) {
        if (!zwin_fullscreen(&zwin, &data->w, true)) {
            zwin_move(&zwin, &data->w, 0, 0, display->desktop_mode.w, display->desktop_mode.h);
        }
        zwin_activate(&zwin, &data->w);
        data->full = SDL_TRUE;
    } else if (data->full) {
        data->full = SDL_FALSE;
        if (!zwin_fullscreen(&zwin, &data->w, false)) {
            zwin_move(&zwin, &data->w, window->windowed.x, window->windowed.y, window->windowed.w, window->windowed.h);
        }
        SDL_SendWindowEvent(window, SDL_WINDOWEVENT_RESIZED, data->w.width, data->w.height);
    }
}

static void ZDOS_DestroyWindowFramebuffer(_THIS, SDL_Window *window)
{
    SDL_FreeSurface((SDL_Surface *)SDL_SetWindowData(window, ZDOS_SURFACE, NULL));
}

/* A window without ZWIN: a full-screen tab, its mouse where SDL has it
   (SDL's not moved yet: in the middle) */
static int openTab(SDL_Window *window, int w, int h)
{
    SDL_Mouse *mouse = SDL_GetMouse();
    if (w == tab_w && h == tab_h) {
        return 0;
    }
    if (!zdos_display_open(w, h, ZDOS_PIXELS_XRGB8888)) {
        return SDL_SetError("Can't show %dx%d: %s", w, h, zdos_error_message(zdos->programs->last_error()));
    }
    if (!mouse->x && !mouse->y) {
        SDL_SendMouseMotion(window, 0, 0, w / 2, h / 2);
    }
    zdos_input_warp(mouse->x, mouse->y);
    tab_w = w;
    tab_h = h;
    return 0;
}

static int ZDOS_CreateWindowFramebuffer(_THIS, SDL_Window *window, Uint32 *format, void **pixels, int *pitch)
{
    SDL_Surface *surface;
    int w, h;

    if (zwinData(window)) {
        /* ZWIN's picture is the framebuffer when it is SDL's size
           (a window: made so); else (full screen in another mode)
           SDL draws a picture of its own, scaled at Update: */
        ZDOS_WindowData *data = zwinData(window);
        zwin_window *zw = &data->w;
        ZDOS_DestroyWindowFramebuffer(_this, window);
        SDL_GetWindowSizeInPixels(window, &w, &h);
        if ((zw->width != w || zw->height != h) && !data->full) {
            zwin_move(&zwin, zw, zw->x, zw->y, w, h);
        }
        if (zw->width != w || zw->height != h) {
            /* a picture of SDL's size, scaled into ZWIN's (Update): */
            surface = SDL_CreateRGBSurfaceWithFormat(0, w, h, 0, SDL_PIXELFORMAT_RGB888);
            if (!surface) {
                return -1;
            }
            SDL_SetWindowData(window, ZDOS_SURFACE, surface);
            *format = SDL_PIXELFORMAT_RGB888;
            *pixels = surface->pixels;
            *pitch = surface->pitch;
            return 0;
        }
        *format = SDL_PIXELFORMAT_RGB888;
        *pixels = zw->pixels;
        *pitch = zw->width * 4;
        return 0;
    }

    ZDOS_DestroyWindowFramebuffer(_this, window);
    SDL_GetWindowSizeInPixels(window, &w, &h);
    if (openTab(window, w, h) < 0) {
        return -1;
    }
    surface = SDL_CreateRGBSurfaceWithFormat(0, w, h, 0, SDL_PIXELFORMAT_RGB888);
    if (!surface) {
        return -1;
    }
    SDL_SetWindowData(window, ZDOS_SURFACE, surface);
    *format = SDL_PIXELFORMAT_RGB888;
    *pixels = surface->pixels;
    *pitch = surface->pitch;
    return 0;
}

/* SDL's picture into ZWIN's: as large as fits, its proportions kept,
   black around (nearest pixels) */
static void scaleInto(zwin_window *zw, const SDL_Surface *from)
{
    int W = zw->width, H = zw->height, w = from->w, h = from->h;
    int dw, dh, ox, oy, x, y;
    if (W <= 0 || H <= 0 || w <= 0 || h <= 0) {
        return;
    }
    if ((Sint64)W * h <= (Sint64)H * w) {
        dw = W;
        dh = (int)((Sint64)h * W / w);
    } else {
        dh = H;
        dw = (int)((Sint64)w * H / h);
    }
    if (dw < 1) dw = 1;
    if (dh < 1) dh = 1;
    ox = (W - dw) / 2;
    oy = (H - dh) / 2;
    for (y = 0; y < H; y++) {
        Uint32 *out = zw->pixels + (size_t)y * W;
        if (y < oy || y >= oy + dh) {
            SDL_memset4(out, 0, W);
            continue;
        }
        {
            const Uint32 *in = (const Uint32 *)((const Uint8 *)from->pixels + (size_t)((Sint64)(y - oy) * h / dh) * from->pitch);
            SDL_memset4(out, 0, ox);
            for (x = 0; x < dw; x++) {
                out[ox + x] = in[(Sint64)x * w / dw];
            }
            SDL_memset4(out + ox + dw, 0, W - ox - dw);
        }
    }
}

static void placeCursor(void)
{
    SDL_Mouse *mouse = SDL_GetMouse();
    zdos_display_cursor(mouse->x, mouse->y, cursor_shown && !mouse->relative_mode);
}

SDL_bool ZDOS_ShowTexture(SDL_Window *window, Uint32 texture, int w, int h)
{
    if (zwinData(window)) {
        return zwin_picture(&zwin, &zwinData(window)->w, texture, w, h) ? SDL_TRUE : SDL_FALSE;
    }
    if (openTab(window, w, h) < 0) {
        return SDL_FALSE;
    }
    placeCursor();
    return zdos_display_texture(texture) ? SDL_TRUE : SDL_FALSE;
}

int ZDOS_ShowPixels(SDL_Window *window, void *pixels, int w, int h)
{
    if (zwinData(window)) {
        zwin_window *zw = &zwinData(window)->w;
        if (zw->width == w && zw->height == h) {
            SDL_memcpy(zw->pixels, pixels, (size_t)w * h * 4);
        } else {
            SDL_Surface *from = SDL_CreateRGBSurfaceWithFormatFrom(pixels, w, h, 0, w * 4, SDL_PIXELFORMAT_RGB888);
            if (!from) {
                return -1;
            }
            scaleInto(zw, from);
            SDL_FreeSurface(from);
        }
        zwin_present(&zwin, zw, 0, 0, zw->width, zw->height);
        return 0;
    }
    if (openTab(window, w, h) < 0) {
        return -1;
    }
    placeCursor();
    zdos_display_present(pixels, w * 4);
    return 0;
}

static int ZDOS_UpdateWindowFramebuffer(_THIS, SDL_Window *window, const SDL_Rect *rects, int numrects)
{
    SDL_Surface *surface = (SDL_Surface *)SDL_GetWindowData(window, ZDOS_SURFACE);
    int i;

    if (zwinData(window)) {
        zwin_window *zw = &zwinData(window)->w;
        if (surface) {
            scaleInto(zw, surface);
            zwin_present(&zwin, zw, 0, 0, zw->width, zw->height);
            return 0;
        }
        for (i = 0; i < numrects; i++) {
            zwin_present(&zwin, zw, rects[i].x, rects[i].y, rects[i].w, rects[i].h);
        }
        return 0;
    }
    if (!surface) {
        return SDL_SetError("No framebuffer for the window");
    }
    placeCursor();
    zdos_display_present(surface->pixels, surface->pitch);
    return 0;
}

/* MOUSE: full screen, ZDOS draws no pointer, the glue draws it; in
   ZWIN's windows ZWIN does (ZWIN_OP_POINTER: none). A cursor's
   driverdata: ZWIN's shape (1 the arrow, programs' own pictures too) */

static SDL_Cursor *ZDOS_CreateCursor(SDL_Surface *surface, int hot_x, int hot_y)
{
    SDL_Cursor *cursor = (SDL_Cursor *)SDL_calloc(1, sizeof(*cursor));
    if (!cursor) {
        SDL_OutOfMemory();
        return NULL;
    }
    cursor->driverdata = (void *)(uintptr_t)ZWIN_POINTER_ARROW;
    return cursor;
}

/* ZWIN's of the system's: the I-beam, the hand, resizing's */
static SDL_Cursor *ZDOS_CreateSystemCursor(SDL_SystemCursor id)
{
    SDL_Cursor *cursor = ZDOS_CreateCursor(NULL, 0, 0);
    uintptr_t shape;
    switch (id) {
    case SDL_SYSTEM_CURSOR_IBEAM: shape = ZWIN_POINTER_TEXT; break;
    case SDL_SYSTEM_CURSOR_HAND: shape = ZWIN_POINTER_HAND; break;
    case SDL_SYSTEM_CURSOR_SIZEWE: shape = 2; break;
    case SDL_SYSTEM_CURSOR_SIZENS: shape = 3; break;
    case SDL_SYSTEM_CURSOR_SIZENWSE: shape = 4; break;
    case SDL_SYSTEM_CURSOR_SIZENESW: shape = 5; break;
    default: shape = ZWIN_POINTER_ARROW; break;
    }
    if (cursor) {
        cursor->driverdata = (void *)shape;
    }
    return cursor;
}

static int ZDOS_ShowCursor(SDL_Cursor *cursor)
{
    uintptr_t shape = cursor ? (uintptr_t)cursor->driverdata : ZWIN_POINTER_NONE;
    cursor_shown = cursor != NULL;
    /* in ZWIN's windows ZWIN draws it (none there while hidden): */
    if (zwin_on) {
        zwin_set_pointer(&zwin, (uint32_t)shape);
    } else {
        /* a tab's: the glue's hand and I-beam, else its arrow */
        zdos_display_pointer(shape == ZWIN_POINTER_HAND ? ZDOS_POINTER_HAND : shape == ZWIN_POINTER_TEXT ? ZDOS_POINTER_TEXT : ZDOS_POINTER_ARROW);
    }
    return 0;
}

static void ZDOS_FreeCursor(SDL_Cursor *cursor)
{
    SDL_free(cursor);
}

static void ZDOS_WarpMouse(SDL_Window *window, int x, int y)
{
    if (zwinData(window)) {
        zwin_move_pointer(&zwin, &zwinData(window)->w, x, y);
    } else {
        zdos_input_warp(x, y);
    }
    SDL_SendMouseMotion(window, 0, 0, x, y);
}

static int ZDOS_SetRelativeMouseMode(SDL_bool enabled)
{
    /* in ZWIN its raw movement, the pointer held in the window; a
       tab gets movements anyway */
    if (zwin_on) {
        zwin_raw_mouse(&zwin, enabled ? 3 : 0);
    }
    return 0;
}

static void ZDOS_InitMouse(void)
{
    SDL_Mouse *mouse = SDL_GetMouse();

    mouse->CreateCursor = ZDOS_CreateCursor;
    mouse->CreateSystemCursor = ZDOS_CreateSystemCursor;
    mouse->ShowCursor = ZDOS_ShowCursor;
    mouse->FreeCursor = ZDOS_FreeCursor;
    mouse->WarpMouse = ZDOS_WarpMouse;
    mouse->SetRelativeMouseMode = ZDOS_SetRelativeMouseMode;
    SDL_SetDefaultCursor(ZDOS_CreateCursor(NULL, 0, 0));
}

static SDL_Window *zwinWindow(_THIS, uint32_t id)
{
    SDL_Window *window;
    for (window = _this->windows; window; window = window->next) {
        if (zwinData(window) && zwinData(window)->w.id == id) {
            return window;
        }
    }
    return NULL;
}

static void utf8(Uint32 c, char *out)
{
    if (c < 0x80) {
        out[0] = (char)c, out[1] = 0;
    } else if (c < 0x800) {
        out[0] = (char)(0xC0 | c >> 6), out[1] = (char)(0x80 | (c & 0x3F)), out[2] = 0;
    } else if (c < 0x10000) {
        out[0] = (char)(0xE0 | c >> 12), out[1] = (char)(0x80 | (c >> 6 & 0x3F)), out[2] = (char)(0x80 | (c & 0x3F)), out[3] = 0;
    } else {
        out[0] = (char)(0xF0 | c >> 18), out[1] = (char)(0x80 | (c >> 12 & 0x3F)), out[2] = (char)(0x80 | (c >> 6 & 0x3F)), out[3] = (char)(0x80 | (c & 0x3F)), out[4] = 0;
    }
}

static void ZDOS_PumpZwin(_THIS)
{
    zwin_event e;
    char text[5];
    Uint8 button;

    while (zwin_next_event(&zwin, &e)) {
        SDL_Window *window = zwinWindow(_this, e.window);
        if (!window) {
            continue;
        }
        switch (e.kind) {
        case ZWIN_MOUSE_MOVE:
            SDL_SetMouseFocus(window);
            if (!SDL_GetMouse()->relative_mode) {
                SDL_SendMouseMotion(window, 0, 0, e.x, e.y);
            }
            break;
        case ZWIN_RAW_MOUSE:
            if (SDL_GetMouse()->relative_mode && (e.x || e.y)) {
                SDL_SendMouseMotion(window, 0, 1, e.x, e.y);
            }
            break;
        case ZWIN_MOUSE_LEAVE:
            SDL_SetMouseFocus(NULL);
            break;
        case ZWIN_BUTTON_DOWN:
        case ZWIN_BUTTON_UP:
            button = e.a == 1 ? SDL_BUTTON_LEFT : e.a == 2 ? SDL_BUTTON_RIGHT : SDL_BUTTON_MIDDLE;
            SDL_SendMouseButton(window, 0, e.kind == ZWIN_BUTTON_DOWN ? SDL_PRESSED : SDL_RELEASED, button);
            break;
        case ZWIN_WHEEL:
            SDL_SendMouseWheel(window, 0, 0.0f, (float)(int32_t)e.a, SDL_MOUSEWHEEL_NORMAL);
            break;
        case ZWIN_KEY_DOWN:
        case ZWIN_KEY_UP:
            SDL_SendKeyboardKey(e.kind == ZWIN_KEY_DOWN ? SDL_PRESSED : SDL_RELEASED, (SDL_Scancode)zdos_key_to_hid((uint16_t)e.a));
            break;
        case ZWIN_CHAR:
            if (e.a >= 0x20 && SDL_EventState(SDL_TEXTINPUT, SDL_QUERY)) {
                utf8(e.a, text);
                SDL_SendKeyboardText(text);
            }
            break;
        case ZWIN_SIZE: {
            Uint32 *was = zwinData(window)->w.pixels;
            zwin_refresh(&zwin, &zwinData(window)->w);
            /* full screen: SDL keeps its size (its mode), scaled; a new
               picture all the same: SDL's surface made again: */
            if (!zwinData(window)->full) {
                SDL_SendWindowEvent(window, SDL_WINDOWEVENT_RESIZED, e.x, e.y);
            } else if (zwinData(window)->w.pixels != was) {
                SDL_OnWindowResized(window);
            }
            break;
        }
        case ZWIN_CLOSE:
            SDL_SendWindowEvent(window, SDL_WINDOWEVENT_CLOSE, 0, 0);
            break;
        case ZWIN_ACTIVATE:
            if (e.a) {
                /* brought back from minimized (the panel, Alt+Tab): */
                if (window->flags & SDL_WINDOW_MINIMIZED) {
                    SDL_SendWindowEvent(window, SDL_WINDOWEVENT_RESTORED, 0, 0);
                }
                SDL_SetKeyboardFocus(window);
            } else if (SDL_GetKeyboardFocus() == window) {
                SDL_SetKeyboardFocus(NULL);
            }
            break;
        }
    }
}

static void ZDOS_PumpEvents(_THIS)
{
    SDL_Window *window = _this->windows;
    if (zwin_on) {
        ZDOS_PumpZwin(_this);
        /* a full-screen window's tab, if there is one: */
        for (window = _this->windows; window && zwinData(window); window = window->next) {
        }
        if (!window) {
            return;
        }
    }
    SDL_Mouse *mouse = SDL_GetMouse();
    zdos_input_event e;
    Uint8 button;

    while (zdos_input_poll(&e)) {
        if (!window && e.type >= ZDOS_EVENT_MOUSE_MOTION) {
            continue; /* no window for the mouse and focus */
        }
        switch (e.type) {
        case ZDOS_EVENT_KEY_DOWN:
        case ZDOS_EVENT_KEY_UP:
            SDL_ToggleModState(KMOD_CAPS, (e.mods & ZDOS_MOD_CAPS_LOCK) ? SDL_TRUE : SDL_FALSE);
            SDL_ToggleModState(KMOD_NUM, (e.mods & ZDOS_MOD_NUM_LOCK) ? SDL_TRUE : SDL_FALSE);
            SDL_SendKeyboardKey(e.type == ZDOS_EVENT_KEY_DOWN ? SDL_PRESSED : SDL_RELEASED, (SDL_Scancode)e.scancode);
            break;
        case ZDOS_EVENT_TEXT:
            SDL_SendKeyboardText(e.text);
            break;
        case ZDOS_EVENT_MOUSE_MOTION:
            if (mouse->relative_mode) {
                SDL_SendMouseMotion(window, 0, 1, e.dx, e.dy);
            } else {
                SDL_SendMouseMotion(window, 0, 0, e.x, e.y);
            }
            break;
        case ZDOS_EVENT_MOUSE_DOWN:
        case ZDOS_EVENT_MOUSE_UP:
            button = e.button == ZDOS_MOUSE_LEFT ? SDL_BUTTON_LEFT : e.button == ZDOS_MOUSE_RIGHT ? SDL_BUTTON_RIGHT : SDL_BUTTON_MIDDLE;
            SDL_SendMouseButton(window, 0, e.type == ZDOS_EVENT_MOUSE_DOWN ? SDL_PRESSED : SDL_RELEASED, button);
            break;
        case ZDOS_EVENT_MOUSE_WHEEL:
            SDL_SendMouseWheel(window, 0, 0.0f, (float)-e.dy, SDL_MOUSEWHEEL_NORMAL); /* SDL's up is away from the user */
            break;
        case ZDOS_EVENT_FOCUS_GAINED: /* the tab in front again (Alt+Tab) */
            SDL_SendWindowEvent(window, SDL_WINDOWEVENT_RESTORED, 0, 0);
            SDL_SetKeyboardFocus(window);
            SDL_SetMouseFocus(window);
            break;
        case ZDOS_EVENT_FOCUS_LOST:
            SDL_SetKeyboardFocus(NULL);
            SDL_SetMouseFocus(NULL);
            SDL_SendWindowEvent(window, SDL_WINDOWEVENT_MINIMIZED, 0, 0);
            break;
        }
    }
}

static void ZDOS_StartTextInput(_THIS)
{
    zdos_input_text(SDL_TRUE);
}

static void ZDOS_StopTextInput(_THIS)
{
    zdos_input_text(SDL_FALSE);
}

/* CLIPBOARD: ZWIN's, shared with every program; without ZWIN
   SDL's own, in this program only */

static int ZDOS_SetClipboardText(_THIS, const char *text)
{
    if (!zwin_on) {
        SDL_free(_this->clipboard_text);
        _this->clipboard_text = SDL_strdup(text);
        return 0;
    }
    return zwin_clip_set(&zwin, text, SDL_strlen(text)) ? 0 : SDL_SetError("ZWIN refused the clipboard");
}

static char *ZDOS_GetClipboardText(_THIS)
{
    if (!zwin_on) {
        return SDL_strdup(_this->clipboard_text ? _this->clipboard_text : "");
    }
    /* its length first, then all of it: */
    char one;
    size_t n = zwin_clip_get(&zwin, &one, 0);
    char *text = (char *)SDL_malloc(n + 1);
    if (!text) {
        SDL_OutOfMemory();
        return NULL;
    }
    size_t got = n > 0 ? zwin_clip_get(&zwin, text, n) : 0;
    text[got < n ? got : n] = '\0';
    return text;
}

static SDL_bool ZDOS_HasClipboardText(_THIS)
{
    if (!zwin_on) {
        return _this->clipboard_text && _this->clipboard_text[0] ? SDL_TRUE : SDL_FALSE;
    }
    char one;
    return zwin_clip_get(&zwin, &one, 0) > 0 ? SDL_TRUE : SDL_FALSE;
}

static void ZDOS_DeleteDevice(SDL_VideoDevice *device)
{
    SDL_free(device);
}

static SDL_VideoDevice *ZDOS_CreateDevice(void)
{
    SDL_VideoDevice *device = (SDL_VideoDevice *)SDL_calloc(1, sizeof(SDL_VideoDevice));

    if (!device) {
        SDL_OutOfMemory();
        return NULL;
    }
    device->VideoInit = ZDOS_VideoInit;
    device->VideoQuit = ZDOS_VideoQuit;
    device->SetDisplayMode = ZDOS_SetDisplayMode;
    device->CreateSDLWindow = ZDOS_CreateWindow;
    device->SetWindowTitle = ZDOS_SetWindowTitle;
    device->ShowWindow = ZDOS_ShowWindow;
    device->HideWindow = ZDOS_HideWindow;
    device->RaiseWindow = ZDOS_RaiseWindow;
    device->MinimizeWindow = ZDOS_MinimizeWindow;
    device->RestoreWindow = ZDOS_RestoreWindow;
    device->SetWindowPosition = ZDOS_SetWindowPosition;
    device->SetWindowSize = ZDOS_SetWindowSize;
    device->SetWindowFullscreen = ZDOS_SetWindowFullscreen;
    device->DestroyWindow = ZDOS_DestroyWindow;
    device->CreateWindowFramebuffer = ZDOS_CreateWindowFramebuffer;
    device->UpdateWindowFramebuffer = ZDOS_UpdateWindowFramebuffer;
    device->DestroyWindowFramebuffer = ZDOS_DestroyWindowFramebuffer;
    device->GL_LoadLibrary = ZDOS_GL_LoadLibrary;
    device->GL_GetProcAddress = ZDOS_GL_GetProcAddress;
    device->GL_UnloadLibrary = ZDOS_GL_UnloadLibrary;
    device->GL_CreateContext = ZDOS_GL_CreateContext;
    device->GL_MakeCurrent = ZDOS_GL_MakeCurrent;
    device->GL_SetSwapInterval = ZDOS_GL_SetSwapInterval;
    device->GL_GetSwapInterval = ZDOS_GL_GetSwapInterval;
    device->GL_SwapWindow = ZDOS_GL_SwapWindow;
    device->GL_DeleteContext = ZDOS_GL_DeleteContext;
    device->PumpEvents = ZDOS_PumpEvents;
    device->StartTextInput = ZDOS_StartTextInput;
    device->StopTextInput = ZDOS_StopTextInput;
    device->SetClipboardText = ZDOS_SetClipboardText;
    device->GetClipboardText = ZDOS_GetClipboardText;
    device->HasClipboardText = ZDOS_HasClipboardText;
    device->free = ZDOS_DeleteDevice;
    /* A tab going behind is "minimized"; fullscreen stays as it is */
    device->quirk_flags = VIDEO_DEVICE_QUIRK_DISABLE_UNSET_FULLSCREEN_ON_MINIMIZE;

    return device;
}

VideoBootStrap ZDOS_bootstrap = {
    "zdos", "ZDOS video driver",
    ZDOS_CreateDevice,
    NULL /* no message boxes */
};

#endif /* SDL_VIDEO_DRIVER_ZDOS */
