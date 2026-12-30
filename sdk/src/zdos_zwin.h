/* ZWIN's protocol for C; apps/zdos/zwin.zig is the Zig side (the
 * two must match): windows of the window server for programs that
 * draw their own pictures. Win32 programs use USER.ZDL. */
#ifndef ZDOS_ZWIN_H
#define ZDOS_ZWIN_H
#pragma GCC system_header

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include "zdos.h"

#define ZWIN_MAGIC 0x4E49575Au
#define ZWIN_VERSION 3u
#define ZWIN_CLIENTS 64
#define ZWIN_EVENTS 256
#define ZWIN_TITLE 120

enum {
    ZWIN_OP_CREATE = 1, ZWIN_OP_DESTROY, ZWIN_OP_SHOW, ZWIN_OP_SET_TITLE, ZWIN_OP_PRESENT,
    ZWIN_OP_SURFACE, ZWIN_OP_MOVE, ZWIN_OP_ACTIVATE, ZWIN_OP_INFO,
    /* the clipboard's text (UTF-8): set from ptr, len; get into ptr,
       at most len (the reply's len: all there is) */
    ZWIN_OP_CLIP_SET = 10, ZWIN_OP_CLIP_GET = 11,
    /* window: restored (from minimized) and active; minimized */
    ZWIN_OP_RESTORE = 13, ZWIN_OP_MINIMIZE = 14,
    /* flags 1: the pointer over the client's windows, 0: none there;
       2 ... 5: resizing's (left-right, up-down, the diagonals) */
    ZWIN_OP_POINTER = 21,
    /* flags 1: full screen (no frame, over the panel while active),
       0: back; the reply: the new picture */
    ZWIN_OP_FULLSCREEN = 22,
    /* x the owner (another of the client's windows, 0 none): kept
       above it; flags 1 modal: the owner takes no clicks then */
    ZWIN_OP_SET_OWNER = 23,
    /* the client's own pointer picture: ptr, len its pixels (uint32_t
       0xAARRGGBB, top down, w x h at most 128 x 128, blended by their
       alpha), screen pixels at every scale; x, y its point; w 0:
       none. Shape 8 from then on */
    ZWIN_OP_POINTER_IMAGE = 25,
    /* flags 1: ZWIN_RAW_MOUSE events while a client window is active;
       2: the pointer stays in it meanwhile; 0: no more */
    ZWIN_OP_RAW_INPUT = 26,
    /* the window's shape: ptr, len its rectangles (zwin_rect: left, top,
       right, bottom) from the frame's top left, in the window's units;
       len 0: the whole frame. Drawing and clicks keep inside them */
    ZWIN_OP_SHAPE = 27,
    /* see-through: flags ZWIN_LAYER_* (0: opaque), x the alpha
       (0-255), y the colour key (0x00RRGGBB); see-through pixels take
       no clicks */
    ZWIN_OP_LAYERED = 28,
    /* the whole picture as a GPU texture: x the handle
       (zdos_gl_picture), w, h the size of the client area; shown until
       the next one or a present */
    ZWIN_OP_PICTURE = 29,
    /* the pointer to x, y in the window's client area; only while it
       is active */
    ZWIN_OP_POINTER_MOVE = 30,
    /* the window's frame: flags 0 the theme's, 1 light, 2 dark */
    ZWIN_OP_FRAME_LOOK = 38,
    /* drag and drop (apps/zdos/zwin.zig): start (ptr, len the data,
       flags the effects | the format << 8, the left button held),
       the target's answer (flags the effect, ZWIN_DROP_DONE after a
       drop), the data into ptr, len (reply: len, x the format), the
       source's cancel */
    ZWIN_OP_DRAG_START = 48, ZWIN_OP_DRAG_ANSWER, ZWIN_OP_DRAG_DATA, ZWIN_OP_DRAG_CANCEL,
};

/* effects, as Windows' DROPEFFECT_*; formats; a drop's data taken */
enum {
    ZWIN_DROP_COPY = 1, ZWIN_DROP_MOVE = 2, ZWIN_DROP_LINK = 4,
    ZWIN_DROP_FILES = 1, ZWIN_DROP_TEXT = 2, ZWIN_DROP_DONE = 0x100,
};

enum {
    ZWIN_POPUP = 1, ZWIN_FIXED = 2, ZWIN_BOTTOM = 4, ZWIN_TOP = 8, ZWIN_HIDDEN = 16,
    ZWIN_NO_MINIMIZE = 32, ZWIN_NO_MAXIMIZE = 64, ZWIN_SECURE = 128, ZWIN_UNAWARE = 256,
    ZWIN_NO_PANEL = 512,
};

enum {
    ZWIN_MOUSE_MOVE = 1, ZWIN_BUTTON_DOWN, ZWIN_BUTTON_UP, ZWIN_WHEEL, ZWIN_KEY_DOWN, ZWIN_KEY_UP,
    ZWIN_CHAR, ZWIN_SIZE, ZWIN_CLOSE, ZWIN_ACTIVATE, ZWIN_MOUSE_LEAVE, ZWIN_WINDOWS_CHANGED, ZWIN_SETTINGS,
    ZWIN_MOVED,
    /* the mouse's own movement (ZWIN_OP_RAW_INPUT): x, y as it came,
       a the buttons (1 left, 2 right, 4 middle), b the wheel's clicks
       (signed, up positive) */
    ZWIN_RAW_MOUSE = 18,
    /* x, y in the client area, a: the effects | the format << 8, b:
       mods; enter and over want an answer, drop: take the data, then
       answer ZWIN_DROP_DONE. To the source: end (a the effect, 0
       none), effect (a the target's answer) */
    ZWIN_DRAG_ENTER = 48, ZWIN_DRAG_OVER, ZWIN_DRAG_LEAVE, ZWIN_DRAG_DROP, ZWIN_DRAG_END, ZWIN_DRAG_EFFECT,
};

typedef struct {
    uint32_t op, window;
    int32_t x, y, w, h;
    uint32_t flags, text_len;
    uint8_t text[ZWIN_TITLE];
    uintptr_t ptr, len;
} zwin_request;

typedef struct {
    uint32_t status, window;
    uintptr_t pixels;
    int32_t width, height, x, y;
    uint32_t dpi;
    int32_t work[4];
    uintptr_t len; /* info: the pointer's height (0 unknown) */
} zwin_reply;

typedef struct {
    uint32_t kind, window;
    int32_t x, y;
    uint32_t a, b;
} zwin_event;

typedef struct {
    uint32_t owner, lock, state, task;
    zwin_request request;
    zwin_reply reply;
    uint32_t ev_head, ev_tail, ev_seq, ev_lost;
    zwin_event events[ZWIN_EVENTS];
} zwin_slot;

typedef struct {
    uint32_t magic, version, alive, pad;
    zwin_slot slots[ZWIN_CLIENTS];
} zwin_shared;

typedef struct {
    zwin_shared *shared;
    zwin_slot *slot;
} zwin_client;

typedef struct {
    uint32_t id;
    uint32_t *pixels; /* 0x00RRGGBB, width a row */
    int width, height, x, y;
    unsigned dpi;
} zwin_window;

/* A slot of ZWIN's; false: no ZWIN (or none free) */
static inline bool zwin_connect(zwin_client *c) {
    zwin_shared *s = (zwin_shared *)zdos->display->server();
    if (!s || s->magic != ZWIN_MAGIC || s->version != ZWIN_VERSION) return false;
    uint32_t id = zdos->display->program_id();
    for (int i = 0; i < ZWIN_CLIENTS; i++) {
        uint32_t free_owner = 0;
        if (__atomic_compare_exchange_n(&s->slots[i].owner, &free_owner, id, false, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) {
            zwin_slot *sl = &s->slots[i];
            sl->lock = 0;
            sl->task = zdos->tasks->id();
            __atomic_store_n(&sl->state, 0, __ATOMIC_SEQ_CST);
            __atomic_store_n(&sl->ev_tail, __atomic_load_n(&sl->ev_head, __ATOMIC_ACQUIRE), __ATOMIC_RELEASE);
            c->shared = s;
            c->slot = sl;
            return true;
        }
    }
    return false;
}

static inline void zwin_disconnect(zwin_client *c) {
    __atomic_store_n(&c->slot->owner, 0, __ATOMIC_SEQ_CST);
    zdos->display->notify();
}

/* One request, its reply (one thread at a time); false: refused,
   or ZWIN gone */
static inline bool zwin_call(zwin_client *c, const zwin_request *rq, zwin_reply *rp) {
    zwin_slot *s = c->slot;
    s->request = *rq;
    __atomic_store_n(&s->state, 1, __ATOMIC_SEQ_CST);
    zdos->display->notify();
    while (__atomic_load_n(&s->state, __ATOMIC_SEQ_CST) != 2) {
        if (zdos->display->server() != (void *)c->shared || !__atomic_load_n(&c->shared->alive, __ATOMIC_SEQ_CST)) return false;
        zdos->threads->futex_wait(&s->state, 1, 500, 0xFFFFFFFFu);
    }
    *rp = s->reply;
    __atomic_store_n(&s->state, 0, __ATOMIC_SEQ_CST);
    return rp->status == 0;
}

static inline void zwin_from_reply(zwin_window *w, const zwin_reply *r) {
    w->id = r->window;
    w->pixels = (uint32_t *)r->pixels;
    w->width = r->width;
    w->height = r->height;
    w->x = r->x;
    w->y = r->y;
    w->dpi = r->dpi;
}

static inline void zwin_title(zwin_request *rq, const char *title) {
    size_t n = title ? strlen(title) : 0;
    if (n > ZWIN_TITLE) n = ZWIN_TITLE;
    if (n) memcpy(rq->text, title, n);
    rq->text_len = (uint32_t)n;
}

/* The client area w x h at x, y (-1: ZWIN's choice) */
static inline bool zwin_create(zwin_client *c, zwin_window *w, const char *title, int x, int y, int width, int height, uint32_t flags) {
    zwin_request rq = {ZWIN_OP_CREATE, 0, x, y, width, height, flags};
    zwin_reply rp;
    zwin_title(&rq, title);
    if (!zwin_call(c, &rq, &rp)) return false;
    zwin_from_reply(w, &rp);
    return true;
}

static inline void zwin_simple(zwin_client *c, uint32_t op, uint32_t id, uint32_t flags) {
    zwin_request rq = {op, id};
    zwin_reply rp;
    rq.flags = flags;
    zwin_call(c, &rq, &rp);
}

static inline void zwin_destroy(zwin_client *c, zwin_window *w) { zwin_simple(c, ZWIN_OP_DESTROY, w->id, 0); }
static inline void zwin_show(zwin_client *c, zwin_window *w, bool on) { zwin_simple(c, ZWIN_OP_SHOW, w->id, on); }
static inline void zwin_activate(zwin_client *c, zwin_window *w) { zwin_simple(c, ZWIN_OP_ACTIVATE, w->id, 0); }
static inline void zwin_minimize(zwin_client *c, zwin_window *w) { zwin_simple(c, ZWIN_OP_MINIMIZE, w->id, 0); }
static inline void zwin_restore(zwin_client *c, zwin_window *w) { zwin_simple(c, ZWIN_OP_RESTORE, w->id, 0); }
/* false: no pointer over this client's client areas (it draws its own) */
static inline void zwin_show_pointer(zwin_client *c, bool on) { zwin_simple(c, ZWIN_OP_POINTER, 0, on); }
/* The pointer's shape over the client's client areas: */
enum { ZWIN_POINTER_NONE = 0, ZWIN_POINTER_ARROW = 1, ZWIN_POINTER_HAND = 6, ZWIN_POINTER_TEXT = 7, ZWIN_POINTER_PICTURE = 8 };
static inline void zwin_set_pointer(zwin_client *c, uint32_t shape) { zwin_simple(c, ZWIN_OP_POINTER, 0, shape); }
static inline void zwin_set_frame_look(zwin_client *c, zwin_window *w, uint32_t look) { zwin_simple(c, ZWIN_OP_FRAME_LOOK, w->id, look); }
/* see-through windows (ZWIN_OP_LAYERED): the picture's own alpha
   (premultiplied 0xAARRGGBB), the whole window's, a colour key */
enum { ZWIN_LAYER_PIXEL_ALPHA = 1, ZWIN_LAYER_ALPHA = 2, ZWIN_LAYER_COLOR_KEY = 4 };
typedef struct { int32_t left, top, right, bottom; } zwin_rect;
static inline bool zwin_set_shape(zwin_client *c, zwin_window *w, const zwin_rect *rects, size_t n) {
    zwin_request rq = {ZWIN_OP_SHAPE, w->id};
    zwin_reply rp;
    rq.ptr = (uintptr_t)rects;
    rq.len = n;
    return zwin_call(c, &rq, &rp);
}
static inline bool zwin_set_layered(zwin_client *c, zwin_window *w, uint32_t flags, uint8_t alpha, uint32_t key) {
    zwin_request rq = {ZWIN_OP_LAYERED, w->id, alpha, (int32_t)key};
    zwin_reply rp;
    rq.flags = flags;
    return zwin_call(c, &rq, &rp);
}
static inline bool zwin_move_pointer(zwin_client *c, zwin_window *w, int x, int y) {
    zwin_request rq = {ZWIN_OP_POINTER_MOVE, w->id, x, y};
    zwin_reply rp;
    return zwin_call(c, &rq, &rp);
}
/* ZWIN_OP_RAW_INPUT: 1 movement events, 2 the pointer held, 0 neither */
static inline void zwin_raw_mouse(zwin_client *c, uint32_t flags) { zwin_simple(c, ZWIN_OP_RAW_INPUT, 0, flags); }
/* The client's own picture as the pointer (ZWIN_OP_POINTER_IMAGE) */
static inline bool zwin_set_pointer_image(zwin_client *c, const uint32_t *px, int w, int h, int hot_x, int hot_y) {
    zwin_request rq = {ZWIN_OP_POINTER_IMAGE, 0, hot_x, hot_y, w, h};
    zwin_reply rp;
    rq.ptr = (uintptr_t)px;
    rq.len = (uintptr_t)w * (uintptr_t)(h > 0 ? h : 0);
    return zwin_call(c, &rq, &rp);
}

static inline void zwin_set_title(zwin_client *c, zwin_window *w, const char *title) {
    zwin_request rq = {ZWIN_OP_SET_TITLE, w->id};
    zwin_reply rp;
    zwin_title(&rq, title);
    zwin_call(c, &rq, &rp);
}

static inline void zwin_present(zwin_client *c, zwin_window *w, int x, int y, int width, int height) {
    zwin_request rq = {ZWIN_OP_PRESENT, w->id, x, y, width, height};
    zwin_reply rp;
    zwin_call(c, &rq, &rp);
}

/* A GPU texture as the whole picture; false: only zwin_present */
static inline bool zwin_picture(zwin_client *c, zwin_window *w, uint32_t texture, int width, int height) {
    zwin_request rq = {ZWIN_OP_PICTURE, w->id, (int32_t)texture, 0, width, height};
    zwin_reply rp;
    return zwin_call(c, &rq, &rp);
}

/* After ZWIN_SIZE: the new picture */
static inline bool zwin_refresh(zwin_client *c, zwin_window *w) {
    zwin_request rq = {ZWIN_OP_SURFACE, w->id};
    zwin_reply rp;
    if (!zwin_call(c, &rq, &rp)) return false;
    zwin_from_reply(w, &rp);
    return true;
}

/* The client area to x, y, width x height on the screen */
static inline bool zwin_move(zwin_client *c, zwin_window *w, int x, int y, int width, int height) {
    zwin_request rq = {ZWIN_OP_MOVE, w->id, x, y, width, height};
    zwin_reply rp;
    if (!zwin_call(c, &rq, &rp)) return false;
    zwin_from_reply(w, &rp);
    return true;
}

/* Full screen or back; false: this ZWIN can't (move instead) */
static inline bool zwin_fullscreen(zwin_client *c, zwin_window *w, bool on) {
    zwin_request rq = {ZWIN_OP_FULLSCREEN, w->id};
    zwin_reply rp;
    rq.flags = on;
    if (!zwin_call(c, &rq, &rp)) return false;
    zwin_from_reply(w, &rp);
    return true;
}

/* The screen: reply's width, height, dpi */
static inline bool zwin_info(zwin_client *c, zwin_reply *rp) {
    zwin_request rq = {ZWIN_OP_INFO};
    return zwin_call(c, &rq, rp);
}

/* w kept above owner (NULL: none); modal: owner takes no clicks */
static inline void zwin_set_owner(zwin_client *c, zwin_window *w, zwin_window *owner, bool modal) {
    zwin_request rq = {ZWIN_OP_SET_OWNER, w->id, owner ? (int32_t)owner->id : 0};
    zwin_reply rp;
    rq.flags = modal;
    zwin_call(c, &rq, &rp);
}

static inline bool zwin_clip_set(zwin_client *c, const char *text, size_t len) {
    zwin_request rq = {ZWIN_OP_CLIP_SET};
    zwin_reply rp;
    rq.ptr = (uintptr_t)text;
    rq.len = len;
    return zwin_call(c, &rq, &rp);
}

/* Into buf, at most room bytes; all there is (more than room: ask
   again with more), 0 none */
static inline size_t zwin_clip_get(zwin_client *c, char *buf, size_t room) {
    zwin_request rq = {ZWIN_OP_CLIP_GET};
    zwin_reply rp;
    rq.ptr = (uintptr_t)buf;
    rq.len = room;
    return zwin_call(c, &rq, &rp) ? rp.len : 0;
}

/* From window w, the left button held on it */
static inline bool zwin_drag_start(zwin_client *c, zwin_window *w, const void *data, size_t len, uint32_t effects, uint32_t format) {
    zwin_request rq = {ZWIN_OP_DRAG_START, w->id};
    zwin_reply rp;
    rq.ptr = (uintptr_t)data;
    rq.len = len;
    rq.flags = effects | format << 8;
    return zwin_call(c, &rq, &rp);
}

/* To enter or over: the effect taken; after a drop ZWIN_DROP_DONE */
static inline void zwin_drag_answer(zwin_client *c, zwin_window *w, uint32_t effect) {
    zwin_simple(c, ZWIN_OP_DRAG_ANSWER, w->id, effect);
}

/* Into buf, at most room bytes; all there is, *format its format */
static inline size_t zwin_drag_data(zwin_client *c, void *buf, size_t room, uint32_t *format) {
    zwin_request rq = {ZWIN_OP_DRAG_DATA};
    zwin_reply rp;
    rq.ptr = (uintptr_t)buf;
    rq.len = room;
    if (!zwin_call(c, &rq, &rp)) return 0;
    if (format) *format = (uint32_t)rp.x;
    return rp.len;
}

static inline void zwin_drag_cancel(zwin_client *c) { zwin_simple(c, ZWIN_OP_DRAG_CANCEL, 0, 0); }

static inline bool zwin_next_event(zwin_client *c, zwin_event *e) {
    zwin_slot *s = c->slot;
    uint32_t tail = __atomic_load_n(&s->ev_tail, __ATOMIC_ACQUIRE);
    if (tail == __atomic_load_n(&s->ev_head, __ATOMIC_ACQUIRE)) return false;
    *e = s->events[tail % ZWIN_EVENTS];
    __atomic_store_n(&s->ev_tail, tail + 1, __ATOMIC_RELEASE);
    return true;
}

/* Until an event may wait, at most ms */
static inline void zwin_wait(zwin_client *c, uint32_t ms) {
    zwin_slot *s = c->slot;
    uint32_t seq = __atomic_load_n(&s->ev_seq, __ATOMIC_ACQUIRE);
    if (__atomic_load_n(&s->ev_tail, __ATOMIC_ACQUIRE) != __atomic_load_n(&s->ev_head, __ATOMIC_ACQUIRE)) return;
    zdos->threads->futex_wait(&s->ev_seq, seq, (int32_t)ms, 0xFFFFFFFFu);
}

#endif
