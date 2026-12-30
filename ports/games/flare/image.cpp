#include <SDL_image.h>
#include <csetjmp>
#include <cstdio>
#include <png.h>
extern "C" {
#include <jpeglib.h>
}

static SDL_Surface *create(unsigned w, unsigned h, Uint32 format) {
	if (w == 0 || h == 0 || w > 32768 || h > 32768) {
		SDL_SetError("Bad picture size");
		return NULL;
	}
	return SDL_CreateRGBSurfaceWithFormat(0, w, h, 32, format);
}

static SDL_Surface *loadPNG(FILE *f) {
	png_image image = {};
	image.version = PNG_IMAGE_VERSION;
	SDL_Surface *s = NULL;
	if (png_image_begin_read_from_stdio(&image, f)) {
		image.format = PNG_FORMAT_BGRA;
		s = create(image.width, image.height, SDL_PIXELFORMAT_ARGB8888);
		if (s && !png_image_finish_read(&image, NULL, s->pixels, s->pitch, NULL)) {
			SDL_FreeSurface(s);
			s = NULL;
		}
	}
	if (PNG_IMAGE_FAILED(image))
		SDL_SetError("%s", image.message);
	png_image_free(&image);
	return s;
}

struct JpegError {
	jpeg_error_mgr base;
	jmp_buf back;
};

static void jpegFailed(j_common_ptr info) {
	char message[JMSG_LENGTH_MAX];
	info->err->format_message(info, message);
	SDL_SetError("%s", message);
	longjmp(reinterpret_cast<JpegError *>(info->err)->back, 1);
}

static void jpegWarned(j_common_ptr) {}

static SDL_Surface *loadJPEG(FILE *f) {
	jpeg_decompress_struct info;
	JpegError err;
	SDL_Surface *volatile s = NULL;
	Uint8 *volatile line = NULL;
	info.err = jpeg_std_error(&err.base);
	err.base.error_exit = jpegFailed;
	err.base.output_message = jpegWarned;
	if (setjmp(err.back)) {
		jpeg_destroy_decompress(&info);
		SDL_free(line);
		SDL_FreeSurface(s);
		return NULL;
	}
	jpeg_create_decompress(&info);
	jpeg_stdio_src(&info, f);
	jpeg_read_header(&info, TRUE);
	info.out_color_space = JCS_RGB;
	jpeg_start_decompress(&info);
	s = create(info.output_width, info.output_height, SDL_PIXELFORMAT_RGB888);
	line = static_cast<Uint8 *>(SDL_malloc(info.output_width * 3 + 1));
	while (s && line && info.output_scanline < info.output_height) {
		Uint32 *to = reinterpret_cast<Uint32 *>(static_cast<Uint8 *>(s->pixels) + info.output_scanline * s->pitch);
		JSAMPROW row = line;
		jpeg_read_scanlines(&info, &row, 1);
		for (unsigned x = 0; x < info.output_width; x++, row += 3)
			to[x] = row[0] << 16 | row[1] << 8 | row[2];
	}
	// Also for a picture that wasn't read to its end:
	jpeg_abort_decompress(&info);
	jpeg_destroy_decompress(&info);
	SDL_free(line);
	return s;
}

SDL_Surface *IMG_Load(const char *file) {
	FILE *f = fopen(file, "rb");
	if (!f) {
		SDL_SetError("Couldn't open %s", file);
		return NULL;
	}
	SDL_Surface *s = NULL;
	int first = getc(f);
	rewind(f);
	if (first == 0x89)
		s = loadPNG(f);
	else if (first == 0xFF)
		s = loadJPEG(f);
	else
		SDL_SetError("Not a PNG or JPEG file");
	fclose(f);
	return s;
}

SDL_Texture *IMG_LoadTexture(SDL_Renderer *renderer, const char *file) {
	SDL_Surface *s = IMG_Load(file);
	if (!s)
		return NULL;
	SDL_Texture *t = SDL_CreateTextureFromSurface(renderer, s);
	SDL_FreeSurface(s);
	return t;
}
