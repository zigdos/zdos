// SDL_mixer: Ogg Vorbis sounds and one piece of music
#pragma once
#include <SDL.h>

#define MIX_MAX_VOLUME 128

struct Mix_Chunk;
struct Mix_Music;

int Mix_OpenAudio(int rate, Uint16 format, int channels, int samples);
void Mix_CloseAudio();
int Mix_AllocateChannels(int count);

Mix_Chunk *Mix_LoadWAV(const char *file);
void Mix_FreeChunk(Mix_Chunk *chunk);
int Mix_PlayChannel(int channel, Mix_Chunk *chunk, int loops);
int Mix_HaltChannel(int channel);
void Mix_Pause(int channel);
void Mix_Resume(int channel);
int Mix_Volume(int channel, int volume);
int Mix_SetPosition(int channel, Sint16 angle, Uint8 distance);
void Mix_ChannelFinished(void (*finished)(int channel));
// Calls it for the sounds that ended (SDL_mixer does so from
// the sound thread)
void Mix_Update();

Mix_Music *Mix_LoadMUS(const char *file);
void Mix_FreeMusic(Mix_Music *music);
int Mix_PlayMusic(Mix_Music *music, int loops);
int Mix_HaltMusic();
void Mix_PauseMusic();
void Mix_ResumeMusic();
int Mix_VolumeMusic(int volume);
int Mix_PlayingMusic();
#define Mix_GetError SDL_GetError
