/* OPENGL: OPENGL.ZDL and GLU drawing into the bitmap of a memory DC:
   formats, contexts, matrices, textures, arrays, and lists */
#include <windows.h>
#include <GL/gl.h>
#include <GL/glext.h>
#include <GL/glu.h>
#include <GL/wglext.h>
#include <math.h>
#include <stdlib.h>
#include "wt.h"
#include "zdos.h"

ZDOS_PROGRAM_FLAGS(0); /* a text program */

#define SIZE 64
#define DONE() CHECK(glGetError() == GL_NO_ERROR, "a GL error")

static HDC dc;
static HGLRC rc;
static DWORD *bits;

static int at(int x, int y, int r, int g, int b) {
    GLubyte p[4];
    glReadPixels(x, y, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, p);
    return abs(p[0] - r) <= 3 && abs(p[1] - g) <= 3 && abs(p[2] - b) <= 3;
}

static void plain(void) {
    glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
    glMatrixMode(GL_PROJECTION);
    glLoadIdentity();
    gluOrtho2D(0, SIZE, 0, SIZE);
    glMatrixMode(GL_MODELVIEW);
    glLoadIdentity();
}

static const char *formats(void) {
    BITMAPINFO info = {{sizeof(BITMAPINFOHEADER), SIZE, -SIZE, 1, 32}};
    PIXELFORMATDESCRIPTOR p = {sizeof p, 1, PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER, PFD_TYPE_RGBA, 32};
    dc = CreateCompatibleDC(NULL);
    SelectObject(dc, CreateDIBSection(dc, &info, DIB_RGB_COLORS, (void **)&bits, NULL, 0));
    int n = ChoosePixelFormat(dc, &p);
    CHECK(n > 0 && DescribePixelFormat(dc, n, sizeof p, &p) >= n, "no format");
    CHECK(p.dwFlags & PFD_SUPPORT_OPENGL && p.cDepthBits >= 16 && p.cStencilBits == 8, "format %d", n);
    CHECK(SetPixelFormat(dc, n, &p) && GetPixelFormat(dc) == n, "not set");
    CHECK((rc = wglCreateContext(dc)) && wglMakeCurrent(dc, rc), "no context");
    CHECK(wglGetCurrentContext() == rc && wglGetCurrentDC() == dc, "not current");
    CHECK(atof((const char *)glGetString(GL_VERSION)) >= 1.2, "version");
    CHECK(strstr((const char *)glGetString(GL_EXTENSIONS), "GL_ARB_multitexture"), "extensions");
    GLint v[4];
    glGetIntegerv(GL_VIEWPORT, v);
    CHECK(v[2] == SIZE && v[3] == SIZE, "viewport %d x %d", v[2], v[3]);
    DONE();
    return NULL;
}

static const char *shapes(void) {
    plain();
    glColor3f(1, 0, 0);
    glRecti(8, 8, 24, 24);
    glColor3ub(0, 255, 0);
    glBegin(GL_TRIANGLES);
    glVertex2i(30, 10);
    glVertex2i(60, 10);
    glVertex2i(45, 50);
    glEnd();
    CHECK(at(16, 16, 255, 0, 0) && at(45, 20, 0, 255, 0) && at(2, 2, 0, 0, 0), "colors");
    CHECK(SwapBuffers(dc), "SwapBuffers");
    GdiFlush();
    CHECK((bits[(SIZE - 1 - 16) * SIZE + 16] & 0xFFFFFF) == 0xFF0000, "the bitmap has %lx", bits[(SIZE - 1 - 16) * SIZE + 16]);
    DONE();
    return NULL;
}

static const char *pace(void) {
    BOOL (WINAPI *interval)(int) = (void *)wglGetProcAddress("wglSwapIntervalEXT");
    DWORD ms[2];
    CHECK(interval, "no wglSwapIntervalEXT");
    for (int on = 0; on < 2; on++) {
        interval(on);
        SwapBuffers(dc);
        DWORD from = GetTickCount();
        for (int i = 0; i < 30; i++) SwapBuffers(dc);
        ms[on] = GetTickCount() - from;
    }
    CHECK(ms[0] < 300 && ms[1] >= 440 && ms[1] < 900, "30 frames in %lu and %lu ms", ms[0], ms[1]);
    DONE();
    return NULL;
}

static const char *matrices(void) {
    GLdouble model[16], proj[16], x, y, z;
    GLint view[4];
    plain();
    glMatrixMode(GL_PROJECTION);
    glLoadIdentity();
    gluPerspective(90, 1, 1, 100);
    glMatrixMode(GL_MODELVIEW);
    gluLookAt(0, 0, 5, 0, 0, 0, 0, 1, 0);
    glGetDoublev(GL_MODELVIEW_MATRIX, model);
    glGetDoublev(GL_PROJECTION_MATRIX, proj);
    glGetIntegerv(GL_VIEWPORT, view);
    CHECK(gluProject(2.5, 0, 0, model, proj, view, &x, &y, &z), "gluProject");
    CHECK(fabs(x - SIZE * 0.75) < 0.01 && fabs(y - SIZE / 2) < 0.01, "at %f, %f", x, y);
    CHECK(gluUnProject(x, y, z, model, proj, view, &x, &y, &z), "gluUnProject");
    CHECK(fabs(x - 2.5) < 0.01 && fabs(y) < 0.01 && fabs(z) < 0.05, "back at %f, %f, %f", x, y, z);
    glEnable(GL_DEPTH_TEST);
    GLUquadric *q = gluNewQuadric();
    glColor3f(0, 0, 1);
    gluSphere(q, 2, 16, 16);
    glColor3f(1, 0, 0);
    gluDisk(q, 0, 4, 16, 1);
    gluDeleteQuadric(q);
    glDisable(GL_DEPTH_TEST);
    CHECK(at(32, 32, 0, 0, 255), "the sphere");
    CHECK(at(51, 32, 255, 0, 0), "the disk behind it");
    DONE();
    return NULL;
}

static const char *textures(void) {
    GLubyte t[3 * 3 * 3];
    GLuint name;
    GLint w;
    for (int i = 0; i < 27; i++)
        t[i] = i % 3 == 1 ? 200 : 0;
    plain();
    glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
    glGenTextures(1, &name);
    glBindTexture(GL_TEXTURE_2D, name);
    CHECK(gluBuild2DMipmaps(GL_TEXTURE_2D, 3, 3, 3, GL_RGB, GL_UNSIGNED_BYTE, t) == 0, "gluBuild2DMipmaps");
    glGetTexLevelParameteriv(GL_TEXTURE_2D, 1, GL_TEXTURE_WIDTH, &w);
    CHECK(w >= 1, "no level 1");
    glEnable(GL_TEXTURE_2D);
    glColor3f(0.5f, 0.5f, 0.5f);
    glBegin(GL_QUADS);
    glTexCoord2f(0, 0); glVertex2i(0, 0);
    glTexCoord2f(1, 0); glVertex2i(SIZE, 0);
    glTexCoord2f(1, 1); glVertex2i(SIZE, SIZE);
    glTexCoord2f(0, 1); glVertex2i(0, SIZE);
    glEnd();
    glDisable(GL_TEXTURE_2D);
    CHECK(at(32, 32, 0, 100, 0), "the texture");
    glDeleteTextures(1, &name);
    CHECK(!glIsTexture(name), "the texture stays");
    DONE();
    return NULL;
}

static const char *arrays(void) {
    static const GLfloat v[] = {4, 4, 60, 4, 60, 60, 4, 60};
    static const GLushort order[] = {0, 1, 2, 0, 2, 3};
    PFNGLBINDBUFFERARBPROC bind = (PFNGLBINDBUFFERARBPROC)wglGetProcAddress("glBindBufferARB");
    PFNGLBUFFERDATAARBPROC data = (PFNGLBUFFERDATAARBPROC)wglGetProcAddress("glBufferDataARB");
    CHECK(bind && data && !wglGetProcAddress("glNoSuchThing"), "wglGetProcAddress");
    plain();
    bind(GL_ARRAY_BUFFER_ARB, 7);
    data(GL_ARRAY_BUFFER_ARB, sizeof v, v, GL_STATIC_DRAW_ARB);
    glEnableClientState(GL_VERTEX_ARRAY);
    glVertexPointer(2, GL_FLOAT, 0, NULL);
    glColor3f(1, 1, 0);
    glDrawElements(GL_TRIANGLES, 6, GL_UNSIGNED_SHORT, order);
    glDisableClientState(GL_VERTEX_ARRAY);
    bind(GL_ARRAY_BUFFER_ARB, 0);
    CHECK(at(10, 50, 255, 255, 0) && at(50, 10, 255, 255, 0) && at(1, 1, 0, 0, 0), "colors");
    DONE();
    return NULL;
}

static const char *listed(void) {
    GLuint n = glGenLists(2);
    CHECK(n, "glGenLists");
    plain();
    glNewList(n, GL_COMPILE);
    glRecti(0, 0, 8, 8);
    glTranslatef(16, 0, 0);
    glEndList();
    CHECK(at(4, 4, 0, 0, 0), "drawn already");
    glColor3f(0, 1, 1);
    GLubyte names[] = {0, 0, 0};
    glListBase(n);
    glCallLists(3, GL_UNSIGNED_BYTE, names);
    CHECK(at(4, 4, 0, 255, 255) && at(20, 4, 0, 255, 255) && at(36, 4, 0, 255, 255) && at(52, 4, 0, 0, 0), "colors");
    glDeleteLists(n, 2);
    glEnd();
    CHECK(glGetError() == GL_INVALID_OPERATION, "glEnd alone");
    DONE();
    return NULL;
}

static const char *released(void) {
    CHECK(wglMakeCurrent(NULL, NULL) && !wglGetCurrentContext(), "still current");
    CHECK(wglDeleteContext(rc), "wglDeleteContext");
    return NULL;
}

static const struct wt_case cases[] = {CASE(formats), CASE(shapes), CASE(pace), CASE(matrices), CASE(textures), CASE(arrays), CASE(listed), CASE(released)};

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d) {
    (void)a, (void)b, (void)c, (void)d;
    return wt_main("OPENGL", cases, COUNT(cases));
}
