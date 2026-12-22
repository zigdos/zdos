/* PADSDL, PADSDL12: the plugged-in gamepad through SDL 2 or SDL 1.2
   (-DSDL12), then DONE; pad-tests.py checks the lines */
#include "SDL.h"
#include <stdio.h>

#ifdef SDL12
#define NAME "SDL12"
#else
#define NAME "SDL2"
#endif

int main(int argc, char **argv) {
    (void)argc, (void)argv;
    SDL_Event e;
    int center = 0, up = 0;
#ifdef SDL12
    SDL_Init(SDL_INIT_JOYSTICK);
#else
    int added = 0, removed = 0;
    if (SDL_Init(SDL_INIT_GAMECONTROLLER) < 0) {
        printf("SDL2 %s\n", SDL_GetError());
        return 1;
    }
#endif
    SDL_Joystick *j = SDL_JoystickOpen(0);
    if (!j) {
        printf(NAME " none\n" NAME " DONE\n");
        return 0;
    }
    SDL_JoystickUpdate();
#ifdef SDL12
    const char *name = SDL_JoystickName(0);
#else
    const char *name = SDL_JoystickName(j);
#endif
    printf(NAME " %s axes %d buttons %d hats %d at", name, SDL_JoystickNumAxes(j), SDL_JoystickNumButtons(j), SDL_JoystickNumHats(j));
    for (int i = 0; i < SDL_JoystickNumAxes(j); i++) printf(" %d", SDL_JoystickGetAxis(j, i));
    printf(" hat %d pressed", SDL_JoystickGetHat(j, 0));
    for (int i = 0; i < SDL_JoystickNumButtons(j); i++)
        if (SDL_JoystickGetButton(j, i)) printf(" %d", i);
    printf("\n");
#ifndef SDL12
    if (SDL_IsGameController(0)) {
        SDL_GameController *c = SDL_GameControllerOpen(0);
        SDL_GameControllerUpdate();
        printf("SDL2 controller a %d dpad right %d left x %d right trigger %d\n", SDL_GameControllerGetButton(c, SDL_CONTROLLER_BUTTON_A),
               SDL_GameControllerGetButton(c, SDL_CONTROLLER_BUTTON_DPAD_RIGHT), SDL_GameControllerGetAxis(c, SDL_CONTROLLER_AXIS_LEFTX),
               SDL_GameControllerGetAxis(c, SDL_CONTROLLER_AXIS_TRIGGERRIGHT));
    }
#endif
    while (SDL_PollEvent(&e)) {}
    printf(NAME " ready\n");
    fflush(stdout);
    for (Uint32 end = SDL_GetTicks() + 20000; SDL_GetTicks() < end; SDL_Delay(10)) {
        while (SDL_PollEvent(&e)) {
            center += e.type == SDL_JOYAXISMOTION && e.jaxis.axis == 0 && e.jaxis.value > -200 && e.jaxis.value < 200;
            up += e.type == SDL_JOYBUTTONUP && e.jbutton.button == 0;
#ifndef SDL12
            removed += e.type == SDL_JOYDEVICEREMOVED;
            added += e.type == SDL_JOYDEVICEADDED;
#endif
        }
#ifdef SDL12
        if (center && up) break;
#else
        if (removed && added) break;
#endif
    }
    printf(NAME " centered %d released %d", center, up);
#ifndef SDL12
    printf(" pulled out %d plugged in %d", removed, added);
#endif
    printf("\n" NAME " DONE\n");
    fflush(stdout);
    SDL_Quit();
    return 0;
}
