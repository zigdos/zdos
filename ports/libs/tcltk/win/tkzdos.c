/* Tk on ZDOS: the event loop (Win32 messages and file handlers),
 * accessibility left out */
#include "tkWinInt.h"
#include <shellapi.h>
#include <shlobj.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* Win32's libraries are ZDOS 0.3's: API 2 unless the program says */
__asm__(".weak zdos_api_version\n.set zdos_api_version, 2\n");

/* NOTIFIER */

/* Tcl's notifier for a program with Tk: one wait for the thread's
 * event (alerts from other threads, file handlers ready), and, once
 * Tk runs in the thread, its messages (MsgWaitForMultipleObjectsEx);
 * a watcher thread polls the file handlers' descriptors meanwhile */

typedef struct FileHandler {
    int fd;
    int mask;           /* TCL_READABLE ... asked for */
    int readyMask;      /* seen, not yet handled */
    int polled;         /* seen by the watcher */
    Tcl_FileProc *proc;
    void *clientData;
    struct FileHandler *next;
} FileHandler;

typedef struct {
    Tcl_Event header;
    int fd;
} FileHandlerEvent;

typedef struct {
    HANDLE event;
    HWND hwnd;          /* for modal loops: timer, wake-ups */
    int gui;            /* Tk's messages taken here */
    LONG pending;
    FileHandler *first;
    pthread_mutex_t lock;
    pthread_cond_t cond;
    pthread_t watcher;
    int started, armed, polling, ready, stop;
    int wake[2];
} Notifier;

static Tcl_ThreadDataKey dataKey;
static const WCHAR className[] = L"TkZdosNotifier";
#define WM_WAKEUP (WM_USER)
#define INTERVAL_TIMER 1

static Notifier *
Current(void)
{
    return *(Notifier **)Tcl_GetThreadData(&dataKey, sizeof(Notifier *));
}

static void *
InitNotifier(void)
{
    Notifier **slot = (Notifier **)Tcl_GetThreadData(&dataKey,
            sizeof(Notifier *));
    Notifier *n = (Notifier *)calloc(1, sizeof(Notifier));

    if (n == NULL) {
        Tcl_Panic("Tcl_InitNotifier: out of memory");
    }
    n->event = CreateEventW(NULL, FALSE, FALSE, NULL);
    pthread_mutex_init(&n->lock, NULL);
    pthread_cond_init(&n->cond, NULL);
    n->wake[0] = n->wake[1] = -1;
    *slot = n;
    return n;
}

static void
FinalizeNotifier(void *clientData)
{
    Notifier *n = (Notifier *)clientData;
    FileHandler *h, *next;

    if (n == NULL) {
        return;
    }
    if (n->started) {
        pthread_mutex_lock(&n->lock);
        n->stop = 1;
        pthread_cond_signal(&n->cond);
        if (write(n->wake[1], "", 1) < 0) {
            /* full: the watcher wakes anyway: */
        }
        pthread_mutex_unlock(&n->lock);
        pthread_join(n->watcher, NULL);
        close(n->wake[0]);
        close(n->wake[1]);
    }
    if (n->hwnd) {
        KillTimer(n->hwnd, INTERVAL_TIMER);
        DestroyWindow(n->hwnd);
    }
    for (h = n->first; h; h = next) {
        next = h->next;
        Tcl_Free(h);
    }
    CloseHandle(n->event);
    pthread_mutex_destroy(&n->lock);
    pthread_cond_destroy(&n->cond);
    *(Notifier **)Tcl_GetThreadData(&dataKey, sizeof(Notifier *)) = NULL;
    free(n);
}

static void
AlertNotifier(void *clientData)
{
    Notifier *n = (Notifier *)clientData;

    if (n == NULL) {
        return;
    }
    if (n->hwnd && InterlockedExchange(&n->pending, 1) == 0) {
        PostMessageW(n->hwnd, WM_WAKEUP, 0, 0);
    }
    SetEvent(n->event);
}

static LRESULT CALLBACK
NotifierProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam)
{
    Notifier *n = Current();

    if (message == WM_WAKEUP) {
        if (n) {
            InterlockedExchange(&n->pending, 0);
        }
    } else if (message != WM_TIMER) {
        return DefWindowProcW(hwnd, message, wParam, lParam);
    }
    Tcl_ServiceAll();
    return 0;
}

/* Modal loops (menus, dialogs, window moves) wait in GetMessage:
 * a window of the notifier's, for timers and wake-ups */
static void
ServiceModeHook(int mode)
{
    static int registered = 0;
    Notifier *n = Current();

    if (n == NULL || !(mode & TCL_SERVICE_ALL) || n->hwnd || !n->gui) {
        return;
    }
    if (!registered) {
        WNDCLASSW c;

        memset(&c, 0, sizeof(c));
        c.lpfnWndProc = NotifierProc;
        c.hInstance = Tk_GetHINSTANCE();
        c.lpszClassName = className;
        registered = RegisterClassW(&c) != 0;
    }
    n->hwnd = CreateWindowW(className, className, WS_TILED, 0, 0, 0, 0,
            NULL, NULL, Tk_GetHINSTANCE(), NULL);
    AlertNotifier(n);
}

static void
SetTimerProc(const Tcl_Time *timePtr)
{
    Notifier *n = Current();
    UINT ms;

    if (n == NULL || !n->hwnd) {
        return;
    }
    if (timePtr == NULL) {
        KillTimer(n->hwnd, INTERVAL_TIMER);
        return;
    }
    ms = (UINT)(timePtr->sec * 1000 + timePtr->usec / 1000);
    SetTimer(n->hwnd, INTERVAL_TIMER, ms ? ms : 1, NULL);
}

/* poll()'s results as Tcl's mask: */
static int
MaskOf(short revents, int mask)
{
    int m = 0;

    if (revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL)) {
        m |= TCL_READABLE;
    }
    if (revents & (POLLOUT | POLLHUP | POLLERR)) {
        m |= TCL_WRITABLE;
    }
    if (revents & POLLPRI) {
        m |= TCL_EXCEPTION;
    }
    return m & mask;
}

static short
EventsOf(int mask)
{
    return (short)(((mask & TCL_READABLE) ? POLLIN : 0)
            | ((mask & TCL_WRITABLE) ? POLLOUT : 0)
            | ((mask & TCL_EXCEPTION) ? POLLPRI : 0));
}

/* The descriptors into fds (from 1; 0 left for the wake-up pipe),
 * with the lock held: their count */
static int
Collect(Notifier *n, struct pollfd **fds, int *cap)
{
    FileHandler *h;
    int count = 1;

    for (h = n->first; h; h = h->next) {
        count++;
    }
    if (count > *cap) {
        struct pollfd *p = (struct pollfd *)realloc(*fds,
                count * sizeof(struct pollfd));

        if (p == NULL) {
            return 0;
        }
        *fds = p;
        *cap = count;
    }
    count = 1;
    for (h = n->first; h; h = h->next) {
        (*fds)[count].fd = h->fd;
        (*fds)[count].events = EventsOf(h->mask);
        (*fds)[count].revents = 0;
        count++;
    }
    return count;
}

/* What poll() saw, into the handlers (lock held): any? */
static int
Note(Notifier *n, struct pollfd *fds, int count)
{
    FileHandler *h;
    int i, any = 0;

    for (i = 1; i < count; i++) {
        if (fds[i].revents == 0) {
            continue;
        }
        for (h = n->first; h; h = h->next) {
            if (h->fd == fds[i].fd) {
                int m = MaskOf(fds[i].revents, h->mask);

                if (m) {
                    h->polled |= m;
                    any = 1;
                }
                break;
            }
        }
    }
    return any;
}

static void *
Watcher(void *arg)
{
    Notifier *n = (Notifier *)arg;
    struct pollfd *fds = NULL;
    int cap = 0;

    pthread_mutex_lock(&n->lock);
    while (!n->stop) {
        int count, r;

        if (!n->armed || n->first == NULL) {
            pthread_cond_wait(&n->cond, &n->lock);
            continue;
        }
        count = Collect(n, &fds, &cap);
        if (count == 0) {
            break;
        }
        fds[0].fd = n->wake[0];
        fds[0].events = POLLIN;
        fds[0].revents = 0;
        n->polling = 1;
        pthread_mutex_unlock(&n->lock);
        r = poll(fds, (nfds_t)count, -1);
        pthread_mutex_lock(&n->lock);
        n->polling = 0;
        if (r < 0) {
            /* not again at once: */
            if (errno != EINTR) {
                pthread_mutex_unlock(&n->lock);
                usleep(10000);
                pthread_mutex_lock(&n->lock);
            }
            continue;
        }
        if (fds[0].revents) {
            char buf[64];

            while (read(n->wake[0], buf, sizeof(buf)) == (ssize_t)sizeof(buf)) {
            }
        }
        if (Note(n, fds, count)) {
            /* till the thread has seen them: */
            n->armed = 0;
            n->ready = 1;
            SetEvent(n->event);
        }
    }
    pthread_mutex_unlock(&n->lock);
    free(fds);
    return NULL;
}

/* A changed list: the watcher polls it anew (lock held) */
static void
Rewatch(Notifier *n)
{
    if (n->polling && write(n->wake[1], "", 1) < 0) {
        /* a byte is there already: */
    }
}

static void
CreateFileHandler(int fd, int mask, Tcl_FileProc *proc, void *clientData)
{
    Notifier *n = Current();
    FileHandler *h;

    if (n == NULL) {
        return;
    }
    pthread_mutex_lock(&n->lock);
    for (h = n->first; h; h = h->next) {
        if (h->fd == fd) {
            break;
        }
    }
    if (h == NULL) {
        h = (FileHandler *)Tcl_Alloc(sizeof(FileHandler));
        memset(h, 0, sizeof(*h));
        h->fd = fd;
        h->next = n->first;
        n->first = h;
    }
    h->proc = proc;
    h->clientData = clientData;
    h->mask = mask;
    if (!n->started && pipe(n->wake) == 0) {
        fcntl(n->wake[0], F_SETFL, O_NONBLOCK);
        fcntl(n->wake[1], F_SETFL, O_NONBLOCK);
        n->started = pthread_create(&n->watcher, NULL, Watcher, n) == 0;
    }
    Rewatch(n);
    pthread_mutex_unlock(&n->lock);
}

static void
DeleteFileHandler(int fd)
{
    Notifier *n = Current();
    FileHandler *h, **link;

    if (n == NULL) {
        return;
    }
    pthread_mutex_lock(&n->lock);
    for (link = &n->first; (h = *link) != NULL; link = &h->next) {
        if (h->fd == fd) {
            *link = h->next;
            Tcl_Free(h);
            break;
        }
    }
    Rewatch(n);
    pthread_mutex_unlock(&n->lock);
}

static int
FileHandlerEventProc(Tcl_Event *evPtr, int flags)
{
    Notifier *n = Current();
    FileHandler *h;
    int fd = ((FileHandlerEvent *)evPtr)->fd;

    if (!(flags & TCL_FILE_EVENTS)) {
        return 0;
    }
    if (n == NULL) {
        return 1;
    }
    pthread_mutex_lock(&n->lock);
    for (h = n->first; h; h = h->next) {
        if (h->fd == fd) {
            int mask = h->readyMask & h->mask;
            Tcl_FileProc *proc = h->proc;
            void *data = h->clientData;

            h->readyMask = 0;
            pthread_mutex_unlock(&n->lock);
            if (mask) {
                proc(data, mask);
            }
            return 1;
        }
    }
    pthread_mutex_unlock(&n->lock);
    return 1;
}

/* What was seen, as Tcl's events (lock held): */
static void
QueueReady(Notifier *n)
{
    FileHandler *h;

    for (h = n->first; h; h = h->next) {
        if (h->polled == 0) {
            continue;
        }
        if (h->readyMask == 0) {
            FileHandlerEvent *ev = (FileHandlerEvent *)Tcl_Alloc(
                    sizeof(FileHandlerEvent));

            ev->header.proc = FileHandlerEventProc;
            ev->fd = h->fd;
            Tcl_QueueEvent((Tcl_Event *)ev, TCL_QUEUE_TAIL);
        }
        h->readyMask |= h->polled;
        h->polled = 0;
    }
    n->ready = 0;
}

/* The handlers' descriptors now, without waiting: any ready? */
static int
PollNow(Notifier *n)
{
    struct pollfd small[16], *fds = small;
    int count, any = 0;
    int cap = 16;
    FileHandler *h;

    pthread_mutex_lock(&n->lock);
    count = 0;
    for (h = n->first; h; h = h->next) {
        count++;
    }
    if (count > 15) {
        fds = NULL;
        cap = 0;
        count = Collect(n, &fds, &cap);
    } else {
        struct pollfd *p = small;

        count = Collect(n, &p, &cap);
    }
    pthread_mutex_unlock(&n->lock);
    if (count > 1 && poll(fds + 1, (nfds_t)(count - 1), 0) > 0) {
        pthread_mutex_lock(&n->lock);
        any = Note(n, fds, count);
        pthread_mutex_unlock(&n->lock);
    }
    if (fds != small) {
        free(fds);
    }
    return any;
}

/* A message for Tk's windows, if one is there: 1 dispatched, -1
 * WM_QUIT (posted again for the loops above), 0 none */
static int
DispatchOne(void)
{
    MSG msg;

    if (!PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
        return 0;
    }
    if (msg.message == WM_QUIT) {
        PostQuitMessage((int)msg.wParam);
        return -1;
    }
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
    return 1;
}

static int
WaitForEvent(const Tcl_Time *timePtr)
{
    Notifier *n = Current();
    DWORD ms = INFINITE;
    int status = 0;

    if (n == NULL) {
        return -1;
    }
    if (timePtr) {
        long long t = (long long)timePtr->sec * 1000
                + (timePtr->usec + 999) / 1000;

        ms = t >= (long long)INFINITE ? INFINITE - 1 : (DWORD)t;
    }

    /* Messages and descriptors ready now, else a wait: */
    if (n->gui && (status = DispatchOne()) != 0) {
        ms = 0;
    }
    if (n->first && PollNow(n)) {
        ms = 0;
    }
    pthread_mutex_lock(&n->lock);
    if (n->ready) {
        ms = 0;
    } else if (ms != 0 && n->first && n->started && !n->armed) {
        n->armed = 1;
        pthread_cond_signal(&n->cond);
    }
    pthread_mutex_unlock(&n->lock);
    if (ms != 0) {
        DWORD r;

        if (n->gui) {
            r = MsgWaitForMultipleObjectsEx(1, &n->event, ms, QS_ALLINPUT,
                    MWMO_INPUTAVAILABLE);
        } else {
            r = WaitForSingleObject(n->event, ms);
        }
        if (r == WAIT_FAILED) {
            return -1;
        }
        if (n->gui) {
            status = DispatchOne();
        }
    }
    pthread_mutex_lock(&n->lock);
    QueueReady(n);
    pthread_mutex_unlock(&n->lock);
    return status;
}

/* Before main (the library linked is enough): Tcl's notifier is
 * this one in every thread */
__attribute__((constructor)) static void
InstallNotifier(void)
{
    Tcl_NotifierProcs procs;

    memset(&procs, 0, sizeof(procs));
    procs.setTimerProc = SetTimerProc;
    procs.waitForEventProc = WaitForEvent;
    procs.createFileHandlerProc = CreateFileHandler;
    procs.deleteFileHandlerProc = DeleteFileHandler;
    procs.initNotifierProc = InitNotifier;
    procs.finalizeNotifierProc = FinalizeNotifier;
    procs.alertNotifierProc = AlertNotifier;
    procs.serviceModeHookProc = ServiceModeHook;
    Tcl_SetNotifier(&procs);
}

/* ACCESSIBILITY */

/* No screen readers: the commands as Tk's own without them; TkpInit
 * calls this last, so the thread takes Tk's messages from here on */

static int
NoAccessibility(void *clientData, Tcl_Interp *interp, Tcl_Size objc,
        Tcl_Obj *const objv[])
{
    static int warned = 0;

    (void)clientData, (void)objc, (void)objv;
    if (!warned) {
        Tcl_SetObjResult(interp, Tcl_NewStringObj(
                "Warning: Tk accessibility support not available in this"
                " build.", -1));
        warned = 1;
    } else {
        Tcl_ResetResult(interp);
    }
    return TCL_OK;
}

int
TkWinAccessiblity_Init(Tcl_Interp *interp)
{
    static const char *const names[] = {
        "::tk::accessible::add_acc_object",
        "::tk::accessible::emit_selection_change",
        "::tk::accessible::emit_focus_change",
        "::tk::accessible::check_screenreader"
    };
    Notifier *n = Current();
    size_t i;

    if (n) {
        n->gui = 1;
    }
    for (i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        Tcl_CreateObjCommand2(interp, names[i], NoAccessibility, NULL, NULL);
    }
    return TCL_OK;
}

/* WM_GETOBJECT's: nothing to give */
void
RunOnMainThreadSync(void (*func)(int, void **), int num_args, ...)
{
    (void)func, (void)num_args;
}

void
HandleWMGetObjectOnMainThread(int num_args, void **args)
{
    (void)num_args, (void)args;
}
