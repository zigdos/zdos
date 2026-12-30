#pragma once
// No console window to read
static inline int _kbhit(void) { return 0; }
static inline int _getch(void) { return 0; }
