/* WISH [SCRIPT [ARGS]]: Tk's shell, its console a window of Tk's */
#include <tcl.h>
#include <tk.h>
#include <windows.h>
#include "zdos.h"

/* The version for ZDOS: Tk's (tk.h), expanded before
 * ZDOS_FILE_VERSION's # */
#define WISH_FILE_VERSION(a, b, c) ZDOS_FILE_VERSION(a, b, c, 0)
#define WISH_FILE_VERSION_OF(a, b, c) WISH_FILE_VERSION(a, b, c)
WISH_FILE_VERSION_OF(TK_MAJOR_VERSION, TK_MINOR_VERSION, TK_RELEASE_SERIAL);

static int
AppInit(Tcl_Interp *interp)
{
    if (Tcl_Init(interp) == TCL_ERROR || Tk_Init(interp) == TCL_ERROR) {
        return TCL_ERROR;
    }
    Tcl_StaticLibrary(interp, "Tk", Tk_Init, Tk_SafeInit);
    if (Tk_CreateConsoleWindow(interp) == TCL_ERROR) {
        return TCL_ERROR;
    }
    Tcl_EvalEx(interp, "set tcl_rcFileName [file tildeexpand ~/wishrc.tcl]",
            -1, TCL_EVAL_GLOBAL);
    return TCL_OK;
}

int WINAPI
WinMain(HINSTANCE self, HINSTANCE prev, LPSTR cmd, int show)
{
    (void)self, (void)prev, (void)cmd, (void)show;
    /* no console of its own, as a GUI program on Windows: stdin,
     * stdout and stderr become Tk's console window */
    SetStdHandle(STD_INPUT_HANDLE, NULL);
    SetStdHandle(STD_OUTPUT_HANDLE, NULL);
    SetStdHandle(STD_ERROR_HANDLE, NULL);
    Tcl_FindExecutable(__argv[0]);
    Tk_MainEx(__argc, __argv, AppInit, Tcl_CreateInterp());
    return 0;
}
