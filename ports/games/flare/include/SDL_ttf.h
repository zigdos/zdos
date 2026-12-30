// SDL_ttf: lines of text by FreeType
#pragma once
#include <SDL.h>

#define TTF_STYLE_NORMAL 0
#define TTF_STYLE_BOLD 1
#define TTF_STYLE_ITALIC 2
#define TTF_STYLE_UNDERLINE 4

struct TTF_Font;

int TTF_Init();
int TTF_WasInit();
void TTF_Quit();
TTF_Font *TTF_OpenFont(const char *file, int size);
void TTF_CloseFont(TTF_Font *font);
void TTF_SetFontStyle(TTF_Font *font, int style);
int TTF_FontLineSkip(const TTF_Font *font);
int TTF_SizeUTF8(TTF_Font *font, const char *text, int *w, int *h);
SDL_Surface *TTF_RenderUTF8_Blended(TTF_Font *font, const char *text, SDL_Color color);
SDL_Surface *TTF_RenderUTF8_Solid(TTF_Font *font, const char *text, SDL_Color color);
#define TTF_GetError SDL_GetError
