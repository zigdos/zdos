// FTGL as far as Glest uses it (text.cpp)
#pragma once
#include <map>
#include <string>
#include <ft2build.h>
#include FT_FREETYPE_H
#include <GL/glew.h>

class FTPoint {
public:
	FTPoint(float x = 0, float y = 0) : x(x), y(y) {}
	float Xf() const { return x; }
	float Yf() const { return y; }

private:
	float x, y;
};

class FTBBox {
public:
	FTBBox(FTPoint lower, FTPoint upper) : lower(lower), upper(upper) {}
	const FTPoint &Lower() const { return lower; }
	const FTPoint &Upper() const { return upper; }

private:
	FTPoint lower, upper;
};

class FTFont {
public:
	FTFont(const char *path);
	virtual ~FTFont();
	FT_Error Error() const { return err; }
	bool FaceSize(unsigned size, unsigned res = 72);
	unsigned FaceSize() const { return size; }
	bool CharMap(FT_Encoding encoding);
	float LineHeight() const;
	float Advance(const char *s, int len = -1);
	float Advance(const wchar_t *s, int len = -1) { return Advance(utf8(s, len).c_str()); }
	FTBBox BBox(const char *s, int len = -1);
	virtual void Render(const char *s, int len = -1);
	void Render(const wchar_t *s, int len = -1) { Render(utf8(s, len).c_str()); }
	static std::string utf8(const wchar_t *s, int len);

protected:
	void quads(const char *s, int len);

private:
	struct Glyph {
		int w, h, left, top;
		float advance;
		int x, y; // in the sheet
	};
	const Glyph &glyph(unsigned code);
	void clear();
	void place(Glyph &g, const unsigned char *rows, int pitch);

	FT_Library lib;
	FT_Face face;
	FT_Error err;
	unsigned size;
	std::map<unsigned, Glyph> glyphs;
	GLuint sheet;
	int x, y, row;
};

class FTGLTextureFont : public FTFont {
public:
	using FTFont::FTFont;
};

// Drawn at the raster position
class FTGLPixmapFont : public FTFont {
public:
	using FTFont::FTFont;
	using FTFont::Render;
	void Render(const char *s, int len = -1) override;
};
