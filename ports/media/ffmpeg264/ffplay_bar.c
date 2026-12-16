/* FFPLAY control bar: included by ffplay.c (ffmpeg-zdos.patch) */

#define BAR_SEEK_H 18
#define BAR_ROW 36
#define BAR_H (BAR_SEEK_H + BAR_ROW)
#define BAR_SCALE 2
#define BAR_CW (6 * BAR_SCALE)
#define BAR_BUTTON (7 * BAR_CW)
#define BAR_VOLUME_W 80
#define BAR_VOLUME_MAX (2 * SDL_MIX_MAXVOLUME)

#define BAR_FG 0xE0E0E0
#define BAR_TRACK 0x606060
#define BAR_OFF 0x808080
#define BAR_FILL 0x3A8EE6

enum { BAR_NONE, BAR_SEEK, BAR_VOLUME };

typedef struct Bar {
    SDL_Rect seek, play, stop, loop, audio, sub, vol;
    int y, time_x, pct_x;
} Bar;

static int bar_drag;
static double bar_pending = -1;
static double bar_last;

static double get_master_clock(VideoState *is);
static void stream_seek(VideoState *is, int64_t pos, int64_t rel, int by_bytes);
static void toggle_pause(VideoState *is);
static void stream_cycle_channel(VideoState *is, int codec_type);

/* 5x7 glyphs, bit 4 the left column */
static const char bar_chars[] = "0123456789:/%-ASOF";
static const uint8_t bar_font[][7] = {
    { 0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E },
    { 0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E },
    { 0x0E, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1F },
    { 0x1F, 0x02, 0x04, 0x02, 0x01, 0x11, 0x0E },
    { 0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02 },
    { 0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E },
    { 0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E },
    { 0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08 },
    { 0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E },
    { 0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C },
    { 0x00, 0x0C, 0x0C, 0x00, 0x0C, 0x0C, 0x00 },
    { 0x01, 0x01, 0x02, 0x04, 0x08, 0x10, 0x10 },
    { 0x18, 0x19, 0x02, 0x04, 0x08, 0x13, 0x03 },
    { 0x00, 0x00, 0x00, 0x1F, 0x00, 0x00, 0x00 },
    { 0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11 },
    { 0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E },
    { 0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E },
    { 0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10 },
};

/* Volume above 100%: SDL_MixAudioFormat wraps the samples there */
static void bar_mix(uint8_t *dst, const uint8_t *src, int len, int volume)
{
    int16_t *d = (int16_t *)dst;
    const int16_t *s = (const int16_t *)src;

    for (int i = 0; i < len / 2; i++)
        d[i] = av_clip_int16(s[i] * volume / SDL_MIX_MAXVOLUME);
}

static void bar_color(Uint32 rgb)
{
    SDL_SetRenderDrawColor(renderer, rgb >> 16, rgb >> 8 & 0xFF, rgb & 0xFF, 255);
}

static void bar_rect(int x, int y, int w, int h)
{
    SDL_Rect r = { x, y, w, h };
    SDL_RenderFillRect(renderer, &r);
}

static void bar_text(int x, int y, const char *s)
{
    for (; *s; s++, x += BAR_CW) {
        const char *c = strchr(bar_chars, *s);
        if (!c)
            continue;
        for (int r = 0; r < 7; r++)
            for (int b = 0; b < 5; b++)
                if (bar_font[c - bar_chars][r] & 0x10 >> b)
                    bar_rect(x + b * BAR_SCALE, y + r * BAR_SCALE, BAR_SCALE, BAR_SCALE);
    }
}

static void bar_time(char *buf, size_t n, double t, int hours)
{
    int s = t > 0 ? (int)t : 0;

    if (hours)
        snprintf(buf, n, "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60);
    else
        snprintf(buf, n, "%d:%02d", s / 60, s % 60);
}

static double bar_length(VideoState *is)
{
    return is->ic->duration > 0 ? is->ic->duration / (double)AV_TIME_BASE : 0;
}

static double bar_position(VideoState *is)
{
    double start = is->ic->start_time != AV_NOPTS_VALUE ? is->ic->start_time / (double)AV_TIME_BASE : 0;
    double t = get_master_clock(is);

    if (is->seek_req && !(is->seek_flags & AVSEEK_FLAG_BYTE))
        t = is->seek_pos / (double)AV_TIME_BASE;
    return isnan(t) ? -1 : t - start;
}

/* "A 2/3", "S OFF", "S -" (none in the file) */
static void bar_track(char *buf, size_t n, VideoState *is, int type, int current)
{
    char letter = type == AVMEDIA_TYPE_AUDIO ? 'A' : 'S';
    int count = 0, nth = 0;

    for (unsigned i = 0; i < is->ic->nb_streams; i++) {
        if (is->ic->streams[i]->codecpar->codec_type != type)
            continue;
        count++;
        if ((int)i == current)
            nth = count;
    }
    if (!count)
        snprintf(buf, n, "%c -", letter);
    else if (!nth)
        snprintf(buf, n, "%c OFF", letter);
    else
        snprintf(buf, n, "%c %d/%d", letter, nth, count);
}

static Bar bar_layout(VideoState *is)
{
    char length[16];
    int h = BAR_ROW, w = is->width, time_w, y;
    Bar b;

    /* the seek bar the full width, the buttons under it: */
    b.y = is->height - BAR_H;
    b.seek = (SDL_Rect){ 8, b.y, FFMAX(w - 16, 0), BAR_SEEK_H };
    y = b.y + BAR_SEEK_H;
    b.play = (SDL_Rect){ 0, y, h, h };
    b.stop = (SDL_Rect){ h, y, h, h };
    b.loop = (SDL_Rect){ 2 * h, y, h, h };
    b.time_x = 3 * h + 4;
    bar_time(length, sizeof(length), bar_length(is), bar_length(is) >= 3600);
    time_w = (2 * (int)strlen(length) + 3) * BAR_CW;
    b.pct_x = w - 8 - 4 * BAR_CW;
    b.vol = (SDL_Rect){ b.pct_x - 8 - BAR_VOLUME_W, y, BAR_VOLUME_W, h };
    b.sub = (SDL_Rect){ b.vol.x - 12 - BAR_BUTTON, y, BAR_BUTTON, h };
    b.audio = (SDL_Rect){ b.sub.x - BAR_BUTTON, y, BAR_BUTTON, h };
    /* a narrow window drops the times: */
    if (b.audio.x - 12 - b.time_x < time_w)
        b.time_x = 0;
    return b;
}

static int bar_in(const SDL_Rect *r, int x, int y)
{
    return r->w > 0 && x >= r->x && x < r->x + r->w && y >= r->y && y < r->y + r->h;
}

static int bar_shown(VideoState *is)
{
    return !cursor_hidden && is->ic && is->height > 2 * BAR_H;
}

/* Sends a seek that waited for the last one; 1 while the bar stays
   (the pointer on it, a drag, a seek waiting) */
static int bar_hold(VideoState *is)
{
    int x, y;

    if (bar_pending >= 0 && !is->seek_req) {
        if (seek_by_bytes || is->ic->duration <= 0) {
            int64_t size = avio_size(is->ic->pb);
            if (size > 0)
                stream_seek(is, size * bar_pending, 0, 1);
        } else {
            int64_t ts = bar_pending * is->ic->duration;
            if (is->ic->start_time != AV_NOPTS_VALUE)
                ts += is->ic->start_time;
            stream_seek(is, ts, 0, 0);
        }
        bar_pending = -1;
    }
    if (bar_drag || bar_pending >= 0)
        return 1;
    SDL_GetMouseState(&x, &y);
    return bar_shown(is) && SDL_GetMouseFocus() == window && y >= is->height - BAR_H;
}

static void bar_drag_to(VideoState *is, const Bar *b, int x)
{
    const SDL_Rect *r = bar_drag == BAR_SEEK ? &b->seek : &b->vol;
    double frac = r->w > 0 ? av_clipd((x - r->x) / (double)r->w, 0, 1) : 0;

    if (bar_drag == BAR_SEEK) {
        bar_pending = frac;
        bar_hold(is);
    } else {
        is->audio_volume = lrint(frac * BAR_VOLUME_MAX);
        is->muted = 0;
    }
}

static void bar_slider(const SDL_Rect *r, double frac, Uint32 fill)
{
    int cy = r->y + r->h / 2, x = r->x + lrint(frac * r->w);

    bar_color(BAR_TRACK);
    bar_rect(r->x, cy - 3, r->w, 6);
    bar_color(fill);
    bar_rect(r->x, cy - 3, x - r->x, 6);
    bar_color(BAR_FG);
    bar_rect(x - 3, cy - 8, 6, 16);
}

static void bar_draw(VideoState *is)
{
    char text[40], now[16], total[16];
    double length, pos, frac;
    int cy, ty, x;
    SDL_BlendMode mode;
    Bar b;

    if (!bar_shown(is))
        return;
    b = bar_layout(is);
    cy = b.play.y + BAR_ROW / 2;
    ty = cy - 7 * BAR_SCALE / 2;
    SDL_GetRenderDrawBlendMode(renderer, &mode);
    SDL_SetRenderDrawBlendMode(renderer, SDL_BLENDMODE_BLEND);
    SDL_SetRenderDrawColor(renderer, 0x18, 0x18, 0x18, 0xD0);
    bar_rect(0, b.y, is->width, BAR_H);
    SDL_SetRenderDrawBlendMode(renderer, mode);

    bar_color(BAR_FG);
    x = b.play.x + 11;
    if (is->paused || is->step) {
        for (int i = 0; i < 16; i++)
            bar_rect(x, cy - 8 + i, (FFMIN(i, 15 - i) + 1) * 14 / 8, 1);
    } else {
        bar_rect(x, cy - 8, 5, 16);
        bar_rect(x + 9, cy - 8, 5, 16);
    }
    bar_rect(b.stop.x + 10, cy - 8, 16, 16);
    /* loop: a ring with an arrowhead, lit when on: */
    bar_color(loop != 1 ? BAR_FILL : BAR_OFF);
    x = b.loop.x + 9;
    bar_rect(x, cy - 6, 18, 2);
    bar_rect(x, cy + 4, 18, 2);
    bar_rect(x, cy - 6, 2, 12);
    bar_rect(x + 16, cy - 6, 2, 12);
    for (int i = 0; i < 4; i++)
        bar_rect(x + 10 + i, cy - 9 + i, 1, 8 - 2 * i);

    length = bar_length(is);
    pos = bar_position(is);
    if (pos < 0)
        pos = bar_last * length;
    frac = length > 0 ? av_clipd(pos / length, 0, 1) : 0;
    if (bar_pending >= 0) {
        frac = bar_pending;
        pos = frac * length;
    }
    bar_last = frac;
    bar_color(BAR_FG);
    if (b.time_x) {
        bar_time(now, sizeof(now), pos, length >= 3600);
        bar_time(total, sizeof(total), length, length >= 3600);
        if (length > 0)
            snprintf(text, sizeof(text), "%s / %s", now, total);
        else
            snprintf(text, sizeof(text), "%s", now);
        bar_text(b.time_x, ty, text);
    }
    bar_slider(&b.seek, frac, BAR_FILL);

    bar_track(text, sizeof(text), is, AVMEDIA_TYPE_AUDIO, is->audio_stream);
    bar_text(b.audio.x + 6, ty, text);
    bar_track(text, sizeof(text), is, AVMEDIA_TYPE_SUBTITLE, is->subtitle_stream);
    bar_text(b.sub.x + 6, ty, text);

    bar_slider(&b.vol, is->audio_volume / (double)BAR_VOLUME_MAX, is->muted ? BAR_TRACK : BAR_FILL);
    bar_color(BAR_FG);
    bar_rect(b.vol.x + b.vol.w / 2, cy + 5, 1, 5);
    snprintf(text, sizeof(text), "%d%%", (is->audio_volume * 100 + SDL_MIX_MAXVOLUME / 2) / SDL_MIX_MAXVOLUME);
    bar_text(b.pct_x, ty, text);
}

/* Text subtitles go to the subtitles filter (libass) on the video,
   as -vf subtitles=FILE:si=N would; ffplay draws only bitmap ones.
   N counts subtitle tracks; -1: none */
static int bar_text_sub = -1;
static char bar_vf[4096];

static void bar_subtitles(VideoState *is)
{
    int i = is->subtitle_stream, n = 0;
    const AVCodecDescriptor *d;

    bar_text_sub = -1;
    /* none in the LGPL build: */
    if (i < 0 || !avfilter_get_by_name("subtitles"))
        return;
    d = avcodec_descriptor_get(is->ic->streams[i]->codecpar->codec_id);
    if (!d || !(d->props & AV_CODEC_PROP_TEXT_SUB))
        return;
    for (int j = 0; j < i; j++)
        if (is->ic->streams[j]->codecpar->codec_type == AVMEDIA_TYPE_SUBTITLE)
            n++;
    bar_text_sub = n;
}

/* The video filters with the text subtitles (video thread) */
static const char *bar_filters(const char *vf, int sub)
{
    char *opt = NULL, *esc = NULL;

    if (sub < 0 || (vf && strstr(vf, "subtitles")))
        return vf;
    /* escaped as an option value, then in the graph: */
    if (av_escape(&opt, input_filename, "\\':", AV_ESCAPE_MODE_BACKSLASH, 0) < 0 ||
        av_escape(&esc, opt, "\\'[],;", AV_ESCAPE_MODE_BACKSLASH, 0) < 0) {
        av_free(opt);
        return vf;
    }
    snprintf(bar_vf, sizeof(bar_vf), "%s%ssubtitles=filename=%s:si=%d",
             vf ? vf : "", vf ? "," : "", esc, sub);
    av_free(opt);
    av_free(esc);
    return bar_vf;
}

/* Clicks and drags on the bar: 1 when it took the event */
static int bar_event(VideoState *is, const SDL_Event *e)
{
    Bar b;
    int x, y;

    if (!is->ic || !is->width)
        return 0;
    b = bar_layout(is);
    switch (e->type) {
    case SDL_MOUSEBUTTONDOWN:
        if (e->button.button != SDL_BUTTON_LEFT || !bar_shown(is) || e->button.y < b.y)
            return 0;
        x = e->button.x;
        y = e->button.y;
        if (bar_in(&b.play, x, y)) {
            /* a paused seek steps unpaused; play ends the step: */
            if (is->step)
                is->step = 0;
            else
                toggle_pause(is);
        } else if (bar_in(&b.stop, x, y)) {
            is->step = 0;
            if (!is->paused)
                toggle_pause(is);
            bar_pending = 0;
            bar_hold(is);
        } else if (bar_in(&b.seek, x, y)) {
            bar_drag = BAR_SEEK;
            bar_drag_to(is, &b, x);
        } else if (bar_in(&b.audio, x, y)) {
            stream_cycle_channel(is, AVMEDIA_TYPE_AUDIO);
        } else if (bar_in(&b.sub, x, y)) {
            stream_cycle_channel(is, AVMEDIA_TYPE_SUBTITLE);
        } else if (bar_in(&b.loop, x, y)) {
            /* on: endless, as -loop 0; off: once */
            loop = loop != 1 ? 1 : 0;
        } else if (bar_in(&b.vol, x, y)) {
            bar_drag = BAR_VOLUME;
            bar_drag_to(is, &b, x);
        }
        break;
    case SDL_MOUSEMOTION:
        /* the bar comes back with the pointer, paused too: */
        if (cursor_hidden)
            is->force_refresh = 1;
        if (!bar_drag)
            return 0;
        bar_drag_to(is, &b, e->motion.x);
        break;
    case SDL_MOUSEBUTTONUP:
        if (!bar_drag || e->button.button != SDL_BUTTON_LEFT)
            return 0;
        bar_drag = BAR_NONE;
        break;
    default:
        return 0;
    }
    cursor_last_shown = av_gettime_relative();
    is->force_refresh = 1;
    return 1;
}
