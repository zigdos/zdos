/*
  OpenGL windows: OPENGL.ZDL draws a context into a GDI picture of the
  window's size, SDL_GL_SwapWindow puts it into the window.

  This software is provided 'as-is', under the zlib license (LICENSE.txt in
  SDL's sources).
*/
#include "../../SDL_internal.h"

#ifdef SDL_VIDEO_DRIVER_ZDOS

#include <dlfcn.h>
#include "SDL_opengl.h"
#include "SDL_zdosopengl.h"

typedef void *Handle;

typedef struct {
    Uint32 size;
    Sint32 w, h;
    Uint16 planes, bits;
    Uint32 compression, bytes;
    Sint32 x_dots, y_dots;
    Uint32 used, important, colors[1];
} Header;

typedef struct {
    Handle dc, picture, context;
    void *pixels;
    int w, h;
} Context;

static Handle opengl, gdi;
static Handle (APIENTRY *CreateCompatibleDC)(Handle);
static Handle (APIENTRY *CreateDIBSection)(Handle, const Header *, unsigned, void **, Handle, Uint32);
static Handle (APIENTRY *SelectObject)(Handle, Handle);
static int (APIENTRY *DeleteObject)(Handle);
static int (APIENTRY *DeleteDC)(Handle);
static int (APIENTRY *GdiFlush)(void);
static Handle (APIENTRY *wglCreateContext)(Handle);
static int (APIENTRY *wglDeleteContext)(Handle);
static int (APIENTRY *wglMakeCurrent)(Handle, Handle);
static int (APIENTRY *wglShareLists)(Handle, Handle);
static int (APIENTRY *wglSwapBuffers)(Handle);
static void *(APIENTRY *wglGetProcAddress)(const char *);
static int (APIENTRY *wglSwapIntervalEXT)(int);
static int (APIENTRY *wglGetSwapIntervalEXT)(void);
static unsigned (APIENTRY *zdos_gl_picture)(int size[2]);

#define FIND(library, name) \
    if (!(*(void **)&name = dlsym(library, #name))) { \
        return SDL_SetError("OPENGL.ZDL is too old: no %s", #name); \
    }

int ZDOS_GL_LoadLibrary(_THIS, const char *path)
{
    if (!(opengl = dlopen("OPENGL", RTLD_NOW)) || !(gdi = dlopen("GDI", RTLD_NOW))) {
        return SDL_SetError("OPENGL.ZDL not loaded: %s", dlerror());
    }
    FIND(gdi, CreateCompatibleDC)
    FIND(gdi, CreateDIBSection)
    FIND(gdi, SelectObject)
    FIND(gdi, DeleteObject)
    FIND(gdi, DeleteDC)
    FIND(gdi, GdiFlush)
    FIND(opengl, wglCreateContext)
    FIND(opengl, wglDeleteContext)
    FIND(opengl, wglMakeCurrent)
    FIND(opengl, wglShareLists)
    FIND(opengl, wglSwapBuffers)
    FIND(opengl, wglGetProcAddress)
    FIND(opengl, wglSwapIntervalEXT)
    FIND(opengl, wglGetSwapIntervalEXT)
    FIND(opengl, zdos_gl_picture)
    SDL_strlcpy(_this->gl_config.driver_path, "OPENGL.ZDL", SDL_arraysize(_this->gl_config.driver_path));
    return 0;
}

void *ZDOS_GL_GetProcAddress(_THIS, const char *name)
{
    void *f = wglGetProcAddress(name);
    return f ? f : dlsym(opengl, name);
}

void ZDOS_GL_UnloadLibrary(_THIS)
{
    /* libraries stay until the program ends */
}

/* The context's picture in the window's size */
static int fit(SDL_Window *window, Context *c)
{
    Header info = { sizeof(Header) - 4, 0, 0, 1, 32 };
    Handle next;
    void *pixels;
    int w, h;

    SDL_GetWindowSizeInPixels(window, &w, &h);
    w = SDL_max(w, 1);
    h = SDL_max(h, 1);
    if (c->picture && w == c->w && h == c->h) {
        return 0;
    }
    info.w = w;
    info.h = -h;
    if (!(next = CreateDIBSection(c->dc, &info, 0, &pixels, NULL, 0))) {
        return SDL_OutOfMemory();
    }
    SelectObject(c->dc, next);
    if (c->picture) {
        DeleteObject(c->picture);
    }
    c->picture = next;
    c->pixels = pixels;
    c->w = w;
    c->h = h;
    return 0;
}

SDL_GLContext ZDOS_GL_CreateContext(_THIS, SDL_Window *window)
{
    Context *shared = _this->gl_config.share_with_current_context ? (Context *)SDL_GL_GetCurrentContext() : NULL;
    Context *c;

    if (_this->gl_config.major_version > 2 || (_this->gl_config.profile_mask & ~SDL_GL_CONTEXT_PROFILE_COMPATIBILITY)) {
        SDL_SetError("OPENGL.ZDL has no OpenGL %d.%d of this profile", _this->gl_config.major_version, _this->gl_config.minor_version);
        return NULL;
    }
    if (!(c = (Context *)SDL_calloc(1, sizeof(*c)))) {
        SDL_OutOfMemory();
        return NULL;
    }
    if (!(c->dc = CreateCompatibleDC(NULL)) || fit(window, c) < 0 || !(c->context = wglCreateContext(c->dc))) {
        ZDOS_GL_DeleteContext(_this, c);
        SDL_SetError("OPENGL.ZDL made no context");
        return NULL;
    }
    if (shared) {
        wglShareLists(shared->context, c->context);
    }
    if (ZDOS_GL_MakeCurrent(_this, window, c) < 0) {
        ZDOS_GL_DeleteContext(_this, c);
        return NULL;
    }
    return c;
}

int ZDOS_GL_MakeCurrent(_THIS, SDL_Window *window, SDL_GLContext context)
{
    Context *c = (Context *)context;
    if (!c || !window) {
        wglMakeCurrent(NULL, NULL);
        return 0;
    }
    if (fit(window, c) < 0) {
        return -1;
    }
    return wglMakeCurrent(c->dc, c->context) ? 0 : SDL_SetError("OPENGL.ZDL refused the context");
}

int ZDOS_GL_SetSwapInterval(_THIS, int interval)
{
    if (interval < 0) {
        return SDL_SetError("No late swaps");
    }
    return wglSwapIntervalEXT(interval) ? 0 : SDL_SetError("OPENGL.ZDL refused the swap interval");
}

int ZDOS_GL_GetSwapInterval(_THIS)
{
    return wglGetSwapIntervalEXT();
}

int ZDOS_GL_SwapWindow(_THIS, SDL_Window *window)
{
    Context *c = (Context *)SDL_GL_GetCurrentContext();
    /* it stays on the GPU if the window can show it: */
    Uint32 texture = zdos_gl_picture(NULL);
    int result = 0;

    if (!texture || !ZDOS_ShowTexture(window, texture, c->w, c->h)) {
        wglSwapBuffers(c->dc);
        GdiFlush();
        result = ZDOS_ShowPixels(window, c->pixels, c->w, c->h);
    }
    /* the window may have a new size: */
    if (fit(window, c) < 0) {
        return -1;
    }
    return result;
}

void ZDOS_GL_DeleteContext(_THIS, SDL_GLContext context)
{
    Context *c = (Context *)context;
    if (!c) {
        return;
    }
    if (c->context) {
        wglDeleteContext(c->context);
    }
    if (c->dc) {
        DeleteDC(c->dc);
    }
    if (c->picture) {
        DeleteObject(c->picture);
    }
    SDL_free(c);
}

#endif /* SDL_VIDEO_DRIVER_ZDOS */
