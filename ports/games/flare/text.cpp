#include <SDL_ttf.h>
#include <algorithm>
#include <unordered_map>
#include <vector>
#include <ft2build.h>
#include FT_FREETYPE_H
#include FT_OUTLINE_H

struct Glyph {
	FT_UInt index;
	int left, top, w, h, advance;
	std::vector<Uint8> alpha;
};

struct TTF_Font {
	FT_Face face;
	int size, style;
	int ascent, height, skip;
	int line_top, line_height; // the underline, from the top
	std::unordered_map<Uint32, Glyph> glyphs, sharp;
};

static FT_Library library;

int TTF_Init() {
	if (!library && FT_Init_FreeType(&library)) {
		library = NULL;
		return SDL_SetError("FreeType doesn't start");
	}
	return 0;
}

int TTF_WasInit() { return library != NULL; }

void TTF_Quit() {
	if (library)
		FT_Done_FreeType(library);
	library = NULL;
}

static int up(FT_Pos v) { return (v + 63) >> 6; }

TTF_Font *TTF_OpenFont(const char *file, int size) {
	FT_Face face;
	if (FT_New_Face(library, file, 0, &face)) {
		SDL_SetError("Not a font: %s", file);
		return NULL;
	}
	if (!FT_IS_SCALABLE(face) || FT_Set_Char_Size(face, 0, size * 64, 0, 0)) {
		SDL_SetError("No such size in %s", file);
		FT_Done_Face(face);
		return NULL;
	}
	TTF_Font *f = new TTF_Font();
	FT_Fixed scale = face->size->metrics.y_scale;
	f->face = face;
	f->size = size;
	f->ascent = up(FT_MulFix(face->ascender, scale));
	f->height = f->ascent - up(FT_MulFix(face->descender, scale)) + 1;
	f->skip = up(FT_MulFix(face->height, scale));
	f->line_height = std::max(up(FT_MulFix(face->underline_thickness, scale)), 1);
	f->line_top = f->ascent - up(FT_MulFix(face->underline_position, scale)) - f->line_height / 2;
	return f;
}

void TTF_CloseFont(TTF_Font *f) {
	if (!f)
		return;
	FT_Done_Face(f->face);
	delete f;
}

void TTF_SetFontStyle(TTF_Font *f, int style) {
	f->style = style;
	f->glyphs.clear();
	f->sharp.clear();
}

int TTF_FontLineSkip(const TTF_Font *f) { return f->skip; }

static Uint32 next(const char *&s) {
	Uint8 c = *s++;
	int more = c >= 0xF0 ? 3 : c >= 0xE0 ? 2 : c >= 0xC0 ? 1 : 0;
	Uint32 code = more ? c & (0x3F >> more) : c;
	for (; more && (*s & 0xC0) == 0x80; more--)
		code = code << 6 | (*s++ & 0x3F);
	return code;
}

static const Glyph &glyph(TTF_Font *f, Uint32 code, bool blended) {
	std::unordered_map<Uint32, Glyph> &known = blended ? f->glyphs : f->sharp;
	auto found = known.find(code);
	if (found != known.end())
		return found->second;
	Glyph &g = known[code];
	g.index = FT_Get_Char_Index(f->face, code);
	if (FT_Load_Glyph(f->face, g.index, blended ? FT_LOAD_TARGET_NORMAL : FT_LOAD_TARGET_MONO))
		return g;
	FT_GlyphSlot slot = f->face->glyph;
	g.advance = up(slot->advance.x);
	if (slot->format == FT_GLYPH_FORMAT_OUTLINE) {
		if (f->style & TTF_STYLE_BOLD) {
			int extra = std::max(f->size / 24, 1);
			FT_Outline_Embolden(&slot->outline, extra * 64);
			g.advance += extra;
		}
		if (f->style & TTF_STYLE_ITALIC) {
			FT_Matrix slant = {0x10000, 0x366A, 0, 0x10000};
			FT_Outline_Transform(&slot->outline, &slant);
		}
	}
	if (FT_Render_Glyph(slot, blended ? FT_RENDER_MODE_NORMAL : FT_RENDER_MODE_MONO))
		return g;
	const FT_Bitmap &b = slot->bitmap;
	g.left = slot->bitmap_left;
	g.top = slot->bitmap_top;
	g.w = b.width;
	g.h = b.rows;
	g.alpha.resize(g.w * g.h);
	for (int y = 0; y < g.h; y++) {
		const Uint8 *row = b.buffer + y * b.pitch;
		for (int x = 0; x < g.w; x++)
			g.alpha[y * g.w + x] = b.pixel_mode == FT_PIXEL_MODE_MONO ? (row[x / 8] >> (7 - x % 8) & 1) * 255 : row[x];
	}
	return g;
}

struct Placed {
	const Glyph *glyph;
	int x;
};

// Where the glyphs go, and the width of the text
static int place(TTF_Font *f, const char *text, bool blended, std::vector<Placed> *to) {
	int x = 0, start = 0, end = 0;
	FT_UInt last = 0;
	bool kerning = FT_HAS_KERNING(f->face);
	while (*text) {
		const Glyph &g = glyph(f, next(text), blended);
		FT_Vector k;
		if (kerning && last && g.index && !FT_Get_Kerning(f->face, last, g.index, FT_KERNING_DEFAULT, &k))
			x += k.x >> 6;
		last = g.index;
		if (to)
			to->push_back(Placed{&g, x});
		start = std::min(start, x + g.left);
		end = std::max(end, x + std::max(g.advance, g.left + g.w));
		x += g.advance;
	}
	if (to)
		for (Placed &p : *to)
			p.x -= start;
	return end - start;
}

static int textHeight(TTF_Font *f) {
	return f->style & TTF_STYLE_UNDERLINE ? std::max(f->height, f->line_top + f->line_height) : f->height;
}

int TTF_SizeUTF8(TTF_Font *f, const char *text, int *w, int *h) {
	int width = place(f, text, true, NULL);
	if (w)
		*w = width;
	if (h)
		*h = textHeight(f);
	return 0;
}

static SDL_Surface *render(TTF_Font *f, const char *text, SDL_Color color, bool blended) {
	std::vector<Placed> placed;
	int w = place(f, text, blended, &placed), h = textHeight(f);
	if (w <= 0) {
		SDL_SetError("Text has zero width");
		return NULL;
	}
	SDL_Surface *s = SDL_CreateRGBSurfaceWithFormat(0, w, h, 32, SDL_PIXELFORMAT_ARGB8888);
	if (!s)
		return NULL;
	Uint32 rgb = color.r << 16 | color.g << 8 | color.b;
	int opacity = color.a ? color.a : 255;
	SDL_FillRect(s, NULL, rgb);
	Uint32 *pixels = static_cast<Uint32 *>(s->pixels);
	int pitch = s->pitch / 4;
	for (const Placed &p : placed) {
		const Glyph &g = *p.glyph;
		for (int y = 0; y < g.h; y++) {
			int to = f->ascent - g.top + y;
			if (to < 0 || to >= h)
				continue;
			for (int x = 0; x < g.w; x++) {
				Uint32 a = g.alpha[y * g.w + x] * opacity / 255;
				Uint32 &pixel = pixels[to * pitch + p.x + g.left + x];
				if (a > pixel >> 24)
					pixel = a << 24 | rgb;
			}
		}
	}
	if (f->style & TTF_STYLE_UNDERLINE) {
		SDL_Rect line = {0, f->line_top, w, f->line_height};
		SDL_FillRect(s, &line, Uint32(opacity) << 24 | rgb);
	}
	SDL_SetSurfaceBlendMode(s, SDL_BLENDMODE_BLEND);
	return s;
}

SDL_Surface *TTF_RenderUTF8_Blended(TTF_Font *f, const char *text, SDL_Color color) { return render(f, text, color, true); }
SDL_Surface *TTF_RenderUTF8_Solid(TTF_Font *f, const char *text, SDL_Color color) { return render(f, text, color, false); }
