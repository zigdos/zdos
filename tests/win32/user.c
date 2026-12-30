/* USER: USER.ZDL as programs use it, run under ZWIN (windows need it).
   The messages windows get, in Windows' order (made, shown, moved,
   sized, hidden, destroyed; text, painting, focus), checked as a log;
   the message loop (posting, timers, quitting, another thread's
   sends, subclassing); controls and their notices (a rich edit's
   formats); dialogs from a
   template; a message box answered; sizes, the clipboard, classes,
   properties; then what needs no window: wsprintf, OEM text, the
   keyboard, DrawState, ScrollDC, desktops, raw input, menus */
#include <windows.h>
#include <windowsx.h>
#include <dbt.h>
#include <imm.h>
#include <richedit.h>
#include <stdint.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program: its windows under ZWIN */

/* THE LOG: messages a window got, in order */
#define LOG_MAX 512
static struct {
    HWND h;
    UINT m;
    WPARAM w;
    LPARAM l;
    UINT pos; /* WM_WINDOWPOSCHANGED's flags: its structure is gone later */
} msgs[LOG_MAX];
static int nmsgs;
static HINSTANCE inst;

static void log_clear(void) { nmsgs = 0; }

static LRESULT CALLBACK log_proc(HWND h, UINT m, WPARAM w, LPARAM l) {
    if (nmsgs < LOG_MAX) {
        msgs[nmsgs].h = h;
        msgs[nmsgs].m = m;
        msgs[nmsgs].w = w;
        msgs[nmsgs].l = l;
        msgs[nmsgs].pos = m == WM_WINDOWPOSCHANGED ? ((WINDOWPOS *)l)->flags : 0;
        nmsgs++;
    }
    if (m == WM_PAINT) {
        PAINTSTRUCT ps;
        BeginPaint(h, &ps);
        EndPaint(h, &ps);
        return 0;
    }
    return DefWindowProcW(h, m, w, l);
}

/* want's messages to h, in order (others between them allowed); the
   log as hex when not */
static const char *expect(const char *what, HWND h, const UINT *want, int n) {
    int k = 0;
    for (int i = 0; i < nmsgs && k < n; i++)
        if (msgs[i].h == h && msgs[i].m == want[k])
            k++;
    if (k == n)
        return NULL;
    char got[300] = "";
    int at = 0;
    for (int i = 0; i < nmsgs && at < (int)sizeof got - 8; i++)
        if (msgs[i].h == h)
            at += snprintf(got + at, sizeof got - at, " %X", msgs[i].m);
    return why("%s: 0x%X missing; got%s", what, want[k], got);
}

/* the first message m to h in the log, or NULL */
static int find(HWND h, UINT m) {
    for (int i = 0; i < nmsgs; i++)
        if (msgs[i].h == h && msgs[i].m == m)
            return i;
    return -1;
}

static void pump(void) {
    MSG m;
    while (PeekMessageW(&m, NULL, 0, 0, PM_REMOVE)) {
        TranslateMessage(&m);
        DispatchMessageW(&m);
    }
}

static HWND top(DWORD style) {
    return CreateWindowExW(0, L"WTLog", L"WT", style, 50, 60, 300, 200, NULL, NULL, inst, NULL);
}

/* MADE: a top-level window, then a child */
static const char *msgs_create(void) {
    log_clear();
    HWND w = top(WS_OVERLAPPEDWINDOW);
    CHECK(w != NULL, "CreateWindowExW");
    static const UINT made[] = {WM_GETMINMAXINFO, WM_NCCREATE, WM_NCCALCSIZE, WM_CREATE};
    const char *r = expect("a top-level window made", w, made, 4);
    if (r)
        return r;
    CHECK(!IsWindowVisible(w), "visible without WS_VISIBLE");
    log_clear();
    HWND c = CreateWindowExW(0, L"WTLog", L"child", WS_CHILD | WS_VISIBLE, 5, 5, 50, 20, w, (HMENU)7, inst, NULL);
    CHECK(c != NULL, "a child");
    static const UINT child[] = {WM_NCCREATE, WM_NCCALCSIZE, WM_CREATE, WM_SIZE, WM_MOVE};
    if ((r = expect("a child made", c, child, 5)))
        return r;
    int pn = find(w, WM_PARENTNOTIFY);
    CHECK(pn >= 0 && LOWORD(msgs[pn].w) == WM_CREATE && (HWND)msgs[pn].l == c, "the parent's WM_PARENTNOTIFY");
    CHECK(GetParent(c) == w && GetDlgCtrlID(c) == 7 && GetDlgItem(w, 7) == c, "the child's parent and ID");
    HWND p = CreateWindowExW(0, L"WTLog", L"popup", WS_POPUP, 5, 5, 50, 20, w, NULL, inst, NULL);
    CHECK(GetParent(p) == w && GetParent(w) == NULL, "a popup's GetParent: its owner");
    DestroyWindow(w);
    CHECK(!IsWindow(c), "a child gone with its parent");
    return NULL;
}

/* SHOWN, MOVED, SIZED, HIDDEN: WM_WINDOWPOSCHANGED each time; sizes in
   WM_SIZE */
static const char *msgs_show_move_size(void) {
    HWND w = top(WS_OVERLAPPEDWINDOW);
    log_clear();
    ShowWindow(w, SW_SHOWNORMAL);
    static const UINT shown[] = {WM_SHOWWINDOW, WM_WINDOWPOSCHANGING, WM_WINDOWPOSCHANGED};
    const char *r = expect("shown", w, shown, 3);
    if (r)
        return r;
    CHECK(msgs[find(w, WM_SHOWWINDOW)].w == TRUE, "WM_SHOWWINDOW's TRUE");
    CHECK(IsWindowVisible(w), "IsWindowVisible");
    log_clear();
    SetWindowPos(w, NULL, 80, 90, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
    static const UINT moved[] = {WM_WINDOWPOSCHANGING, WM_WINDOWPOSCHANGED, WM_MOVE};
    if ((r = expect("moved", w, moved, 3)))
        return r;
    CHECK(find(w, WM_SIZE) < 0, "WM_SIZE for a move");
    RECT wr;
    GetWindowRect(w, &wr);
    CHECK(wr.left == 80 && wr.top == 90, "GetWindowRect after the move: %ld %ld", wr.left, wr.top);
    log_clear();
    SetWindowPos(w, NULL, 0, 0, 400, 250, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
    static const UINT sized[] = {WM_WINDOWPOSCHANGING, WM_NCCALCSIZE, WM_WINDOWPOSCHANGED, WM_SIZE};
    if ((r = expect("sized", w, sized, 4)))
        return r;
    RECT cr;
    GetClientRect(w, &cr);
    int s = find(w, WM_SIZE);
    CHECK(LOWORD(msgs[s].l) == cr.right && HIWORD(msgs[s].l) == cr.bottom, "WM_SIZE's %ux%u, the client %ldx%ld",
          LOWORD(msgs[s].l), HIWORD(msgs[s].l), cr.right, cr.bottom);
    GetWindowRect(w, &wr);
    CHECK(wr.right - wr.left == 400 && wr.bottom - wr.top == 250, "the outer size");
    log_clear();
    ShowWindow(w, SW_HIDE);
    static const UINT hidden[] = {WM_SHOWWINDOW, WM_WINDOWPOSCHANGING, WM_WINDOWPOSCHANGED};
    if ((r = expect("hidden", w, hidden, 3)))
        return r;
    CHECK(msgs[find(w, WM_SHOWWINDOW)].w == FALSE && !IsWindowVisible(w), "hidden for good");
    DestroyWindow(w);
    return NULL;
}

/* DESTROYED: a visible window hidden first; WM_DESTROY parent first,
   WM_NCDESTROY child first */
static const char *msgs_destroy(void) {
    HWND w = top(WS_OVERLAPPEDWINDOW | WS_VISIBLE);
    HWND c = CreateWindowExW(0, L"WTLog", L"", WS_CHILD | WS_VISIBLE, 0, 0, 10, 10, w, NULL, inst, NULL);
    pump();
    log_clear();
    CHECK(DestroyWindow(w), "DestroyWindow");
    static const UINT gone[] = {WM_WINDOWPOSCHANGED, WM_DESTROY, WM_NCDESTROY};
    const char *r = expect("destroyed", w, gone, 3);
    if (r)
        return r;
    int pw = find(w, WM_WINDOWPOSCHANGED);
    CHECK(msgs[pw].pos & SWP_HIDEWINDOW, "hidden before WM_DESTROY");
    CHECK(find(w, WM_DESTROY) < find(c, WM_DESTROY), "WM_DESTROY parent first");
    CHECK(find(c, WM_NCDESTROY) < find(w, WM_NCDESTROY), "WM_NCDESTROY child first");
    CHECK(!IsWindow(w) && !IsWindow(c), "IsWindow after");
    CHECK(!DestroyWindow(w) && GetLastError() == ERROR_INVALID_WINDOW_HANDLE, "destroyed twice");
    return NULL;
}

/* TEXT, PAINTING, FOCUS */
static const char *msgs_text_paint_focus(void) {
    HWND w = top(WS_OVERLAPPEDWINDOW | WS_VISIBLE);
    HWND a = CreateWindowExW(0, L"WTLog", L"", WS_CHILD | WS_VISIBLE, 0, 0, 10, 10, w, NULL, inst, NULL);
    HWND b = CreateWindowExW(0, L"WTLog", L"", WS_CHILD | WS_VISIBLE, 20, 0, 10, 10, w, NULL, inst, NULL);
    pump();
    log_clear();
    CHECK(SetWindowTextW(w, L"Title"), "SetWindowTextW");
    WCHAR t[16];
    CHECK(GetWindowTextW(w, t, 16) == 5 && wcscmp(t, L"Title") == 0, "GetWindowTextW");
    CHECK(GetWindowTextLengthW(w) == 5, "GetWindowTextLengthW");
    static const UINT text[] = {WM_SETTEXT, WM_GETTEXT, WM_GETTEXTLENGTH};
    const char *r = expect("text", w, text, 3);
    if (r)
        return r;
    UpdateWindow(w);
    log_clear();
    InvalidateRect(w, NULL, TRUE);
    UpdateWindow(w);
    static const UINT paint[] = {WM_PAINT, WM_ERASEBKGND};
    if ((r = expect("painted", w, paint, 2)))
        return r;
    log_clear();
    UpdateWindow(w);
    CHECK(find(w, WM_PAINT) < 0, "WM_PAINT with nothing to paint");
    SetForegroundWindow(w);
    SetFocus(a);
    log_clear();
    CHECK(SetFocus(b) == a && GetFocus() == b, "SetFocus");
    int k = find(a, WM_KILLFOCUS), s = find(b, WM_SETFOCUS);
    CHECK(k >= 0 && s > k && (HWND)msgs[k].w == b && (HWND)msgs[s].w == a, "WM_KILLFOCUS then WM_SETFOCUS, each the other's");
    DestroyWindow(w);
    return NULL;
}

/* THE MESSAGE LOOP: posted in order, a timer, another thread's send,
   quitting with a code; subclassing */
static HWND target;

static DWORD WINAPI sender(LPVOID arg) {
    (void)arg;
    return (DWORD)SendMessageW(target, WM_USER + 5, 2, 3);
}

static LRESULT CALLBACK answer_proc(HWND h, UINT m, WPARAM w, LPARAM l) {
    if (m == WM_USER + 5)
        return (LRESULT)(w * 10 + l);
    return log_proc(h, m, w, l);
}

static WNDPROC old_proc;

static LRESULT CALLBACK sub_proc(HWND h, UINT m, WPARAM w, LPARAM l) {
    if (m == WM_USER + 9)
        return 99;
    return CallWindowProcW(old_proc, h, m, w, l);
}

static const char *message_loop(void) {
    HWND w = top(WS_OVERLAPPEDWINDOW);
    pump();
    for (int i = 0; i < 3; i++)
        PostMessageW(w, WM_USER + i, i, 0);
    MSG m;
    for (int i = 0; i < 3; i++)
        CHECK(PeekMessageW(&m, w, 0, 0, PM_REMOVE) && m.message == WM_USER + (UINT)i && m.wParam == (WPARAM)i, "posted in order");
    CHECK(!PeekMessageW(&m, w, WM_USER, WM_USER + 10, PM_NOREMOVE), "the queue empty");
    CHECK(SetTimer(w, 7, 20, NULL) == 7, "SetTimer");
    DWORD t0 = GetTickCount();
    BOOL got = FALSE;
    while (!got && GetTickCount() - t0 < 2000) {
        if (PeekMessageW(&m, w, WM_TIMER, WM_TIMER, PM_REMOVE))
            got = m.wParam == 7;
        else
            Sleep(5);
    }
    CHECK(got, "WM_TIMER 7");
    KillTimer(w, 7);
    SetWindowLongPtrW(w, GWLP_WNDPROC, (LONG_PTR)answer_proc);
    target = w;
    HANDLE th = CreateThread(NULL, 0, sender, NULL, 0, NULL);
    DWORD code = 0;
    t0 = GetTickCount();
    while (WaitForSingleObject(th, 0) == WAIT_TIMEOUT && GetTickCount() - t0 < 5000)
        MsgWaitForMultipleObjects(1, &th, FALSE, 100, QS_ALLINPUT), pump();
    CHECK(GetExitCodeThread(th, &code) && code == 23, "another thread's SendMessage answered: %lu", (unsigned long)code);
    CloseHandle(th);
    old_proc = (WNDPROC)SetWindowLongPtrW(w, GWLP_WNDPROC, (LONG_PTR)sub_proc);
    CHECK(old_proc == answer_proc, "SetWindowLongPtrW's old procedure");
    CHECK(SendMessageW(w, WM_USER + 9, 0, 0) == 99 && SendMessageW(w, WM_USER + 5, 4, 2) == 42, "subclassed, passing on");
    SetWindowLongPtrW(w, GWLP_USERDATA, 1234);
    CHECK(GetWindowLongPtrW(w, GWLP_USERDATA) == 1234, "GWLP_USERDATA");
    DestroyWindow(w);
    PostQuitMessage(5);
    CHECK(GetMessageW(&m, NULL, 0, 0) == 0 && m.message == WM_QUIT && m.wParam == 5, "PostQuitMessage's code");
    return NULL;
}

/* CONTROLS: a button's click, a sorted list, a combo box, an edit's
   change, notices to the parent */
static const char *controls(void) {
    HWND p = top(WS_OVERLAPPEDWINDOW | WS_VISIBLE);
    HWND btn = CreateWindowW(L"BUTTON", L"OK", WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON, 5, 5, 60, 24, p, (HMENU)11, inst, NULL);
    HWND chk = CreateWindowW(L"BUTTON", L"Check", WS_CHILD | WS_VISIBLE | BS_AUTOCHECKBOX, 5, 35, 80, 20, p, (HMENU)12, inst, NULL);
    HWND lb = CreateWindowW(L"LISTBOX", L"", WS_CHILD | WS_VISIBLE | LBS_SORT | LBS_NOTIFY, 100, 5, 80, 80, p, (HMENU)13, inst, NULL);
    HWND cb = CreateWindowW(L"COMBOBOX", L"", WS_CHILD | WS_VISIBLE | CBS_DROPDOWNLIST, 5, 60, 80, 100, p, (HMENU)14, inst, NULL);
    HWND ed = CreateWindowW(L"EDIT", L"", WS_CHILD | WS_VISIBLE | WS_BORDER, 5, 90, 90, 22, p, (HMENU)15, inst, NULL);
    CHECK(btn && chk && lb && cb && ed, "the controls made");
    pump();
    log_clear();
    SendMessageW(btn, BM_CLICK, 0, 0);
    pump();
    int c = find(p, WM_COMMAND);
    CHECK(c >= 0 && LOWORD(msgs[c].w) == 11 && HIWORD(msgs[c].w) == BN_CLICKED && (HWND)msgs[c].l == btn, "BN_CLICKED");
    SendMessageW(chk, BM_CLICK, 0, 0);
    CHECK(SendMessageW(chk, BM_GETCHECK, 0, 0) == BST_CHECKED && IsDlgButtonChecked(p, 12), "an auto check box checked");
    /* sorted as Windows sorts names: case last, punctuation first */
    const WCHAR *words[] = {L"banana", L"Apple", L"apple", L"_first", L"cherry"};
    for (int i = 0; i < 5; i++)
        SendMessageW(lb, LB_ADDSTRING, 0, (LPARAM)words[i]);
    WCHAR s[32];
    const WCHAR *order[] = {L"_first", L"apple", L"Apple", L"banana", L"cherry"};
    for (int i = 0; i < 5; i++) {
        SendMessageW(lb, LB_GETTEXT, i, (LPARAM)s);
        CHECK(wcscmp(s, order[i]) == 0, "a sorted list's item %d: %ls", i, s);
    }
    CHECK(SendMessageW(lb, LB_FINDSTRINGEXACT, -1, (LPARAM)L"CHERRY") == 4, "LB_FINDSTRINGEXACT, any case");
    log_clear();
    SendMessageW(lb, LB_SETCURSEL, 2, 0);
    CHECK(SendMessageW(lb, LB_GETCURSEL, 0, 0) == 2, "LB_SETCURSEL");
    c = find(p, WM_COMMAND);
    CHECK(c < 0, "LBN_SELCHANGE for a program's own change");
    SendMessageW(cb, CB_ADDSTRING, 0, (LPARAM)L"one");
    SendMessageW(cb, CB_ADDSTRING, 0, (LPARAM)L"two");
    log_clear();
    CHECK(SendMessageW(cb, CB_SETCURSEL, 1, 0) == 1 && SendMessageW(cb, CB_GETCURSEL, 0, 0) == 1, "CB_SETCURSEL");
    CHECK(find(p, WM_COMMAND) < 0, "CBN_SELCHANGE for a program's own change");
    GetWindowTextW(cb, s, 32);
    CHECK(wcscmp(s, L"two") == 0, "the combo box's text: %ls", s);
    SetWindowTextW(ed, L"hello");
    SendMessageW(ed, EM_SETSEL, 5, 5);
    log_clear();
    SendMessageW(ed, EM_REPLACESEL, FALSE, (LPARAM)L" world");
    c = find(p, WM_COMMAND);
    CHECK(c >= 0 && HIWORD(msgs[c].w) == EN_CHANGE && LOWORD(msgs[c].w) == 15, "EN_CHANGE");
    GetWindowTextW(ed, s, 32);
    CHECK(wcscmp(s, L"hello world") == 0, "EM_REPLACESEL: %ls", s);
    DWORD from = 0, to = 0;
    SendMessageW(ed, EM_GETSEL, (WPARAM)&from, (LPARAM)&to);
    CHECK(from == 11 && to == 11, "the caret after the replacement");
    DestroyWindow(p);
    return NULL;
}

/* DIALOGS: one from a template in memory, its first message, its
   result; a message box answered from another thread */
static INT_PTR CALLBACK dlg_proc(HWND h, UINT m, WPARAM w, LPARAM l) {
    (void)w;
    if (m == WM_INITDIALOG) {
        if (l != 42)
            EndDialog(h, 1);
        SetDlgItemInt(h, 100, 1234, FALSE);
        BOOL ok = FALSE;
        UINT v = GetDlgItemInt(h, 100, &ok, FALSE);
        EndDialog(h, ok && v == 1234 && GetDlgItem(h, 100) ? 7 : 2);
        return TRUE;
    }
    return FALSE;
}

/* a dialog with one edit (ID 100), no font */
static WORD tmpl[128];

static const void *dialog_template(void) {
    memset(tmpl, 0, sizeof tmpl);
    DLGTEMPLATE *d = (DLGTEMPLATE *)tmpl;
    d->style = WS_POPUP | WS_CAPTION | WS_SYSMENU | DS_MODALFRAME;
    d->cdit = 1;
    d->cx = 160;
    d->cy = 60;
    WORD *p = (WORD *)(d + 1);
    *p++ = 0; /* no menu */
    *p++ = 0; /* the dialog class */
    for (const WCHAR *t = L"WT Dialog"; (*p++ = *t++);) {
    }
    p = (WORD *)(((uintptr_t)p + 3) & ~(uintptr_t)3);
    DLGITEMTEMPLATE *it = (DLGITEMTEMPLATE *)p;
    it->style = WS_CHILD | WS_VISIBLE | WS_BORDER;
    it->x = 5;
    it->y = 5;
    it->cx = 80;
    it->cy = 12;
    it->id = 100;
    p = (WORD *)(it + 1);
    *p++ = 0xFFFF;
    *p++ = 0x0081; /* EDIT */
    *p++ = 0;      /* no text */
    *p++ = 0;      /* no creation data */
    return tmpl;
}

static DWORD main_thread;

/* After a while: the first visible window of the main thread gets
   WM_COMMAND id (a dialog's button pressed) */
struct press {
    UINT id;
    const WCHAR *title;
};

static BOOL CALLBACK first_visible(HWND h, LPARAM lp) {
    if (IsWindowVisible(h)) {
        *(HWND *)lp = h;
        return FALSE;
    }
    return TRUE;
}

static DWORD WINAPI presser(LPVOID arg) {
    struct press *p = arg;
    for (int i = 0; i < 100; i++) {
        Sleep(50);
        HWND h = p->title ? FindWindowW(NULL, p->title) : NULL;
        if (!h)
            EnumThreadWindows(main_thread, first_visible, (LPARAM)&h);
        if (h) {
            Sleep(100);
            PostMessageW(h, WM_COMMAND, MAKEWPARAM(p->id, BN_CLICKED), 0);
            return 1;
        }
    }
    return 0;
}

/* EDITS OF MANY LINES: WM_SETTEXT tells nothing, as Windows; a rich
   edit's character formats and its text with \r between lines */
static int changes(HWND p) {
    int n = 0;
    for (int i = 0; i < nmsgs; i++)
        n += msgs[i].h == p && msgs[i].m == WM_COMMAND && HIWORD(msgs[i].w) == EN_CHANGE;
    return n;
}

static const char *rich_edit(void) {
    HWND p = top(WS_OVERLAPPEDWINDOW | WS_VISIBLE);
    HWND ml = CreateWindowW(L"EDIT", L"", WS_CHILD | WS_VISIBLE | ES_MULTILINE, 5, 5, 200, 60, p, (HMENU)16, inst, NULL);
    LoadLibraryW(L"Msftedit.dll");
    HWND re = CreateWindowExW(0, MSFTEDIT_CLASS, L"", WS_CHILD | WS_VISIBLE | ES_MULTILINE, 5, 70, 300, 100, p, (HMENU)17, inst, NULL);
    CHECK(ml && re, "the edits made");
    pump();
    log_clear();
    SetWindowTextW(ml, L"one\r\ntwo");
    pump();
    CHECK(changes(p) == 0, "EN_CHANGE for a multi-line edit's WM_SETTEXT");
    SetWindowTextW(re, L"select 1\r\nfrom t");
    CHARFORMAT2W cf = {sizeof cf};
    cf.dwMask = CFM_COLOR | CFM_BOLD;
    cf.dwEffects = CFE_AUTOCOLOR;
    CHECK(SendMessageW(re, EM_SETCHARFORMAT, SCF_ALL, (LPARAM)&cf), "EM_SETCHARFORMAT, SCF_ALL");
    SendMessageW(re, EM_SETSEL, 0, 6);
    cf.dwEffects = CFE_BOLD;
    cf.crTextColor = RGB(0, 0, 200);
    CHECK(SendMessageW(re, EM_SETCHARFORMAT, SCF_SELECTION, (LPARAM)&cf), "EM_SETCHARFORMAT, SCF_SELECTION");
    CHARFORMAT2W got = {sizeof got};
    SendMessageW(re, EM_SETSEL, 1, 3);
    SendMessageW(re, EM_GETCHARFORMAT, SCF_SELECTION, (LPARAM)&got);
    CHECK((got.dwMask & CFM_BOLD) && (got.dwEffects & CFE_BOLD) && !(got.dwEffects & CFE_AUTOCOLOR) && got.crTextColor == RGB(0, 0, 200),
          "EM_GETCHARFORMAT: %lx %lx %lx", got.dwMask, got.dwEffects, got.crTextColor);
    SendMessageW(re, EM_SETSEL, 4, 9);
    SendMessageW(re, EM_GETCHARFORMAT, SCF_SELECTION, (LPARAM)&got);
    CHECK(!(got.dwMask & CFM_BOLD), "a selection of both: %lx", got.dwMask);
    WCHAR t[64];
    GETTEXTEX gt = {sizeof t, GT_DEFAULT, 1200, NULL, NULL};
    LRESULT n = SendMessageW(re, EM_GETTEXTEX, (WPARAM)&gt, (LPARAM)t);
    CHECK(n == 15 && wcscmp(t, L"select 1\rfrom t") == 0, "EM_GETTEXTEX: %d %ls", (int)n, t);
    gt.flags = GT_USECRLF;
    CHECK(SendMessageW(re, EM_GETTEXTEX, (WPARAM)&gt, (LPARAM)t) == 16, "EM_GETTEXTEX, GT_USECRLF");
    DestroyWindow(p);
    return NULL;
}

/* EDIT EXTRAS: a sideways bar over long lines, a combo after typing */
static const char *edit_extras(void) {
    HWND p = top(WS_OVERLAPPEDWINDOW | WS_VISIBLE);
    HWND ed = CreateWindowW(L"EDIT", L"", WS_CHILD | WS_VISIBLE | ES_MULTILINE | ES_AUTOHSCROLL | WS_HSCROLL, 5, 5, 200, 80, p,
                            (HMENU)18, inst, NULL);
    HWND cb = CreateWindowW(L"COMBOBOX", L"", WS_CHILD | WS_VISIBLE | CBS_DROPDOWN, 5, 100, 150, 120, p, (HMENU)19, inst, NULL);
    CHECK(ed && cb, "the controls made");
    SetWindowTextW(ed, L"0123456789012345678901234567890123456789012345678901234567890123456789\r\nshort");
    pump();
    SCROLLINFO si = {sizeof si, SIF_ALL};
    CHECK(GetScrollInfo(ed, SB_HORZ, &si) && si.nMax > (int)si.nPage, "a sideways bar: max %d, page %u", si.nMax, si.nPage);
    SendMessageW(ed, WM_HSCROLL, SB_RIGHT, 0);
    pump();
    GetScrollInfo(ed, SB_HORZ, &si);
    CHECK(si.nPos > 0, "SB_RIGHT moved it: %d", si.nPos);
    SendMessageW(cb, CB_ADDSTRING, 0, (LPARAM)L"INTEGER");
    SendMessageW(cb, CB_ADDSTRING, 0, (LPARAM)L"TEXT");
    SendMessageW(cb, CB_SETCURSEL, 0, 0);
    HWND in = FindWindowExW(cb, NULL, L"Edit", NULL);
    CHECK(in != NULL, "the combo edit");
    SendMessageW(in, WM_CHAR, 'X', 0);
    pump();
    CHECK(SendMessageW(cb, CB_GETCURSEL, 0, 0) == CB_ERR, "CB_GETCURSEL after typing: %d", (int)SendMessageW(cb, CB_GETCURSEL, 0, 0));
    DestroyWindow(p);
    return NULL;
}

static const char *dialogs(void) {
    INT_PTR r = DialogBoxIndirectParamW(inst, (LPCDLGTEMPLATEW)dialog_template(), NULL, dlg_proc, 42);
    CHECK(r == 7, "DialogBoxIndirectParamW's result %ld", (long)r);
    static struct press no = {IDNO, L"WT Question"};
    HANDLE th = CreateThread(NULL, 0, presser, &no, 0, NULL);
    int answer = MessageBoxW(NULL, L"Answer no?", L"WT Question", MB_YESNO | MB_ICONQUESTION);
    WaitForSingleObject(th, 5000);
    CloseHandle(th);
    CHECK(answer == IDNO, "MessageBoxW's answer %d", answer);
    return NULL;
}

/* SIZES AND PLACES: the client a frame leaves, screen coordinates,
   the work area, metrics */
static const char *geometry(void) {
    RECT want = {0, 0, 320, 200};
    CHECK(AdjustWindowRectEx(&want, WS_OVERLAPPEDWINDOW, FALSE, 0), "AdjustWindowRectEx");
    HWND w = CreateWindowExW(0, L"WTLog", L"", WS_OVERLAPPEDWINDOW, 10, 10, want.right - want.left, want.bottom - want.top, NULL,
                             NULL, inst, NULL);
    RECT cr;
    GetClientRect(w, &cr);
    CHECK(cr.right == 320 && cr.bottom == 200, "a client from AdjustWindowRectEx: %ldx%ld", cr.right, cr.bottom);
    POINT pt = {0, 0};
    ClientToScreen(w, &pt);
    RECT wr;
    GetWindowRect(w, &wr);
    CHECK(pt.x == wr.left - want.left && pt.y == wr.top - want.top, "ClientToScreen inside the frame");
    POINT back = pt;
    ScreenToClient(w, &back);
    CHECK(back.x == 0 && back.y == 0, "ScreenToClient");
    RECT work;
    CHECK(SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0) && work.right > 0 && work.right <= GetSystemMetrics(SM_CXSCREEN),
          "SPI_GETWORKAREA");
    CHECK(GetSystemMetrics(SM_CXSCREEN) >= 640 && GetSystemMetrics(SM_CYCAPTION) > 0, "GetSystemMetrics");
    HMONITOR mon = MonitorFromWindow(w, MONITOR_DEFAULTTONEAREST);
    MONITORINFO mi = {sizeof mi};
    CHECK(mon && GetMonitorInfoW(mon, &mi) && mi.rcMonitor.right == GetSystemMetrics(SM_CXSCREEN), "GetMonitorInfoW");
    CHECK(LoadCursorW(NULL, (LPCWSTR)IDC_ARROW) && LoadIconW(NULL, (LPCWSTR)IDI_APPLICATION), "stock cursors and icons");
    DestroyWindow(w);
    return NULL;
}

/* THE CLIPBOARD: text set as Unicode, read as 8-bit too */
static const char *clipboard(void) {
    HWND w = top(WS_OVERLAPPEDWINDOW);
    CHECK(OpenClipboard(w), "OpenClipboard");
    CHECK(EmptyClipboard(), "EmptyClipboard");
    HGLOBAL g = GlobalAlloc(GMEM_MOVEABLE, 16);
    wcscpy(GlobalLock(g), L"Grüße");
    GlobalUnlock(g);
    CHECK(SetClipboardData(CF_UNICODETEXT, g) == g, "SetClipboardData");
    CHECK(CloseClipboard(), "CloseClipboard");
    CHECK(IsClipboardFormatAvailable(CF_UNICODETEXT) && IsClipboardFormatAvailable(CF_TEXT), "the formats offered");
    CHECK(OpenClipboard(w), "OpenClipboard again");
    HANDLE t = GetClipboardData(CF_TEXT);
    CHECK(t && strlen(GlobalLock(t)) >= 5, "CF_TEXT made from CF_UNICODETEXT");
    GlobalUnlock(t);
    CHECK(GetClipboardOwner() == w, "GetClipboardOwner");
    CloseClipboard();
    UINT fmt = RegisterClipboardFormatW(L"WT Format");
    CHECK(fmt >= 0xC000 && RegisterClipboardFormatW(L"WT Format") == fmt, "RegisterClipboardFormatW");
    WCHAR name[32];
    CHECK(GetClipboardFormatNameW(fmt, name, 32) == 9 && wcscmp(name, L"WT Format") == 0, "GetClipboardFormatNameW");
    /* the old program's: text there as two formats */
    OpenClipboard(NULL);
    EmptyClipboard();
    HGLOBAL a = GlobalAlloc(GMEM_MOVEABLE, 3);
    memcpy(GlobalLock(a), "hi", 3);
    GlobalUnlock(a);
    SetClipboardData(CF_TEXT, a);
    UINT first = EnumClipboardFormats(0);
    UINT second = EnumClipboardFormats(first);
    UINT pri[2] = {CF_BITMAP, CF_TEXT};
    CHECK(first == CF_UNICODETEXT && second == CF_TEXT && EnumClipboardFormats(second) == 0, "EnumClipboardFormats");
    CHECK(GetPriorityClipboardFormat(pri, 2) == CF_TEXT, "GetPriorityClipboardFormat");
    CloseClipboard();
    DestroyWindow(w);
    return NULL;
}

/* CLASSES, PROPERTIES, FINDING WINDOWS */
static int seen;

static BOOL CALLBACK count_mine(HWND h, LPARAM lp) {
    if (h == (HWND)lp)
        seen++;
    return TRUE;
}

static const char *classes_props(void) {
    WNDCLASSEXW wc = {sizeof wc};
    wc.lpfnWndProc = log_proc;
    wc.hInstance = inst;
    wc.lpszClassName = L"WTLog";
    CHECK(!RegisterClassExW(&wc) && GetLastError() == ERROR_CLASS_ALREADY_EXISTS, "a class registered twice");
    WNDCLASSEXW got = {sizeof got};
    CHECK(GetClassInfoExW(inst, L"WTLog", &got) && got.lpfnWndProc == log_proc, "GetClassInfoExW");
    CHECK(GetClassInfoExW(NULL, L"BUTTON", &got), "a system class");
    HWND w = CreateWindowExW(0, L"WTLog", L"WT Findme", WS_OVERLAPPED, 0, 0, 50, 50, NULL, NULL, inst, NULL);
    WCHAR cls[16];
    CHECK(GetClassNameW(w, cls, 16) == 5 && wcscmp(cls, L"WTLog") == 0, "GetClassNameW");
    CHECK(FindWindowW(L"WTLog", L"WT Findme") == w && FindWindowW(NULL, L"WT Findme") == w, "FindWindowW");
    EnumWindows(count_mine, (LPARAM)w);
    CHECK(seen == 1, "EnumWindows saw it %d times", seen);
    CHECK(SetPropW(w, L"WTProp", (HANDLE)77) && GetPropW(w, L"WTProp") == (HANDLE)77, "SetPropW, GetPropW");
    CHECK(RemovePropW(w, L"WTProp") == (HANDLE)77 && GetPropW(w, L"WTProp") == NULL, "RemovePropW");
    DWORD pid = 0;
    CHECK(GetWindowThreadProcessId(w, &pid) == GetCurrentThreadId() && pid == GetCurrentProcessId(), "GetWindowThreadProcessId");
    DestroyWindow(w);
    CHECK(CreateWindowExW(0, L"NoSuchClass", L"", 0, 0, 0, 1, 1, NULL, NULL, inst, NULL) == NULL &&
              GetLastError() == ERROR_CANNOT_FIND_WND_CLASS,
          "an unknown class");
    return NULL;
}

/* MENUS: made, changed (A forms), checked, read back */
static const char *menus(void) {
    char s[64];
    HMENU menu = CreateMenu(), sub = CreatePopupMenu();
    CHECK(menu && sub, "CreateMenu");
    AppendMenuA(menu, MF_STRING, 10, "Open");
    ModifyMenuA(menu, 10, MF_BYCOMMAND | MF_STRING, 11, "\xc3\x96" "ffnen");
    CHECK(IsMenu(menu) && GetMenuStringA(menu, 11, s, sizeof s, MF_BYCOMMAND) == 7 && strcmp(s, "\xc3\x96" "ffnen") == 0,
          "menu A forms: %s", s);
    MENUITEMINFOA mi = {sizeof mi, MIIM_STRING};
    char t[8];
    mi.dwTypeData = t;
    mi.cch = sizeof t;
    CHECK(GetMenuItemInfoA(menu, 0, TRUE, &mi) && mi.cch == 7, "GetMenuItemInfoA");
    AppendMenuW(sub, MF_STRING, 21, L"&Word wrap");
    AppendMenuW(sub, MF_SEPARATOR, 0, NULL);
    AppendMenuW(sub, MF_STRING | MF_GRAYED, 22, L"Undo");
    AppendMenuW(menu, MF_POPUP, (UINT_PTR)sub, L"&View");
    CHECK(GetMenuItemCount(menu) == 2 && GetMenuItemCount(sub) == 3 && GetSubMenu(menu, 1) == sub, "GetMenuItemCount");
    CHECK(ModifyMenuW(menu, 1, MF_BYPOSITION, 0, L"&Ansicht") && GetSubMenu(menu, 1) == sub, "a renamed menu keeps its submenu");
    CHECK(CheckMenuItem(menu, 21, MF_BYCOMMAND | MF_CHECKED) == MF_UNCHECKED && (GetMenuState(menu, 21, MF_BYCOMMAND) & MF_CHECKED),
          "CheckMenuItem through the submenu");
    CHECK(GetMenuState(sub, 22, MF_BYCOMMAND) & MF_GRAYED, "a grayed item");
    CHECK(EnableMenuItem(sub, 22, MF_BYCOMMAND | MF_ENABLED) == MF_GRAYED && !(GetMenuState(sub, 22, MF_BYCOMMAND) & MF_GRAYED),
          "EnableMenuItem");
    CHECK(GetMenuItemID(sub, 0) == 21 && GetMenuItemID(sub, 1) == 0, "GetMenuItemID");
    HWND w = CreateWindowExW(0, L"WTLog", L"", WS_OVERLAPPEDWINDOW, 0, 0, 200, 150, NULL, menu, inst, NULL);
    CHECK(GetMenu(w) == menu, "a window's menu");
    RECT before, after;
    GetClientRect(w, &before);
    SetMenu(w, NULL);
    GetClientRect(w, &after);
    CHECK(after.bottom > before.bottom, "the client grows without the menu bar");
    DestroyWindow(w);
    DestroyMenu(menu);
    CHECK(!IsMenu(menu), "IsMenu after DestroyMenu");
    return NULL;
}

/* WSPRINTF as Windows' own programs reach it: by GetProcAddress, in
   Windows' calling convention (x64's varargs in registers, then the
   stack) */
#if defined(__x86_64__)
#define WIN_CONV __attribute__((ms_abi))
#else
#define WIN_CONV
#endif
/* an argument's slot: pointer-sized (8 bytes but on x86) */
typedef uintptr_t slot_t;
typedef int(WIN_CONV *wsp_a)(char *, const char *, ...);
typedef int(WIN_CONV *wsp_w)(WCHAR *, const WCHAR *, ...);
typedef int(WINAPI *wvsp_a)(char *, const char *, const void *);

static const char *wsprintf_(void) {
    HMODULE user = LoadLibraryA("USER32.DLL");
    wsp_a fa = (wsp_a)GetProcAddress(user, "wsprintfA");
    wsp_w fw = (wsp_w)GetProcAddress(user, "wsprintfW");
    wvsp_a va = (wvsp_a)GetProcAddress(user, "wvsprintfA");
    CHECK(fa && fw && va, "GetProcAddress");
    char s[1100];
    int n = fa(s, "%d|%5s|%-4x|%#X|%I64u|%c|%ls|%.3d", -42, "ab", 0xff, 0xbeef, (unsigned long long)1 << 40, 'Z', L"wide", 7);
    const char *want = "-42|   ab|ff  |0XBEEF|1099511627776|Z|wide|007";
    CHECK(strcmp(s, want) == 0 && n == (int)strlen(want), "wsprintfA: %s", s);
    WCHAR ws[64];
    n = fw(ws, L"%s-%u-%hs", L"été", 12u, "na");
    CHECK(n == 9 && ws[0] == 0xE9 && ws[4] == '1' && ws[7] == 'n' && ws[9] == 0, "wsprintfW");
    slot_t args[2] = {(slot_t)5, (slot_t)(uintptr_t) "x"};
    n = va(s, "%d%s", args);
    CHECK(strcmp(s, "5x") == 0 && n == 2, "wvsprintfA: %s", s);
    static char big[2000];
    memset(big, 'q', sizeof big - 1);
    n = fa(s, "%s", big);
    CHECK(n == 1023 && s[1023] == 0, "the 1024 limit");
    return NULL;
}

/* OEM TEXT: "Grüße ░▒▓" to code page 437 and back */
static const char *oem_text(void) {
    const char *utf8 = "Gr\xc3\xbc\xc3\x9f" "e \xe2\x96\x91\xe2\x96\x92\xe2\x96\x93";
    const char want_oem[] = "Gr\x81\xe1" "e \xb0\xb1\xb2";
    char oem[32], back[32];
    WCHAR wide[32];
    CHECK(CharToOemA(utf8, oem) && strcmp(oem, want_oem) == 0, "CharToOemA");
    CHECK(OemToCharW(oem, wide) && wcscmp(wide, L"Grüße ░▒▓") == 0, "OemToCharW");
    memset(oem, 'x', sizeof oem);
    CHECK(CharToOemBuffA(utf8, oem, (DWORD)strlen(utf8)) && memcmp(oem, want_oem, 9) == 0 && oem[9] == 0 && oem[17] == 'x',
          "CharToOemBuffA's length");
    memset(back, 'x', sizeof back);
    CHECK(OemToCharBuffA(want_oem, back, 9) && memcmp(back, "Gr\xc3\xbc\xc3\x9f" "e ", 8) == 0 && back[8] == 0 && back[9] == 'x',
          "OemToCharBuffA's length");
    CHECK(CharToOemBuffW(L"été", oem, 3) && memcmp(oem, "\x82t\x82", 3) == 0, "CharToOemBuffW");
    CHECK(OemToCharA("\x82t\x82", back) && strcmp(back, "\xc3\xa9t") == 0, "OemToCharA in place");
    CHECK(IsCharAlphaA('a') && !IsCharAlphaA('1') && IsCharLowerA('a') && !IsCharLowerA('A') && IsCharUpperA('A'), "IsCharA");
    return NULL;
}

/* THE KEYBOARD: a 101-key one, the US layout, keys and names */
static const char *keyboard(void) {
    CHECK(GetKeyboardType(0) == 4 && GetKeyboardType(1) == 0 && GetKeyboardType(2) == 12, "GetKeyboardType");
    HKL hkl = GetKeyboardLayout(0);
    char name[KL_NAMELENGTH];
    CHECK(GetKeyboardLayoutNameA(name) && strcmp(name, "00000409") == 0, "GetKeyboardLayoutNameA");
    CHECK(LoadKeyboardLayoutA("00000409", KLF_ACTIVATE) == hkl && LoadKeyboardLayoutW(L"00000407", 0) == hkl, "LoadKeyboardLayout");
    CHECK(VkKeyScanExA('a', hkl) == VkKeyScanA('a') && VkKeyScanExW(L'?', hkl) == VkKeyScanW(L'?'), "VkKeyScanEx");
    UINT scan = MapVirtualKeyExA('A', MAPVK_VK_TO_VSC, hkl);
    CHECK(scan && scan == MapVirtualKeyA('A', MAPVK_VK_TO_VSC) && MapVirtualKeyExW(scan, MAPVK_VSC_TO_VK, hkl) == 'A', "MapVirtualKeyEx");
    CHECK(GetKeyNameTextA((LONG)(scan << 16), name, sizeof name) == 1 && strcmp(name, "A") == 0, "GetKeyNameTextA");
    BYTE keys[256] = {0};
    WORD ch = 0;
    keys[VK_SHIFT] = 0x80;
    CHECK(ToAsciiEx('A', scan, keys, &ch, 0, hkl) == 1 && ch == 'A', "ToAsciiEx");
    WCHAR wc[4];
    keys[VK_SHIFT] = 0;
    CHECK(ToUnicode('A', scan, keys, wc, 4, 0) == 1 && wc[0] == 'a', "ToUnicode without Shift");
    CHECK(ImmGetVirtualKey(NULL) == VK_PROCESSKEY && ImmGetIMEFileNameA(hkl, name, sizeof name) == 0, "IMM");
    CHECK(!InSendMessage() && InSendMessageEx(NULL) == ISMEX_NOSEND && !ReplyMessage(0), "InSendMessage");
    SetMessageExtraInfo(5);
    CHECK(GetMessageExtraInfo() == 5 && SetMessageExtraInfo(0) == 5, "MessageExtraInfo");
    CHECK(AttachThreadInput(1, 2, TRUE), "AttachThreadInput");
    return NULL;
}

/* DRAWSTATE, SCROLLDC: drawing helpers on a memory DC */
static const char *drawing_helpers(void) {
    HDC dc = CreateCompatibleDC(NULL);
    HBITMAP bmp = CreateBitmap(64, 32, 1, 32, NULL);
    HGDIOBJ old = SelectObject(dc, bmp);
    PatBlt(dc, 0, 0, 64, 32, WHITENESS);
    HBRUSH red = CreateSolidBrush(RGB(255, 0, 0));
    CHECK(DrawStateW(dc, red, NULL, (LPARAM)L"Hi", 0, 2, 2, 0, 0, DST_TEXT | DSS_MONO), "DrawStateW");
    int reds = 0;
    for (int y = 0; y < 32; y++)
        for (int x = 0; x < 64; x++)
            reds += GetPixel(dc, x, y) == RGB(255, 0, 0);
    CHECK(reds && GetPixel(dc, 63, 31) == RGB(255, 255, 255), "DrawStateW's colour");
    CHECK(DrawStateA(dc, NULL, NULL, (LPARAM) "Hi", 0, 2, 2, 0, 0, DST_TEXT | DSS_DISABLED), "DrawStateA disabled");
    CHECK(WindowFromDC(dc) == NULL, "WindowFromDC");
    PatBlt(dc, 0, 0, 64, 32, WHITENESS);
    SetPixel(dc, 2, 2, RGB(0, 0, 0));
    RECT all = {0, 0, 16, 16}, update;
    CHECK(ScrollDC(dc, 4, 0, &all, &all, NULL, &update), "ScrollDC");
    CHECK(GetPixel(dc, 6, 2) == RGB(0, 0, 0) && update.left == 0 && update.right == 4 && update.top == 0 && update.bottom == 16,
          "ScrollDC's result");
    RECT fr = {20, 20, 30, 30};
    CHECK(FillRect(dc, &fr, GetSysColorBrush(COLOR_WINDOW)) && DrawEdge(dc, &fr, EDGE_SUNKEN, BF_RECT), "DrawEdge");
    SelectObject(dc, old);
    DeleteObject(bmp);
    DeleteObject(red);
    DeleteDC(dc);
    return NULL;
}

/* DESKTOPS, WINDOW STATIONS, RAW INPUT, DEVICE NOTICES */
static const char *desktops_input(void) {
    char name[KL_NAMELENGTH + 16];
    HDESK desk = OpenInputDesktop(0, FALSE, DESKTOP_READOBJECTS);
    CHECK(desk && desk == GetThreadDesktop(GetCurrentThreadId()) && GetUserObjectInformationA(desk, UOI_NAME, name, sizeof name, NULL) &&
              strcmp(name, "Default") == 0,
          "OpenInputDesktop");
    CHECK(OpenDesktopW(L"default", 0, FALSE, 0) == desk && CreateDesktopA("Other", NULL, NULL, 0, 0, NULL) == NULL && SetThreadDesktop(desk),
          "desktops");
    WCHAR wname[32];
    DWORD need = 0;
    CHECK(GetUserObjectInformationW(GetProcessWindowStation(), UOI_NAME, wname, sizeof wname, &need) && wcscmp(wname, L"WinSta0") == 0 &&
              need == 16,
          "the window station's name");
    USEROBJECTFLAGS uf;
    CHECK(GetUserObjectInformationA(desk, UOI_FLAGS, &uf, sizeof uf, &need) && (uf.dwFlags & WSF_VISIBLE), "UOI_FLAGS");
    HWINSTA sta = OpenWindowStationA("WinSta0", FALSE, WINSTA_ENUMERATE);
    CHECK(sta && sta == GetProcessWindowStation() && CreateWindowStationW(L"Other", 0, 0, NULL) == NULL && SetProcessWindowStation(sta) &&
              CloseWindowStation(sta),
          "window stations");
    RAWINPUTDEVICELIST list[2];
    UINT n = 2, size;
    CHECK(GetRawInputDeviceList(list, &n, sizeof list[0]) == 2, "GetRawInputDeviceList");
    for (int i = 0; i < 2; i++) {
        RID_DEVICE_INFO info;
        size = sizeof info;
        info.cbSize = sizeof info;
        CHECK(GetRawInputDeviceInfoA(list[i].hDevice, RIDI_DEVICEINFO, &info, &size) == sizeof info && info.dwType == list[i].dwType,
              "RIDI_DEVICEINFO");
        size = 0;
        CHECK(GetRawInputDeviceInfoW(list[i].hDevice, RIDI_DEVICENAME, NULL, &size) == 0 && size >= 8, "RIDI_DEVICENAME's size");
        WCHAR dev[128];
        size = 128;
        CHECK(GetRawInputDeviceInfoW(list[i].hDevice, RIDI_DEVICENAME, dev, &size) == wcslen(dev) + 1, "RIDI_DEVICENAME");
    }
    DEV_BROADCAST_DEVICEINTERFACE_W filter = {sizeof filter, DBT_DEVTYP_DEVICEINTERFACE};
    HDEVNOTIFY dn = RegisterDeviceNotificationW(GetDesktopWindow(), &filter, DEVICE_NOTIFY_WINDOW_HANDLE | DEVICE_NOTIFY_ALL_INTERFACE_CLASSES);
    CHECK(dn && UnregisterDeviceNotification(dn), "RegisterDeviceNotificationW");
    return NULL;
}

/* DPI AWARENESS as a program asks for it at its start (last: the
   windows after it in screen pixels) */
static const char *dpi_awareness(void) {
    CHECK(SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2), "SetProcessDpiAwarenessContext");
    DPI_AWARENESS_CONTEXT c = GetThreadDpiAwarenessContext();
    CHECK(IsValidDpiAwarenessContext(c) && GetAwarenessFromDpiAwarenessContext(c) == DPI_AWARENESS_PER_MONITOR_AWARE &&
              AreDpiAwarenessContextsEqual(c, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2),
          "the context asked for");
    CHECK(IsProcessDPIAware(), "IsProcessDPIAware");
    HDC screen = GetDC(NULL);
    int caps = GetDeviceCaps(screen, LOGPIXELSY);
    ReleaseDC(NULL, screen);
    CHECK(caps == (int)GetDpiForSystem(), "LOGPIXELSY %d, GetDpiForSystem %u", caps, GetDpiForSystem());
    SetLastError(0);
    CHECK(!SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_UNAWARE) && GetLastError() == ERROR_ACCESS_DENIED,
          "unaware again: error %lu", GetLastError());
    CHECK(!IsValidDpiAwarenessContext((DPI_AWARENESS_CONTEXT)(INT_PTR)7), "an invalid context");
    HWND w = CreateWindowExW(0, L"WTLog", L"", WS_OVERLAPPEDWINDOW, 0, 0, 100, 100, NULL, NULL, NULL, NULL);
    CHECK(w && AreDpiAwarenessContextsEqual(GetWindowDpiAwarenessContext(w), c), "a window's context");
    DestroyWindow(w);
    return NULL;
}

static const struct wt_case cases[] = {
    CASE(msgs_create), CASE(msgs_show_move_size), CASE(msgs_destroy), CASE(msgs_text_paint_focus), CASE(message_loop),
    CASE(controls),    CASE(rich_edit),           CASE(edit_extras),           CASE(dialogs),             CASE(geometry),     CASE(clipboard),             CASE(classes_props),
    CASE(menus),       CASE(wsprintf_),           CASE(oem_text),     CASE(keyboard),              CASE(drawing_helpers),
    CASE(desktops_input), CASE(dpi_awareness),
};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)b, (void)c, (void)d;
    inst = a;
    main_thread = GetCurrentThreadId();
    WNDCLASSEXW wc = {sizeof wc};
    wc.lpfnWndProc = log_proc;
    wc.hInstance = inst;
    wc.hCursor = LoadCursorW(NULL, (LPCWSTR)IDC_ARROW);
    wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
    wc.lpszClassName = L"WTLog";
    if (!RegisterClassExW(&wc)) {
        wt_line("USER FAIL 1 of 1: RegisterClassExW");
        return 1;
    }
    return wt_main("USER", cases, COUNT(cases));
}
