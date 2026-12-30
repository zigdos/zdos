#include <FTGL/ftgl.h>
#include <algorithm>
#include <cstring>
#include <sstream>
#include <string>
#include <vector>

static const int side = 512;

FTFont::FTFont(const char *path) : lib(NULL), face(NULL), size(0), sheet(0), x(0), y(0), row(0) {
	err = FT_Init_FreeType(&lib);
	if (!err)
		err = FT_New_Face(lib, path ? path : "", 0, &face);
	if (!err)
		FaceSize(24);
}

FTFont::~FTFont() {
	clear();
	if (face)
		FT_Done_Face(face);
	if (lib)
		FT_Done_FreeType(lib);
}

void FTFont::clear() {
	glyphs.clear();
	if (sheet)
		glDeleteTextures(1, &sheet);
	sheet = 0;
	x = y = row = 0;
}

bool FTFont::FaceSize(unsigned s, unsigned res) {
	if (!face)
		return false;
	if (s == size)
		return true;
	clear();
	err = FT_Set_Char_Size(face, 0, s * 64, res, res);
	if (!err)
		size = s;
	return !err;
}

bool FTFont::CharMap(FT_Encoding encoding) {
	if (!face)
		return false;
	err = FT_Select_Charmap(face, encoding);
	return !err;
}

float FTFont::LineHeight() const { return face ? face->size->metrics.height / 64.0f : 0; }

void FTFont::place(Glyph &g, const unsigned char *rows, int pitch) {
	if (x + g.w + 1 > side) {
		x = 0;
		y += row;
		row = 0;
	}
	if (g.w + 1 > side || y + g.h + 1 > side) {
		g.w = g.h = 0;
		return;
	}
	std::vector<unsigned char> alpha((g.w + 1) * (g.h + 1));
	for (int i = 0; i < g.h; i++)
		std::copy_n(rows + i * pitch, g.w, &alpha[i * (g.w + 1)]);

	GLint old, align;
	glGetIntegerv(GL_TEXTURE_BINDING_2D, &old);
	glGetIntegerv(GL_UNPACK_ALIGNMENT, &align);
	glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
	if (!sheet) {
		std::vector<unsigned char> empty(side * side);
		glGenTextures(1, &sheet);
		glBindTexture(GL_TEXTURE_2D, sheet);
		glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR);
		glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
		glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
		glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
		glTexImage2D(GL_TEXTURE_2D, 0, GL_ALPHA, side, side, 0, GL_ALPHA, GL_UNSIGNED_BYTE, empty.data());
	}
	glBindTexture(GL_TEXTURE_2D, sheet);
	glTexSubImage2D(GL_TEXTURE_2D, 0, x, y, g.w + 1, g.h + 1, GL_ALPHA, GL_UNSIGNED_BYTE, alpha.data());
	glPixelStorei(GL_UNPACK_ALIGNMENT, align);
	glBindTexture(GL_TEXTURE_2D, old);

	g.x = x;
	g.y = y;
	x += g.w + 1;
	row = std::max(row, g.h + 1);
}

const FTFont::Glyph &FTFont::glyph(unsigned code) {
	auto i = glyphs.find(code);
	if (i != glyphs.end())
		return i->second;
	Glyph g = {};
	if (face && FT_Load_Char(face, code, FT_LOAD_RENDER) == 0) {
		FT_GlyphSlot s = face->glyph;
		g.w = s->bitmap.width;
		g.h = s->bitmap.rows;
		g.left = s->bitmap_left;
		g.top = s->bitmap_top;
		g.advance = s->advance.x / 64.0f;
		if (g.w > 0 && g.h > 0)
			place(g, s->bitmap.buffer, s->bitmap.pitch);
	}
	return glyphs[code] = g;
}

static unsigned next(const char *&s, const char *end) {
	unsigned c = (unsigned char)*s++;
	int n = c >= 0xF0 ? 3 : c >= 0xE0 ? 2 : c >= 0xC0 ? 1 : 0;
	if (n)
		c &= 0x3F >> n;
	while (n-- > 0 && s < end && ((unsigned char)*s & 0xC0) == 0x80)
		c = c << 6 | ((unsigned char)*s++ & 0x3F);
	return c;
}

std::string FTFont::utf8(const wchar_t *s, int len) {
	std::string out;
	for (; *s && len != 0; s++, len--) {
		unsigned c = *s;
		if (c < 0x80) {
			out += char(c);
			continue;
		}
		int n = c < 0x800 ? 1 : c < 0x10000 ? 2 : 3;
		out += char((0xF00 >> (n + 1) & 0xFF) | c >> 6 * n);
		while (n-- > 0)
			out += char(0x80 | (c >> 6 * n & 0x3F));
	}
	return out;
}

static const char *endOf(const char *s, int len) { return s + (len < 0 ? strlen(s) : strnlen(s, len)); }

float FTFont::Advance(const char *s, int len) {
	float a = 0;
	for (const char *end = endOf(s, len); s < end;)
		a += glyph(next(s, end)).advance;
	return a;
}

FTBBox FTFont::BBox(const char *s, int len) {
	float pen = 0, x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9;
	for (const char *end = endOf(s, len); s < end;) {
		const Glyph &g = glyph(next(s, end));
		if (g.w > 0) {
			x0 = std::min(x0, pen + g.left);
			x1 = std::max(x1, pen + g.left + g.w);
			y0 = std::min(y0, float(g.top - g.h));
			y1 = std::max(y1, float(g.top));
		}
		pen += g.advance;
	}
	return x0 > x1 ? FTBBox(FTPoint(), FTPoint()) : FTBBox(FTPoint(x0, y0), FTPoint(x1, y1));
}

void FTFont::quads(const char *s, int len) {
	const char *end = endOf(s, len);
	Advance(s, len);
	if (!sheet)
		return;
	glPushAttrib(GL_ENABLE_BIT | GL_COLOR_BUFFER_BIT | GL_TEXTURE_BIT);
	glEnable(GL_BLEND);
	glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
	glEnable(GL_TEXTURE_2D);
	glTexEnvi(GL_TEXTURE_ENV, GL_TEXTURE_ENV_MODE, GL_MODULATE);
	glBindTexture(GL_TEXTURE_2D, sheet);
	glBegin(GL_QUADS);
	for (float pen = 0; s < end;) {
		const Glyph &g = glyph(next(s, end));
		float l = pen + g.left, t = g.top;
		for (int k = 0; g.w > 0 && k < 4; k++) {
			int right = k == 1 || k == 2 ? g.w : 0, down = k < 2 ? g.h : 0;
			glTexCoord2f(float(g.x + right) / side, float(g.y + down) / side);
			glVertex2f(l + right, t - down);
		}
		pen += g.advance;
	}
	glEnd();
	glPopAttrib();
}

void FTFont::Render(const char *s, int len) { quads(s, len); }

void FTGLPixmapFont::Render(const char *s, int len) {
	GLboolean valid;
	GLfloat at[4], color[4];
	GLint view[4], mode;
	glGetBooleanv(GL_CURRENT_RASTER_POSITION_VALID, &valid);
	if (!valid)
		return;
	glGetFloatv(GL_CURRENT_RASTER_POSITION, at);
	glGetFloatv(GL_CURRENT_RASTER_COLOR, color);
	glGetIntegerv(GL_VIEWPORT, view);
	glGetIntegerv(GL_MATRIX_MODE, &mode);

	glPushAttrib(GL_ENABLE_BIT | GL_CURRENT_BIT);
	glDisable(GL_LIGHTING);
	glDisable(GL_FOG);
	glDisable(GL_CULL_FACE);
	glDisable(GL_DEPTH_TEST);
	glDisable(GL_ALPHA_TEST);
	glMatrixMode(GL_PROJECTION);
	glPushMatrix();
	glLoadIdentity();
	glOrtho(view[0], view[0] + view[2], view[1], view[1] + view[3], -1, 1);
	glMatrixMode(GL_MODELVIEW);
	glPushMatrix();
	glLoadIdentity();
	glTranslatef(int(at[0] + 0.5f), int(at[1] + 0.5f), 0);
	glColor4fv(color);
	quads(s, len);
	glPopMatrix();
	glMatrixMode(GL_PROJECTION);
	glPopMatrix();
	glMatrixMode(mode);
	glPopAttrib();
	glBitmap(0, 0, 0, 0, Advance(s, len), 0, NULL);
}

GLenum glewInit() { return GLEW_OK; }

GLboolean glewIsSupported(const char *names) {
	const char *have = (const char *)glGetString(GL_EXTENSIONS);
	std::string all = std::string(" ") + (have ? have : "") + " ", name;
	for (std::istringstream each(names); each >> name;)
		if (name.compare(0, 13, "GL_VERSION_1_") != 0 && all.find(" " + name + " ") == std::string::npos)
			return GL_FALSE;
	return GL_TRUE;
}

const GLubyte *glewGetErrorString(GLenum) { return (const GLubyte *)"No error"; }
const GLubyte *glewGetString(GLenum) { return (const GLubyte *)"OPENGL.ZDL"; }

GLint gluScaleImage(GLenum format, GLsizei w, GLsizei h, GLenum type, const void *from,
	GLsizei tow, GLsizei toh, GLenum totype, void *to) {
	int n = format == GL_RGBA ? 4 : format == GL_RGB ? 3 : format == GL_LUMINANCE_ALPHA ? 2 : 1;
	if (type != GL_UNSIGNED_BYTE || totype != GL_UNSIGNED_BYTE)
		return GLU_INVALID_ENUM;
	const unsigned char *a = (const unsigned char *)from;
	unsigned char *b = (unsigned char *)to;
	for (int y = 0; y < toh; y++)
		for (int x = 0; x < tow; x++) {
			int x0 = x * w / tow, x1 = std::max(x0 + 1, (x + 1) * w / tow);
			int y0 = y * h / toh, y1 = std::max(y0 + 1, (y + 1) * h / toh);
			for (int c = 0; c < n; c++) {
				unsigned sum = 0;
				for (int j = y0; j < y1; j++)
					for (int i = x0; i < x1; i++)
						sum += a[(j * w + i) * n + c];
				*b++ = sum / ((x1 - x0) * (y1 - y0));
			}
		}
	return 0;
}

#include "gl_wrap.h"
#include <stdexcept>

namespace Shared {
	namespace Platform {
		void createGlFontBitmaps(uint32 &, const string &, int, int, int, FontMetrics &) {
			throw std::runtime_error("--enable-legacyfonts isn't supported on ZDOS");
		}
		void createGlFontOutlines(uint32 &, const string &, int, float, int, FontMetrics &) {
			throw std::runtime_error("--enable-legacyfonts isn't supported on ZDOS");
		}
	}
}
