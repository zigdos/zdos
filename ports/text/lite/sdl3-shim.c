/* SDL 3's calls Lite XL makes that SDL 2 has otherwise (SDL3/SDL.h):
 * events into SDL 3's shape, pixel formats, folders. */
#include <SDL3/SDL.h>
#include <dirent.h>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

/* SDL 2's own names here: */
#undef SDL_Event
#undef SDL_PixelFormat
#undef SDL_PollEvent
#undef SDL_PeepEvents
#undef SDL_PushEvent
#undef SDL_GetCurrentDisplayMode
#undef SDL_GetMouseState

/* PIXEL FORMATS: by SDL 2's format, kept */

const SDL_PixelFormatDetails *lite_GetPixelFormatDetails(const SDL_PixelFormat *f)
{
    static SDL_PixelFormatDetails known[16];
    static int count;
    for (int i = 0; i < count; i++) {
        if (known[i].format == f->format) return &known[i];
    }
    SDL_PixelFormatDetails d = {
        f->format, f->BitsPerPixel, f->BytesPerPixel,
        f->Rmask, f->Gmask, f->Bmask, f->Amask,
        f->Rshift, f->Gshift, f->Bshift, f->Ashift,
    };
    if (count == 16) count = 0; /* more formats than Lite uses: reuse */
    known[count] = d;
    return &known[count++];
}

/* FOLDERS */

bool lite_EnumerateDirectory(const char *path, SDL_EnumerateDirectoryCallback cb, void *userdata)
{
    DIR *d = opendir(path);
    if (!d) {
        SDL_SetError("%s: %s", path, strerror(errno));
        return false;
    }
    bool ok = true;
    struct dirent *e;
    while ((e = readdir(d)) != NULL) {
        if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
        SDL_EnumerationResult r = cb(userdata, path, e->d_name);
        if (r != SDL_ENUM_CONTINUE) {
            ok = r == SDL_ENUM_SUCCESS;
            break;
        }
    }
    closedir(d);
    return ok;
}

/* A file, or an empty folder */
bool lite_RemovePath(const char *path)
{
    if (rmdir(path) == 0 || remove(path) == 0) return true;
    SDL_SetError("%s: %s", path, strerror(errno));
    return false;
}

/* DISPLAY, MOUSE */

const SDL_DisplayMode *lite_GetCurrentDisplayMode(int display)
{
    static SDL_DisplayMode mode;
    return SDL_GetCurrentDisplayMode(display, &mode) == 0 ? &mode : NULL;
}

bool lite_GetMouseState(float *x, float *y)
{
    int ix, iy;
    Uint32 buttons = SDL_GetMouseState(&ix, &iy);
    if (x) *x = (float)ix;
    if (y) *y = (float)iy;
    return buttons != 0;
}

/* EVENTS */

Uint32 lite_Sdl2Type(Uint32 type)
{
    if (type >= LITE_WINDOW_EVENT && type < LITE_WINDOW_EVENT + 0x100) return SDL_WINDOWEVENT;
    return type;
}

/* Text and dropped paths live until the next event: */
static char text_buf[64];
static char *dropped;

static void from2(const SDL_Event *in, lite_Event *e)
{
    memset(e, 0, sizeof(*e));
    e->type = in->type;
    switch (in->type) {
    case SDL_WINDOWEVENT:
        e->type = LITE_WINDOW_EVENT + in->window.event;
        e->window.data1 = in->window.data1;
        e->window.data2 = in->window.data2;
        break;
    case SDL_KEYDOWN:
    case SDL_KEYUP:
        e->key.scancode = in->key.keysym.scancode;
        e->key.key = in->key.keysym.sym;
        e->key.mod = in->key.keysym.mod;
        break;
    case SDL_TEXTINPUT:
        SDL_strlcpy(text_buf, in->text.text, sizeof(text_buf));
        e->text.text = text_buf;
        break;
    case SDL_TEXTEDITING:
        SDL_strlcpy(text_buf, in->edit.text, sizeof(text_buf));
        e->edit.text = text_buf;
        e->edit.start = in->edit.start;
        e->edit.length = in->edit.length;
        break;
    case SDL_MOUSEBUTTONDOWN:
    case SDL_MOUSEBUTTONUP:
        e->button.button = in->button.button;
        e->button.clicks = in->button.clicks;
        e->button.x = in->button.x;
        e->button.y = in->button.y;
        break;
    case SDL_MOUSEMOTION:
        e->motion.x = in->motion.x;
        e->motion.y = in->motion.y;
        e->motion.xrel = in->motion.xrel;
        e->motion.yrel = in->motion.yrel;
        break;
    case SDL_MOUSEWHEEL: {
        /* SDL 3's are as the wheel turned, flipped or not: */
        float k = in->wheel.direction == SDL_MOUSEWHEEL_FLIPPED ? -1.0f : 1.0f;
        e->wheel.x = in->wheel.preciseX * k;
        e->wheel.y = in->wheel.preciseY * k;
        break;
    }
    case SDL_FINGERDOWN:
    case SDL_FINGERUP:
    case SDL_FINGERMOTION:
        e->tfinger.fingerID = in->tfinger.fingerId;
        e->tfinger.x = in->tfinger.x;
        e->tfinger.y = in->tfinger.y;
        e->tfinger.dx = in->tfinger.dx;
        e->tfinger.dy = in->tfinger.dy;
        break;
    case SDL_DROPFILE:
        SDL_free(dropped);
        dropped = in->drop.file;
        e->drop.data = dropped;
        break;
    }
}

bool lite_PollEvent(lite_Event *e)
{
    SDL_Event in;
    if (!SDL_PollEvent(&in)) return false;
    from2(&in, e);
    return true;
}

int lite_PeepEvents(lite_Event *e, int n, SDL_eventaction action, Uint32 lo, Uint32 hi)
{
    SDL_Event in[16];
    if (n > 16) n = 16;
    int got = SDL_PeepEvents(in, n, action, lite_Sdl2Type(lo), lite_Sdl2Type(hi));
    for (int i = 0; i < got; i++) from2(&in[i], &e[i]);
    return got;
}

/* Lite's own events (SDL_RegisterEvents' types) */
bool lite_PushEvent(lite_Event *e)
{
    SDL_Event out;
    memset(&out, 0, sizeof(out));
    out.type = lite_Sdl2Type(e->type);
    return SDL_PushEvent(&out) == 1;
}
