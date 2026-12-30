/* OpenGL windows by OPENGL.ZDL; zlib license (LICENSE.txt in SDL's sources) */
#include "../SDL_sysvideo.h"

int ZDOS_GL_LoadLibrary(_THIS, const char *path);
void *ZDOS_GL_GetProcAddress(_THIS, const char *name);
void ZDOS_GL_UnloadLibrary(_THIS);
SDL_GLContext ZDOS_GL_CreateContext(_THIS, SDL_Window *window);
int ZDOS_GL_MakeCurrent(_THIS, SDL_Window *window, SDL_GLContext context);
int ZDOS_GL_SetSwapInterval(_THIS, int interval);
int ZDOS_GL_GetSwapInterval(_THIS);
int ZDOS_GL_SwapWindow(_THIS, SDL_Window *window);
void ZDOS_GL_DeleteContext(_THIS, SDL_GLContext context);

/* SDL_zdosvideo.c: a picture into the window, by its texture (false:
   only pixels work) or its pixels */
SDL_bool ZDOS_ShowTexture(SDL_Window *window, Uint32 texture, int w, int h);
int ZDOS_ShowPixels(SDL_Window *window, void *pixels, int w, int h);
