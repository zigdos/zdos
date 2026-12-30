// SDL_image: PNG and JPEG files
#pragma once
#include <SDL.h>

SDL_Surface *IMG_Load(const char *file);
SDL_Texture *IMG_LoadTexture(SDL_Renderer *renderer, const char *file);
#define IMG_GetError SDL_GetError
