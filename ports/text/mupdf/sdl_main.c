/* MUPDF.APP: MuPDF's viewer (platform/x11/pdfapp.c) on SDL 2, as
 * its X11 and Windows front ends: in a ZWIN window, else full
 * screen in the program's tab. Text selected with the left button
 * off links (Ctrl+C copies it again) goes to the clipboard. */
#include "pdfapp.h"

#include <SDL.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "zdos.h"

/* a GUI program: EXPLORER opens no console for it */
ZDOS_PROGRAM_FLAGS(ZDOS_PROGRAM_GUI);

extern char **environ;

static pdfapp_t gapp;
static SDL_Window *win;
static fz_font *ui_font;
static char *filename;
static char *password;
static int closing, dirty, dirtysearch, justcopied, reloading;
static int showingpage, showinghelp;
static char message[1024];
static Uint32 message_until; /* the message's or page number's end */
static Uint32 advance_at;     /* presentation: the next page's time */
static int oldx, oldy;

#define BAR 30 /* the status bar's height */
#define TEXT_SIZE 15

/* DRAWING: the page into the window's picture, the bar's text by
 * MuPDF's own Helvetica */

/* The window's picture as a pixmap (BGRA, its rows' pitch) */
static fz_pixmap *screenpixmap(SDL_Surface *s)
{
	return fz_new_pixmap_with_data(gapp.ctx, fz_device_bgr(gapp.ctx), s->w, s->h, NULL, 1, s->pitch, s->pixels);
}

static void fillrect(SDL_Surface *s, int x, int y, int w, int h, Uint32 rgb)
{
	SDL_Rect r = {x, y, w, h};
	if (w > 0 && h > 0)
		SDL_FillRect(s, &r, SDL_MapRGB(s->format, rgb >> 16, (rgb >> 8) & 255, rgb & 255));
}

static void drawtext(SDL_Surface *s, int x, int y, const char *text, float rgb[3])
{
	fz_context *ctx = gapp.ctx;
	fz_pixmap *pix = NULL;
	fz_device *dev = NULL;
	fz_text *t = NULL;

	fz_var(pix);
	fz_var(dev);
	fz_var(t);
	fz_try(ctx)
	{
		if (!ui_font)
			ui_font = fz_new_base14_font(ctx, "Helvetica");
		pix = screenpixmap(s);
		dev = fz_new_draw_device(ctx, fz_identity, pix);
		t = fz_new_text(ctx);
		fz_show_string(ctx, t, ui_font, fz_scale(TEXT_SIZE, -TEXT_SIZE), text, 0, 0, FZ_BIDI_LTR, FZ_LANG_UNSET);
		fz_fill_text(ctx, dev, t, fz_translate(x, y), fz_device_rgb(ctx), rgb, 1, fz_default_color_params);
		fz_close_device(ctx, dev);
	}
	fz_always(ctx)
	{
		fz_drop_text(ctx, t);
		fz_drop_device(ctx, dev);
		fz_drop_pixmap(ctx, pix);
	}
	fz_catch(ctx)
		fz_report_error(ctx);
}

static float black[3] = {0, 0, 0};

static void blitbar(SDL_Surface *s)
{
	char buf[sizeof gapp.search + 50];
	const char *line = NULL;
	if (gapp.issearching)
	{
		snprintf(buf, sizeof buf, "Search: %s", gapp.search);
		line = buf;
	}
	else if (message[0])
		line = message;
	else if (showingpage)
	{
		snprintf(buf, sizeof buf, "Page %d/%d", gapp.pageno, gapp.pagecount);
		line = buf;
	}
	if (!line)
		return;
	fillrect(s, 0, 0, s->w, BAR, 0xFFFFFF);
	fillrect(s, 0, BAR, s->w, 1, 0xA0A0A0);
	drawtext(s, 10, 20, line, black);
}

/* The keys, over the page (F1; any key hides them) */
static void blithelp(SDL_Surface *s)
{
	char *text = pdfapp_usage(&gapp);
	int y = 30, lines = 1;
	for (char *p = text; *p; p++)
		lines += *p == '\n';
	fillrect(s, 20, 10, s->w - 40, lines * 18 + 30, 0xFFFFFF);
	while (*text)
	{
		char row[256];
		size_t n = strcspn(text, "\n");
		snprintf(row, sizeof row, "%.*s", (int)n, text);
		drawtext(s, 30, y, row, black);
		y += 18;
		text += n + (text[n] == '\n');
	}
}

/* SELECTION: from a character to another in reading order, as in
 * other programs (pdfapp's own is a box), in the page's coordinates
 * (kept through panning and zooming) for the page it was made on */

static int selecting, sel_page; /* 0: none */
static int sel_mode = FZ_SELECT_CHARS; /* double click: words, triple: lines */
static fz_point sel_a, sel_b;   /* as dragged */
static fz_point sel_sa, sel_sb; /* snapped to sel_mode's */
static fz_quad sel_quads[1024];
static int sel_count;

static fz_matrix viewctm(void)
{
	return fz_transform_page(gapp.page_bbox, gapp.resolution, gapp.rotate);
}

/* The page's image's corner on the window */
static fz_point imageorigin(void)
{
	fz_irect r = fz_pixmap_bbox(gapp.ctx, gapp.image);
	return fz_make_point(gapp.panx - r.x0, gapp.pany - r.y0);
}

static fz_point topage(int x, int y)
{
	if (!gapp.image)
		return fz_make_point(0, 0);
	fz_point o = imageorigin();
	return fz_transform_point(fz_make_point(x - o.x, y - o.y), fz_invert_matrix(viewctm()));
}

static void selupdate(void)
{
	fz_context *ctx = gapp.ctx;
	sel_count = 0;
	dirty = 1;
	if (!gapp.page_text || sel_page != gapp.pageno)
		return;
	sel_sa = sel_a;
	sel_sb = sel_b;
	fz_try(ctx)
	{
		if (sel_mode != FZ_SELECT_CHARS)
			fz_snap_selection(ctx, gapp.page_text, &sel_sa, &sel_sb, sel_mode);
		sel_count = fz_highlight_selection(ctx, gapp.page_text, sel_sa, sel_sb, sel_quads, nelem(sel_quads));
	}
	fz_catch(ctx)
		sel_count = 0;
}

static void selclear(void)
{
	if (sel_page)
		dirty = 1;
	sel_page = sel_count = selecting = 0;
}

/* The selected text, as UTF-8, to the clipboard (ZWIN's) */
static void selcopy(void)
{
	fz_context *ctx = gapp.ctx;
	char *text = NULL;
	if (!sel_count || !gapp.page_text || sel_page != gapp.pageno)
		return;
	fz_try(ctx)
		text = fz_copy_selection(ctx, gapp.page_text, sel_sa, sel_sb, 0);
	fz_catch(ctx)
		return;
	if (text && text[0])
		SDL_SetClipboardText(text);
	fz_free(ctx, text);
}

/* The selection tinted, as a light text marker, over the page */
static void blitselection(SDL_Surface *s)
{
	if (!sel_count || sel_page != gapp.pageno || s->format->BytesPerPixel != 4)
		return;
	fz_matrix ctm = viewctm();
	fz_point o = imageorigin();
	for (int i = 0; i < sel_count; i++)
	{
		fz_irect r = fz_round_rect(fz_transform_rect(fz_rect_from_quad(sel_quads[i]), ctm));
		int x0 = SDL_max(0, r.x0 + (int)o.x), x1 = SDL_min(s->w, r.x1 + (int)o.x);
		int y0 = SDL_max(0, r.y0 + (int)o.y), y1 = SDL_min(s->h, r.y1 + (int)o.y);
		for (int y = y0; y < y1; y++)
		{
			Uint32 *row = (Uint32 *)((Uint8 *)s->pixels + y * s->pitch);
			for (int x = x0; x < x1; x++)
			{
				Uint8 r8, g8, b8;
				SDL_GetRGB(row[x], s->format, &r8, &g8, &b8);
				/* half way to a light blue: */
				row[x] = SDL_MapRGB(s->format, (r8 + 0x66) / 2, (g8 + 0xAA) / 2, (b8 + 0xFF) / 2);
			}
		}
	}
}

static void blit(void)
{
	SDL_Surface *s = SDL_GetWindowSurface(win);
	if (!s)
		return;
	SDL_LockSurface(s);
	Uint32 back = gapp.invert ? 0x000000 : 0x707070;
	if (gapp.image)
	{
		fz_context *ctx = gapp.ctx;
		int w = fz_pixmap_width(ctx, gapp.image);
		int h = fz_pixmap_height(ctx, gapp.image);
		int x0 = gapp.panx, y0 = gapp.pany;
		fillrect(s, 0, 0, x0, s->h, back);
		fillrect(s, x0 + w, 0, s->w - x0 - w, s->h, back);
		fillrect(s, 0, 0, s->w, y0, back);
		fillrect(s, 0, y0 + h, s->w, s->h - y0 - h, back);

		if (gapp.iscopying || justcopied)
		{
			pdfapp_invert(&gapp, gapp.selr);
			justcopied = 1;
		}
		pdfapp_inverthit(&gapp);
		/* BGRA rows (bgr, its alpha opaque) as the window's: */
		SDL_Surface *page = SDL_CreateRGBSurfaceWithFormatFrom(fz_pixmap_samples(ctx, gapp.image), w, h, 32,
			fz_pixmap_stride(ctx, gapp.image), SDL_PIXELFORMAT_ARGB8888);
		if (page)
		{
			SDL_Rect to = {x0, y0, w, h};
			SDL_SetSurfaceBlendMode(page, SDL_BLENDMODE_NONE);
			SDL_UnlockSurface(s);
			SDL_BlitSurface(page, NULL, s, &to);
			SDL_LockSurface(s);
			SDL_FreeSurface(page);
		}
		pdfapp_inverthit(&gapp);
		if (gapp.iscopying || justcopied)
			pdfapp_invert(&gapp, gapp.selr);
		blitselection(s);
	}
	else
		fillrect(s, 0, 0, s->w, s->h, back);
	blitbar(s);
	if (showinghelp)
		blithelp(s);
	SDL_UnlockSurface(s);
	SDL_UpdateWindowSurface(win);
}

static void blitsearch(void)
{
	SDL_Surface *s = SDL_GetWindowSurface(win);
	if (!s)
		return;
	SDL_LockSurface(s);
	blitbar(s);
	SDL_UnlockSurface(s);
	SDL_Rect r = {0, 0, s->w, BAR + 1};
	SDL_UpdateWindowSurfaceRects(win, &r, 1);
}

static void showmessage(int seconds, const char *msg)
{
	fz_strlcpy(message, msg, sizeof message);
	showingpage = 0;
	message_until = SDL_GetTicks() + seconds * 1000;
	dirty = 1;
}

/* ASKING: a line typed into the bar, Enter or Esc */

static char answer[256];

static char *ask(const char *prompt, int hidden)
{
	size_t n = 0;
	answer[0] = 0;
	SDL_StartTextInput();
	for (;;)
	{
		char shown[sizeof answer + 64];
		char stars[sizeof answer];
		memset(stars, '*', n);
		stars[n] = 0;
		snprintf(shown, sizeof shown, "%s %s_", prompt, hidden ? stars : answer);
		fz_strlcpy(message, shown, sizeof message);
		message_until = 0;
		blit();
		SDL_Event e;
		if (!SDL_WaitEvent(&e))
			return NULL;
		if (e.type == SDL_QUIT)
		{
			closing = 1;
			break;
		}
		if (e.type == SDL_TEXTINPUT)
		{
			size_t k = strlen(e.text.text);
			if (n + k < sizeof answer)
			{
				memcpy(answer + n, e.text.text, k + 1);
				n += k;
			}
		}
		if (e.type == SDL_KEYDOWN)
		{
			SDL_Keycode key = e.key.keysym.sym;
			if (key == SDLK_RETURN || key == SDLK_KP_ENTER)
			{
				message[0] = 0;
				return answer;
			}
			if (key == SDLK_ESCAPE)
				break;
			if (key == SDLK_BACKSPACE && n > 0)
			{
				/* a whole UTF-8 character: */
				do n--; while (n > 0 && (answer[n] & 0xC0) == 0x80);
				answer[n] = 0;
			}
		}
		if (e.type == SDL_WINDOWEVENT)
			dirty = 1;
	}
	message[0] = 0;
	dirty = 1;
	return NULL;
}

/* PDFAPP'S CALLS */

void winerror(pdfapp_t *app, char *msg)
{
	fprintf(stderr, "mupdf: error: %s\n", msg);
	/* no console to read it in: in the bar, until a key or a click */
	if (win)
	{
		snprintf(message, sizeof message, "Error: %s", msg);
		message_until = 0;
		for (;;)
		{
			SDL_Event e;
			blit();
			if (!SDL_WaitEvent(&e) || e.type == SDL_QUIT || e.type == SDL_KEYDOWN || e.type == SDL_MOUSEBUTTONDOWN)
				break;
		}
	}
	exit(1);
}

void winwarn(pdfapp_t *app, char *msg)
{
	char buf[1024];
	snprintf(buf, sizeof buf, "warning: %s", msg);
	showmessage(10, buf);
	fprintf(stderr, "mupdf: %s\n", buf);
}

void winalert(pdfapp_t *app, pdf_alert_event *alert)
{
	char buf[1024];
	snprintf(buf, sizeof buf, "%s: %s", alert->title, alert->message);
	showmessage(10, buf);
	switch (alert->button_group_type)
	{
	case PDF_ALERT_BUTTON_GROUP_OK:
	case PDF_ALERT_BUTTON_GROUP_OK_CANCEL:
		alert->button_pressed = PDF_ALERT_BUTTON_OK;
		break;
	case PDF_ALERT_BUTTON_GROUP_YES_NO:
	case PDF_ALERT_BUTTON_GROUP_YES_NO_CANCEL:
		alert->button_pressed = PDF_ALERT_BUTTON_YES;
		break;
	}
}

void winprint(pdfapp_t *app)
{
	showmessage(5, "No printing");
}

/* -p's first, then asked */
char *winpassword(pdfapp_t *app, char *fname)
{
	if (password)
	{
		char *r = password;
		password = NULL;
		return r;
	}
	return ask("Password:", 1);
}

char *wintextinput(pdfapp_t *app, char *inittext, int retry)
{
	return ask(retry ? "Not valid, again:" : "Text:", 0);
}

int winchoiceinput(pdfapp_t *app, int nopts, const char *opts[], int *nvals, const char *vals[])
{
	return 0;
}

void winclose(pdfapp_t *app)
{
	if (pdfapp_preclose(app))
		closing = 1;
}

int winsavequery(pdfapp_t *app)
{
	return DISCARD;
}

int wingetsavepath(pdfapp_t *app, char *buf, int len)
{
	char *path = ask("Save as:", 0);
	if (!path || !path[0])
		return 0;
	fz_strlcpy(buf, path, len);
	return 1;
}

void winreplacefile(pdfapp_t *app, char *source, char *target)
{
	remove(target);
	if (rename(source, target) == -1)
		pdfapp_warn(app, "unable to rename file");
}

void wincopyfile(pdfapp_t *app, char *source, char *target)
{
	char buf[32 << 10];
	size_t n;
	FILE *in = fopen(source, "rb");
	FILE *out = in ? fopen(target, "wb") : NULL;
	if (!out)
	{
		if (in)
			fclose(in);
		pdfapp_warn(app, "unable to copy file");
		return;
	}
	while ((n = fread(buf, 1, sizeof buf, in)) > 0)
		if (fwrite(buf, 1, n, out) != n)
		{
			pdfapp_warn(app, "unable to write file");
			break;
		}
	fclose(in);
	fclose(out);
}

/* A hand: a link under the pointer (pdfapp says at each move) */
static int over_link;

void wincursor(pdfapp_t *app, int curs)
{
	over_link = curs == HAND;
}

void wintitle(pdfapp_t *app, char *s)
{
	SDL_SetWindowTitle(win, s);
}

void winhelp(pdfapp_t *app)
{
	showinghelp = 1;
	dirty = 1;
}

/* The page's size, within the screen: the window to it */
void winresize(pdfapp_t *app, int w, int h)
{
	if (SDL_GetWindowFlags(win) & (SDL_WINDOW_FULLSCREEN | SDL_WINDOW_MAXIMIZED))
		return;
	SDL_SetWindowSize(win, w, h);
	SDL_GetWindowSize(win, &gapp.winw, &gapp.winh);
	dirty = 1;
}

void winfullscreen(pdfapp_t *app, int state)
{
	SDL_SetWindowFullscreen(win, state ? SDL_WINDOW_FULLSCREEN_DESKTOP : 0);
}

int winisresolutionacceptable(pdfapp_t *app, fz_matrix ctm)
{
	fz_irect r = fz_round_rect(fz_transform_rect(app->page_bbox, ctm));
	int w = r.x1 - r.x0, h = r.y1 - r.y0;
	return h > 0 && w < (INT_MAX / 4) / h;
}

void winrepaint(pdfapp_t *app)
{
	dirty = 1;
}

void winrepaintsearch(pdfapp_t *app)
{
	dirtysearch = 1;
}

void winadvancetimer(pdfapp_t *app, float duration)
{
	advance_at = SDL_GetTicks() + (Uint32)(duration * 1000);
	if (!advance_at)
		advance_at = 1;
}

void windrawstring(pdfapp_t *app, int x, int y, char *s)
{
	SDL_Surface *sf = SDL_GetWindowSurface(win);
	if (sf)
		drawtext(sf, x, y, s, black);
}

/* The selection's text, as UTF-8, to the clipboard */
void windocopy(pdfapp_t *app)
{
	static unsigned short ucs[16 * 1024];
	static char utf8[48 * 1024];
	char *p = utf8;
	pdfapp_oncopy(app, ucs, sizeof ucs / sizeof ucs[0]);
	for (unsigned short *u = ucs; *u; u++)
		p += fz_runetochar(p, *u);
	*p = 0;
	SDL_SetClipboardText(utf8);
	justcopied = 1;
}

void winreloadpage(pdfapp_t *app)
{
	reloading = 1;
}

/* A web link: BROWSER's program, else NetSurf */
void winopenuri(pdfapp_t *app, char *uri)
{
	char *browser = getenv("BROWSER");
	char *argv[3];
	pid_t pid;
	argv[0] = browser ? browser : "NETSURF.APP";
	argv[1] = uri;
	argv[2] = NULL;
	if (posix_spawnp(&pid, argv[0], NULL, NULL, argv, environ) != 0)
		showmessage(5, "No browser to open the link");
}

int winquery(pdfapp_t *app, const char *query)
{
	return QUERY_NO;
}

int wingetcertpath(pdfapp_t *app, char *buf, int len)
{
	return 0;
}

/* EVENTS */

/* X11's modifier bits, as pdfapp reads them */
static int modifiers(void)
{
	SDL_Keymod m = SDL_GetModState();
	return (m & KMOD_SHIFT ? 1 : 0) | (m & KMOD_CTRL ? 4 : 0) | (m & KMOD_ALT ? 8 : 0);
}

static void onkey(int c, int mods)
{
	advance_at = 0;
	if (showinghelp)
	{
		showinghelp = 0;
		dirty = 1;
		return;
	}
	if (justcopied)
	{
		justcopied = 0;
		dirty = 1;
	}
	if (!gapp.issearching && c == 'P')
	{
		showingpage = 1;
		message_until = SDL_GetTicks() + 2000;
		dirty = 1;
		return;
	}
	pdfapp_onkey(&gapp, c, mods);
	if (gapp.issearching)
	{
		showingpage = 0;
		message[0] = 0;
	}
}

static void onmouse(int x, int y, int btn, int mods, int state)
{
	if (state != 0)
		advance_at = 0;
	if (state != 0 && justcopied)
	{
		justcopied = 0;
		dirty = 1;
	}
	pdfapp_onmouse(&gapp, x, y, btn, mods, state);
}

/* Keys that are no text: as the X11 viewer's characters */
static void keydown(SDL_Keysym k)
{
	int c = 0;
	if (k.sym == SDLK_F1 && !gapp.issearching)
	{
		winhelp(&gapp);
		return;
	}
	if ((k.mod & KMOD_CTRL) && k.sym == SDLK_c)
	{
		selcopy();
		return;
	}
	/* Ctrl+A: the page's text */
	if ((k.mod & KMOD_CTRL) && k.sym == SDLK_a && gapp.page_text)
	{
		sel_page = gapp.pageno;
		sel_mode = FZ_SELECT_CHARS;
		sel_a = fz_make_point(gapp.page_bbox.x0, gapp.page_bbox.y0);
		sel_b = fz_make_point(gapp.page_bbox.x1, gapp.page_bbox.y1);
		selupdate();
		selcopy();
		return;
	}
	if (k.sym == SDLK_ESCAPE)
		selclear();
	switch (k.sym)
	{
	case SDLK_ESCAPE: c = '\033'; break;
	case SDLK_RETURN: case SDLK_KP_ENTER: c = '\r'; break;
	case SDLK_BACKSPACE: c = '\b'; break;
	}
	if (!gapp.issearching)
		switch (k.sym)
		{
		case SDLK_UP: c = 'k'; break;
		case SDLK_DOWN: c = 'j'; break;
		case SDLK_LEFT: c = 'h'; break;
		case SDLK_RIGHT: c = 'l'; break;
		case SDLK_PAGEUP: c = ','; break;
		case SDLK_PAGEDOWN: c = '.'; break;
		case SDLK_HOME: c = 'g'; break;
		case SDLK_END: c = 'G'; break;
		}
	if (c)
	{
		onkey(c, modifiers());
		onmouse(oldx, oldy, 0, 0, 0);
	}
}

/* For pdfapp: the left button its own on a link (selecting is
 * ours), the right and middle ones drag the page (its left);
 * presentations keep pdfapp's (left next, right back). A release
 * as its press. */
static int pdfbutton(SDL_Event *e)
{
	static int pressed_as[8];
	int b = e->button.button;
	if (b >= 8)
		return b;
	if (e->type == SDL_MOUSEBUTTONUP)
		return pressed_as[b] ? pressed_as[b] : b;
	int as = b;
	if (!gapp.presentation_mode)
	{
		if (b == SDL_BUTTON_LEFT)
			as = 1;
		else if (b == SDL_BUTTON_RIGHT || b == SDL_BUTTON_MIDDLE)
			as = 1;
	}
	pressed_as[b] = as;
	return as;
}

static void event(SDL_Event *e)
{
	switch (e->type)
	{
	case SDL_QUIT:
		winclose(&gapp);
		break;
	case SDL_WINDOWEVENT:
		if (e->window.event == SDL_WINDOWEVENT_SIZE_CHANGED)
		{
			gapp.shrinkwrap = 0;
			pdfapp_onresize(&gapp, e->window.data1, e->window.data2);
		}
		dirty = 1;
		break;
	case SDL_KEYDOWN:
		keydown(e->key.keysym);
		break;
	case SDL_TEXTINPUT:
		/* UTF-8, byte by byte (the search's text is bytes): */
		if (!(SDL_GetModState() & (KMOD_CTRL | KMOD_ALT)))
			for (const unsigned char *t = (const unsigned char *)e->text.text; *t; t++)
				if (*t >= ' ')
					onkey(*t, 0);
		onmouse(oldx, oldy, 0, 0, 0);
		break;
	case SDL_MOUSEMOTION:
		oldx = e->motion.x;
		oldy = e->motion.y;
		if (selecting)
		{
			sel_b = topage(oldx, oldy);
			selupdate();
		}
		onmouse(oldx, oldy, 0, modifiers(), 0);
		break;
	case SDL_MOUSEBUTTONDOWN:
	case SDL_MOUSEBUTTONUP:
		/* the left button off links: a selection (Shift: grown) */
		if (e->button.button == SDL_BUTTON_LEFT && !gapp.presentation_mode && (selecting || !over_link))
		{
			if (e->type == SDL_MOUSEBUTTONUP)
			{
				if (selecting)
					selcopy();
				selecting = 0;
				break;
			}
			fz_point p = topage(e->button.x, e->button.y);
			if (!(SDL_GetModState() & KMOD_SHIFT) || sel_page != gapp.pageno)
				sel_a = p;
			sel_b = p;
			sel_page = gapp.pageno;
			sel_mode = e->button.clicks >= 3 ? FZ_SELECT_LINES : e->button.clicks == 2 ? FZ_SELECT_WORDS : FZ_SELECT_CHARS;
			selecting = 1;
			selupdate();
			break;
		}
		onmouse(e->button.x, e->button.y, pdfbutton(e), modifiers(), e->type == SDL_MOUSEBUTTONDOWN ? 1 : -1);
		break;
	case SDL_MOUSEWHEEL:
		if (e->wheel.y)
		{
			onmouse(oldx, oldy, e->wheel.y > 0 ? 4 : 5, modifiers(), 1);
			onmouse(oldx, oldy, e->wheel.y > 0 ? 4 : 5, modifiers(), -1);
		}
		if (e->wheel.x)
		{
			onmouse(oldx, oldy, e->wheel.x > 0 ? 7 : 6, modifiers(), 1);
			onmouse(oldx, oldy, e->wheel.x > 0 ? 7 : 6, modifiers(), -1);
		}
		break;
	}
}

static void usage(void)
{
	fprintf(stderr, "usage: MUPDF [options] FILE [PAGE]\n"
		"\t-p -\tpassword\n"
		"\t-r -\tresolution\n"
		"\t-A -\tanti-aliasing bits (0 off, 8 best)\n"
		"\t-C -\tRRGGBB tint color\n"
		"\t-W -\tpage width for EPUB layout\n"
		"\t-H -\tpage height for EPUB layout\n"
		"\t-I\tinvert colors\n"
		"\t-S -\tfont size for EPUB layout\n"
		"\t-U -\tuser style sheet for EPUB layout\n"
		"\t-X\tno document styles for EPUB layout\n"
		"\t-c -\tICC output profile\n"
		"\t-f\tfull screen\n"
		"\t-v\tversion\n");
	exit(1);
}

int main(int argc, char **argv)
{
	int c, resolution = -1, pageno = 1;
	char *profile = NULL;
	fz_context *ctx = fz_new_context(NULL, NULL, FZ_STORE_DEFAULT);
	if (!ctx)
	{
		fprintf(stderr, "mupdf: cannot initialise context\n");
		return 1;
	}
	pdfapp_init(ctx, &gapp);
	gapp.colorspace = fz_device_bgr(ctx); /* the window's order */

	while ((c = fz_getopt(argc, argv, "Ip:r:A:C:W:H:S:U:Xc:vf")) != -1)
	{
		switch (c)
		{
		case 'C': gapp.tint = 1; gapp.tint_white = strtol(fz_optarg, NULL, 16); break;
		case 'p': password = fz_optarg; break;
		case 'r': resolution = atoi(fz_optarg); break;
		case 'I': gapp.invert = 1; break;
		case 'A': fz_set_aa_level(ctx, atoi(fz_optarg)); break;
		case 'c': profile = fz_optarg; break;
		case 'W': gapp.layout_w = fz_atof(fz_optarg); break;
		case 'H': gapp.layout_h = fz_atof(fz_optarg); break;
		case 'S': gapp.layout_em = fz_atof(fz_optarg); break;
		case 'U': gapp.user_css = fz_optarg; break;
		case 'X': gapp.publisher_css = 0; break;
		case 'v': fprintf(stderr, "mupdf version %s\n", FZ_VERSION); return 1;
		case 'f': gapp.fullscreen = 1; break;
		default: usage();
		}
	}
	if (argc - fz_optind > 2)
		usage();
	if (argc - fz_optind > 0)
		filename = argv[fz_optind++];
	if (argc - fz_optind == 1)
		pageno = atoi(argv[fz_optind++]);

	if (SDL_Init(SDL_INIT_VIDEO) != 0)
	{
		fprintf(stderr, "mupdf: %s\n", SDL_GetError());
		return 1;
	}
	SDL_DisplayMode mode;
	if (SDL_GetDesktopDisplayMode(0, &mode) == 0)
	{
		gapp.scrw = mode.w;
		gapp.scrh = mode.h;
	}
	win = SDL_CreateWindow("MuPDF", SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED,
		gapp.scrw * 2 / 3, gapp.scrh * 3 / 4, SDL_WINDOW_RESIZABLE);
	if (!win)
	{
		fprintf(stderr, "mupdf: %s\n", SDL_GetError());
		return 1;
	}
	SDL_GetWindowSize(win, &gapp.winw, &gapp.winh);
	SDL_StartTextInput();
	/* started without a file (the menu): asked for */
	static char typed[sizeof answer];
	if (!filename)
	{
		char *f = ask("Open:", 0);
		if (!f || !f[0])
			return 0;
		fz_strlcpy(typed, f, sizeof typed);
		filename = typed;
	}

	fz_try(ctx)
	{
		if (resolution == -1)
			resolution = 96;
		resolution = fz_clampi(resolution, MINRES, MAXRES);
		gapp.transitions_enabled = 1;
		gapp.default_resolution = resolution;
		gapp.resolution = resolution;
		gapp.pageno = pageno;
		if (profile)
			pdfapp_load_profile(&gapp, profile);
		pdfapp_open(&gapp, filename, 0);
		if (gapp.fullscreen)
			winfullscreen(&gapp, 1);

		while (!closing)
		{
			SDL_Event e;
			while (!closing && SDL_PollEvent(&e))
				event(&e);
			if (closing)
				break;
			if (reloading)
			{
				reloading = 0;
				pdfapp_reloadpage(&gapp);
			}
			Uint32 now = SDL_GetTicks();
			if (message_until && (Sint32)(now - message_until) >= 0)
			{
				message_until = 0;
				message[0] = 0;
				showingpage = 0;
				dirty = 1;
			}
			if (advance_at && (Sint32)(now - advance_at) >= 0)
			{
				advance_at = 0;
				onkey(' ', 0);
				onmouse(oldx, oldy, 0, 0, 0);
			}
			if (dirty || dirtysearch)
			{
				if (dirty)
					blit();
				else
					blitsearch();
				dirty = dirtysearch = 0;
				pdfapp_postblit(&gapp);
			}
			if (dirty || gapp.in_transit)
				continue;
			/* until an event or the next timer: */
			Uint32 wait = 1000;
			if (message_until)
				wait = SDL_min(wait, (Uint32)SDL_max(0, (Sint32)(message_until - now)));
			if (advance_at)
				wait = SDL_min(wait, (Uint32)SDL_max(0, (Sint32)(advance_at - now)));
			if (SDL_WaitEventTimeout(&e, wait))
				event(&e);
		}
		pdfapp_close(&gapp);
	}
	fz_catch(ctx)
	{
		fz_report_error(ctx);
		fz_drop_context(ctx);
		return 1;
	}
	fz_drop_font(ctx, ui_font);
	fz_drop_context(ctx);
	SDL_DestroyWindow(win);
	SDL_Quit();
	return 0;
}
