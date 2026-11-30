/* SDL 3's names on ZDOS's SDL 2: what Lite XL uses of them, as macros
 * where SDL 2 has the same call and as sdl3-shim.c's where it differs
 * (events, pixel formats, folders). No renderer (software surface). */
#ifndef LITE_SDL3_SHIM_H
#define LITE_SDL3_SHIM_H

#include <stdbool.h>
#include <stdint.h>
#include <SDL2/SDL.h>

/* PIXEL FORMATS: SDL 3's enum is SDL 2's Uint32; a surface's format
   stays SDL 2's struct, read through SDL_GetPixelFormatDetails */

typedef struct {
    Uint32 format;
    Uint8 bits_per_pixel, bytes_per_pixel;
    Uint32 Rmask, Gmask, Bmask, Amask;
    Uint8 Rshift, Gshift, Bshift, Ashift;
} SDL_PixelFormatDetails;

const SDL_PixelFormatDetails *lite_GetPixelFormatDetails(const SDL_PixelFormat *f);
#define SDL_GetPixelFormatDetails lite_GetPixelFormatDetails
#define SDL_PixelFormat Uint32

#define SDL_GetPixelFormatForMasks SDL_MasksToPixelFormatEnum

/* SURFACES */

#define SDL_CreateSurface(w, h, f) \
    SDL_CreateRGBSurfaceWithFormat(0, w, h, SDL_BITSPERPIXEL(f), f)
#define SDL_CreateSurfaceFrom(w, h, f, pixels, pitch) \
    SDL_CreateRGBSurfaceWithFormatFrom(pixels, w, h, SDL_BITSPERPIXEL(f), pitch, f)
#define SDL_DestroySurface SDL_FreeSurface
#define SDL_MapSurfaceRGB(s, r, g, b) SDL_MapRGB((s)->format, r, g, b)
#define SDL_MapSurfaceRGBA(s, r, g, b, a) SDL_MapRGBA((s)->format, r, g, b, a)
#define SDL_FillSurfaceRect SDL_FillRect
#define SDL_GetSurfaceClipRect SDL_GetClipRect
#define SDL_SetSurfaceClipRect SDL_SetClipRect
#define SDL_GetRectIntersection SDL_IntersectRect
#define SDL_SCALEMODE_LINEAR 1
#define SDL_BlitSurfaceScaled(s, sr, d, dr, mode) SDL_BlitScaled(s, sr, d, dr)

/* Properties: only a surface's one pointer ("metric"), in its
   userdata; NULL deletes it, as SDL 3's */
typedef SDL_Surface *SDL_PropertiesID;
#define SDL_GetSurfaceProperties(s) (s)
#define SDL_HasProperty(id, name) ((id)->userdata != NULL)
#define SDL_GetPointerProperty(id, name, def) \
    ((id)->userdata ? (id)->userdata : (def))
#define SDL_SetPointerProperty(id, name, v) ((id)->userdata = (v), true)

/* FILES */

typedef SDL_RWops SDL_IOStream;
#define SDL_IOFromFile SDL_RWFromFile
#define SDL_IO_SEEK_SET RW_SEEK_SET
#define SDL_SeekIO SDL_RWseek
#define SDL_ReadIO(f, buf, n) SDL_RWread(f, buf, 1, n)
#define SDL_CloseIO SDL_RWclose
#define SDL_GetIOSize SDL_RWsize

typedef enum { SDL_ENUM_CONTINUE, SDL_ENUM_SUCCESS, SDL_ENUM_FAILURE } SDL_EnumerationResult;
typedef SDL_EnumerationResult (*SDL_EnumerateDirectoryCallback)(void *userdata,
    const char *dirname, const char *fname);
bool lite_EnumerateDirectory(const char *path, SDL_EnumerateDirectoryCallback cb, void *userdata);
bool lite_RemovePath(const char *path);
#define SDL_EnumerateDirectory lite_EnumerateDirectory
#define SDL_RemovePath lite_RemovePath

/* START, WINDOW (SDL 3's calls give true when they worked) */

#define SDL_Init(flags) (SDL_Init(flags) == 0)
#define SDL_SetAppMetadata(name, version, id) true
#define SDL_HINT_IME_IMPLEMENTED_UI "SDL_IME_IMPLEMENTED_UI"
#define SDL_WINDOW_HIGH_PIXEL_DENSITY SDL_WINDOW_ALLOW_HIGHDPI
#define SDL_CreateWindow(title, w, h, flags) \
    SDL_CreateWindow(title, SDL_WINDOWPOS_UNDEFINED, SDL_WINDOWPOS_UNDEFINED, w, h, flags)
#define SDL_GetPrimaryDisplay() 0
const SDL_DisplayMode *lite_GetCurrentDisplayMode(int display);
#define SDL_GetCurrentDisplayMode lite_GetCurrentDisplayMode
#define SDL_SetWindowFullscreen(w, on) \
    SDL_SetWindowFullscreen(w, (on) ? SDL_WINDOW_FULLSCREEN_DESKTOP : 0)
#define SDL_StartTextInput(w) SDL_StartTextInput()
#define SDL_SetTextInputArea(w, rect, cursor) SDL_SetTextInputRect(rect)
#define SDL_ClearComposition(w) SDL_ClearComposition()

/* MOUSE, KEYS, CURSORS */

bool lite_GetMouseState(float *x, float *y);
#define SDL_GetMouseState lite_GetMouseState
#define SDL_KMOD_NUM KMOD_NUM
#define SDL_KMOD_GUI KMOD_GUI
#define SDL_SYSTEM_CURSOR_DEFAULT SDL_SYSTEM_CURSOR_ARROW
#define SDL_SYSTEM_CURSOR_TEXT SDL_SYSTEM_CURSOR_IBEAM
#define SDL_SYSTEM_CURSOR_EW_RESIZE SDL_SYSTEM_CURSOR_SIZEWE
#define SDL_SYSTEM_CURSOR_NS_RESIZE SDL_SYSTEM_CURSOR_SIZENS
#define SDL_SYSTEM_CURSOR_POINTER SDL_SYSTEM_CURSOR_HAND

/* THREADS */

#define SDL_Mutex SDL_mutex
#define SDL_Condition SDL_cond
#define SDL_CreateCondition SDL_CreateCond
#define SDL_DestroyCondition SDL_DestroyCond
#define SDL_SignalCondition SDL_CondSignal
#define SDL_WaitCondition SDL_CondWait

/* EVENTS: SDL 3's flat ones; SDL 2's window events as 0x7000 + their
   kind, user events (SDL_RegisterEvents) as they are */

#define LITE_WINDOW_EVENT 0x7000
enum {
    SDL_EVENT_QUIT = SDL_QUIT,
    SDL_EVENT_KEY_DOWN = SDL_KEYDOWN,
    SDL_EVENT_KEY_UP = SDL_KEYUP,
    SDL_EVENT_TEXT_INPUT = SDL_TEXTINPUT,
    SDL_EVENT_TEXT_EDITING = SDL_TEXTEDITING,
    SDL_EVENT_MOUSE_MOTION = SDL_MOUSEMOTION,
    SDL_EVENT_MOUSE_BUTTON_DOWN = SDL_MOUSEBUTTONDOWN,
    SDL_EVENT_MOUSE_BUTTON_UP = SDL_MOUSEBUTTONUP,
    SDL_EVENT_MOUSE_WHEEL = SDL_MOUSEWHEEL,
    SDL_EVENT_FINGER_DOWN = SDL_FINGERDOWN,
    SDL_EVENT_FINGER_UP = SDL_FINGERUP,
    SDL_EVENT_FINGER_MOTION = SDL_FINGERMOTION,
    SDL_EVENT_DROP_FILE = SDL_DROPFILE,
    SDL_EVENT_WILL_ENTER_FOREGROUND = SDL_APP_WILLENTERFOREGROUND,
    SDL_EVENT_DID_ENTER_FOREGROUND = SDL_APP_DIDENTERFOREGROUND,
    SDL_EVENT_WILL_ENTER_BACKGROUND = SDL_APP_WILLENTERBACKGROUND,
    SDL_EVENT_DID_ENTER_BACKGROUND = SDL_APP_DIDENTERBACKGROUND,
    SDL_EVENT_WINDOW_RESIZED = LITE_WINDOW_EVENT + SDL_WINDOWEVENT_RESIZED,
    SDL_EVENT_WINDOW_PIXEL_SIZE_CHANGED = LITE_WINDOW_EVENT + SDL_WINDOWEVENT_SIZE_CHANGED,
    SDL_EVENT_WINDOW_EXPOSED = LITE_WINDOW_EVENT + SDL_WINDOWEVENT_EXPOSED,
    SDL_EVENT_WINDOW_MINIMIZED = LITE_WINDOW_EVENT + SDL_WINDOWEVENT_MINIMIZED,
    SDL_EVENT_WINDOW_MAXIMIZED = LITE_WINDOW_EVENT + SDL_WINDOWEVENT_MAXIMIZED,
    SDL_EVENT_WINDOW_RESTORED = LITE_WINDOW_EVENT + SDL_WINDOWEVENT_RESTORED,
    SDL_EVENT_WINDOW_MOUSE_LEAVE = LITE_WINDOW_EVENT + SDL_WINDOWEVENT_LEAVE,
    SDL_EVENT_WINDOW_FOCUS_LOST = LITE_WINDOW_EVENT + SDL_WINDOWEVENT_FOCUS_LOST,
    SDL_EVENT_WINDOW_FOCUS_GAINED = LITE_WINDOW_EVENT + SDL_WINDOWEVENT_FOCUS_GAINED,
    SDL_EVENT_WINDOW_DISPLAY_SCALE_CHANGED = LITE_WINDOW_EVENT + SDL_WINDOWEVENT_DISPLAY_CHANGED,
};

typedef union {
    Uint32 type;
    struct { Uint32 type; Sint32 data1, data2; } window;
    struct { Uint32 type; SDL_Scancode scancode; SDL_Keycode key; Uint16 mod; } key;
    struct { Uint32 type; const char *text; } text;
    struct { Uint32 type; const char *text; Sint32 start, length; } edit;
    struct { Uint32 type; Uint8 button, clicks; float x, y; } button;
    struct { Uint32 type; float x, y, xrel, yrel; } motion;
    struct { Uint32 type; float x, y; } wheel;
    struct { Uint32 type; SDL_FingerID fingerID; float x, y, dx, dy; } tfinger;
    struct { Uint32 type; const char *data; } drop;
} lite_Event;

bool lite_PollEvent(lite_Event *e);
int lite_PeepEvents(lite_Event *e, int n, SDL_eventaction action, Uint32 lo, Uint32 hi);
bool lite_PushEvent(lite_Event *e);
Uint32 lite_Sdl2Type(Uint32 type);
#define SDL_Event lite_Event
#define SDL_PollEvent lite_PollEvent
#define SDL_PeepEvents lite_PeepEvents
#define SDL_PushEvent lite_PushEvent
#define SDL_FlushEvent(type) SDL_FlushEvent(lite_Sdl2Type(type))
#define SDL_SetEventEnabled(type, on) \
    ((void)SDL_EventState(lite_Sdl2Type(type), (on) ? SDL_ENABLE : SDL_DISABLE))

#endif
