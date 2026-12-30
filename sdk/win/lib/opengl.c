/* Static part of -lopengl32: GLU */
#include "GL/glu.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define PI 3.14159265358979323846

const GLubyte *WINAPI gluErrorString(GLenum e) {
    switch (e) {
    case GL_NO_ERROR: return (const GLubyte *)"no error";
    case GL_INVALID_ENUM: case GLU_INVALID_ENUM: return (const GLubyte *)"invalid enumerant";
    case GL_INVALID_VALUE: case GLU_INVALID_VALUE: return (const GLubyte *)"invalid value";
    case GL_INVALID_OPERATION: return (const GLubyte *)"invalid operation";
    case GL_STACK_OVERFLOW: return (const GLubyte *)"stack overflow";
    case GL_STACK_UNDERFLOW: return (const GLubyte *)"stack underflow";
    case GL_OUT_OF_MEMORY: case GLU_OUT_OF_MEMORY: return (const GLubyte *)"out of memory";
    }
    return NULL;
}

const GLubyte *WINAPI gluGetString(GLenum name) {
    return (const GLubyte *)(name == GLU_VERSION ? "1.2" : name == GLU_EXTENSIONS ? "" : NULL);
}

/* MATRICES */

void WINAPI gluOrtho2D(GLdouble l, GLdouble r, GLdouble b, GLdouble t) {
    glOrtho(l, r, b, t, -1, 1);
}

void WINAPI gluPerspective(GLdouble fovy, GLdouble aspect, GLdouble n, GLdouble f) {
    GLdouble s = tan(fovy * PI / 360), m[16] = {0};
    if (s == 0 || aspect == 0 || n == f)
        return;
    m[0] = 1 / (s * aspect);
    m[5] = 1 / s;
    m[10] = -(f + n) / (f - n);
    m[11] = -1;
    m[14] = -2 * n * f / (f - n);
    glMultMatrixd(m);
}

void WINAPI gluPickMatrix(GLdouble x, GLdouble y, GLdouble w, GLdouble h, GLint *v) {
    if (w <= 0 || h <= 0)
        return;
    glTranslated((v[2] - 2 * (x - v[0])) / w, (v[3] - 2 * (y - v[1])) / h, 0);
    glScaled(v[2] / w, v[3] / h, 1);
}

static void unit(GLdouble *v) {
    GLdouble l = sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]);
    if (l != 0)
        for (int i = 0; i < 3; i++)
            v[i] /= l;
}

static void cross(const GLdouble *a, const GLdouble *b, GLdouble *o) {
    o[0] = a[1] * b[2] - a[2] * b[1];
    o[1] = a[2] * b[0] - a[0] * b[2];
    o[2] = a[0] * b[1] - a[1] * b[0];
}

void WINAPI gluLookAt(GLdouble ex, GLdouble ey, GLdouble ez, GLdouble cx, GLdouble cy, GLdouble cz, GLdouble ux, GLdouble uy, GLdouble uz) {
    GLdouble f[3] = {cx - ex, cy - ey, cz - ez}, up[3] = {ux, uy, uz}, s[3], u[3];
    unit(f);
    cross(f, up, s);
    unit(s);
    cross(s, f, u);
    GLdouble m[16] = {s[0], u[0], -f[0], 0, s[1], u[1], -f[1], 0, s[2], u[2], -f[2], 0, 0, 0, 0, 1};
    glMultMatrixd(m);
    glTranslated(-ex, -ey, -ez);
}

static void multiply(const GLdouble *a, const GLdouble *b, GLdouble *o) {
    for (int c = 0; c < 4; c++)
        for (int r = 0; r < 4; r++)
            o[c * 4 + r] = a[r] * b[c * 4] + a[r + 4] * b[c * 4 + 1] + a[r + 8] * b[c * 4 + 2] + a[r + 12] * b[c * 4 + 3];
}

static void apply(const GLdouble *m, const GLdouble *v, GLdouble *o) {
    for (int r = 0; r < 4; r++)
        o[r] = m[r] * v[0] + m[r + 4] * v[1] + m[r + 8] * v[2] + m[r + 12] * v[3];
}

static int invert(const GLdouble *m, GLdouble *o) {
    GLdouble a[4][8];
    for (int r = 0; r < 4; r++)
        for (int c = 0; c < 4; c++) {
            a[r][c] = m[c * 4 + r];
            a[r][c + 4] = r == c;
        }
    for (int i = 0; i < 4; i++) {
        int p = i;
        for (int r = i + 1; r < 4; r++)
            if (fabs(a[r][i]) > fabs(a[p][i]))
                p = r;
        if (a[p][i] == 0)
            return 0;
        for (int c = 0; c < 8; c++) {
            GLdouble t = a[i][c];
            a[i][c] = a[p][c];
            a[p][c] = t;
        }
        GLdouble d = a[i][i];
        for (int c = 0; c < 8; c++)
            a[i][c] /= d;
        for (int r = 0; r < 4; r++) {
            GLdouble k = a[r][i];
            for (int c = 0; r != i && c < 8; c++)
                a[r][c] -= k * a[i][c];
        }
    }
    for (int r = 0; r < 4; r++)
        for (int c = 0; c < 4; c++)
            o[c * 4 + r] = a[r][c + 4];
    return 1;
}

int WINAPI gluProject(GLdouble x, GLdouble y, GLdouble z, const GLdouble model[16], const GLdouble proj[16], const GLint view[4], GLdouble *wx, GLdouble *wy, GLdouble *wz) {
    GLdouble v[4] = {x, y, z, 1}, e[4], c[4];
    apply(model, v, e);
    apply(proj, e, c);
    if (c[3] == 0)
        return GL_FALSE;
    *wx = view[0] + view[2] * (c[0] / c[3] + 1) / 2;
    *wy = view[1] + view[3] * (c[1] / c[3] + 1) / 2;
    *wz = (c[2] / c[3] + 1) / 2;
    return GL_TRUE;
}

int WINAPI gluUnProject(GLdouble wx, GLdouble wy, GLdouble wz, const GLdouble model[16], const GLdouble proj[16], const GLint view[4], GLdouble *x, GLdouble *y, GLdouble *z) {
    GLdouble m[16], n[16], o[4];
    multiply(proj, model, m);
    if (!invert(m, n))
        return GL_FALSE;
    GLdouble v[4] = {(wx - view[0]) / view[2] * 2 - 1, (wy - view[1]) / view[3] * 2 - 1, wz * 2 - 1, 1};
    apply(n, v, o);
    if (o[3] == 0)
        return GL_FALSE;
    *x = o[0] / o[3];
    *y = o[1] / o[3];
    *z = o[2] / o[3];
    return GL_TRUE;
}

/* MIPMAPS: by GL_GENERATE_MIPMAP; other sizes than powers of two are
   scaled here */

static int power(int n) {
    int p = 1;
    while (p * 2 <= n && p < 4096)
        p *= 2;
    return n - p > p / 2 && p < 4096 ? p * 2 : p;
}

int WINAPI gluBuild2DMipmaps(GLenum target, GLint internal, GLint w, GLint h, GLenum format, GLenum type, const void *data) {
    GLint old;
    int pw = power(w), ph = power(h);
    if (w < 1 || h < 1)
        return GLU_INVALID_VALUE;
    glGetTexParameteriv(target, GL_GENERATE_MIPMAP, &old);
    glTexParameteri(target, GL_GENERATE_MIPMAP, GL_TRUE);
    if (pw == w && ph == h) {
        glTexImage2D(target, 0, internal, w, h, 0, format, type, data);
    } else if (type != GL_UNSIGNED_BYTE) {
        return GLU_INVALID_ENUM;
    } else {
        int n = format == GL_RGBA || format == GL_BGRA_EXT || format == GL_ABGR_EXT ? 4 : format == GL_RGB || format == GL_BGR_EXT ? 3 : format == GL_LUMINANCE_ALPHA ? 2 : 1;
        GLint align, row;
        glGetIntegerv(GL_UNPACK_ALIGNMENT, &align);
        glGetIntegerv(GL_UNPACK_ROW_LENGTH, &row);
        size_t pitch = ((size_t)(row ? row : w) * n + align - 1) / align * align;
        const GLubyte *in = data;
        GLubyte *out = malloc((size_t)pw * ph * n);
        if (!out)
            return GLU_OUT_OF_MEMORY;
        for (int y = 0; y < ph; y++)
            for (int x = 0; x < pw; x++) {
                float fx = (x + 0.5f) * w / pw - 0.5f, fy = (y + 0.5f) * h / ph - 0.5f;
                int x0 = fx < 0 ? 0 : (int)fx, y0 = fy < 0 ? 0 : (int)fy;
                int x1 = x0 + 1 < w ? x0 + 1 : x0, y1 = y0 + 1 < h ? y0 + 1 : y0;
                float a = fx < 0 ? 0 : fx - x0, b = fy < 0 ? 0 : fy - y0;
                for (int k = 0; k < n; k++) {
                    float top = in[y0 * pitch + x0 * n + k] * (1 - a) + in[y0 * pitch + x1 * n + k] * a;
                    float low = in[y1 * pitch + x0 * n + k] * (1 - a) + in[y1 * pitch + x1 * n + k] * a;
                    out[(y * pw + x) * n + k] = (GLubyte)(top * (1 - b) + low * b + 0.5f);
                }
            }
        glPushClientAttrib(GL_CLIENT_PIXEL_STORE_BIT);
        glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
        glPixelStorei(GL_UNPACK_ROW_LENGTH, 0);
        glPixelStorei(GL_UNPACK_SKIP_ROWS, 0);
        glPixelStorei(GL_UNPACK_SKIP_PIXELS, 0);
        glTexImage2D(target, 0, internal, pw, ph, 0, format, type, out);
        glPopClientAttrib();
        free(out);
    }
    glTexParameteri(target, GL_GENERATE_MIPMAP, old);
    return 0;
}

int WINAPI gluBuild1DMipmaps(GLenum target, GLint internal, GLint w, GLenum format, GLenum type, const void *data) {
    return gluBuild2DMipmaps(target, internal, w, 1, format, type, data);
}

/* QUADRICS */

struct GLUquadric { GLenum style, normals, way; GLboolean texture; };

GLUquadric *WINAPI gluNewQuadric(void) {
    GLUquadric *q = malloc(sizeof *q);
    if (q)
        *q = (GLUquadric){GLU_FILL, GLU_SMOOTH, GLU_OUTSIDE, GL_FALSE};
    return q;
}

void WINAPI gluDeleteQuadric(GLUquadric *q) { free(q); }
void WINAPI gluQuadricDrawStyle(GLUquadric *q, GLenum style) { q->style = style; }
void WINAPI gluQuadricNormals(GLUquadric *q, GLenum normals) { q->normals = normals; }
void WINAPI gluQuadricOrientation(GLUquadric *q, GLenum way) { q->way = way; }
void WINAPI gluQuadricTexture(GLUquadric *q, GLboolean on) { q->texture = on; }

typedef struct { GLdouble r, z, nr, nz, t; } Ring;

static void corner(const GLUquadric *q, const Ring *g, GLdouble angle, GLdouble s, int disk) {
    GLdouble way = q->way == GLU_INSIDE ? -1 : 1, x = sin(angle), y = cos(angle);
    if (q->normals != GLU_NONE)
        glNormal3d(x * g->nr * way, y * g->nr * way, g->nz * way);
    if (q->texture)
        glTexCoord2d(disk ? (1 + x * g->t) / 2 : s, disk ? (1 + y * g->t) / 2 : g->t);
    glVertex3d(x * g->r, y * g->r, g->z);
}

static void band(const GLUquadric *q, const Ring *a, const Ring *b, int slices, GLdouble from, GLdouble sweep, int disk) {
    int inside = q->way == GLU_INSIDE;
    glBegin(q->style == GLU_POINT ? GL_POINTS : q->style == GLU_FILL ? GL_QUAD_STRIP : GL_LINES);
    for (int i = 0; i <= slices; i++) {
        GLdouble s = (GLdouble)i / slices, angle = from + sweep * s;
        corner(q, inside ? b : a, angle, s, disk);
        corner(q, inside ? a : b, angle, s, disk);
        if (i < slices && (q->style == GLU_LINE || q->style == GLU_SILHOUETTE)) {
            corner(q, a, angle, s, disk);
            corner(q, a, from + sweep * (i + 1) / slices, (GLdouble)(i + 1) / slices, disk);
        }
    }
    glEnd();
}

void WINAPI gluSphere(GLUquadric *q, GLdouble r, GLint slices, GLint stacks) {
    Ring a = {0, -r, 0, -1, 0};
    for (int i = 1; i <= stacks; i++) {
        GLdouble k = PI * i / stacks, s = i == stacks ? 0 : sin(k), c = -cos(k);
        Ring b = {r * s, r * c, s, c, (GLdouble)i / stacks};
        band(q, &b, &a, slices, 0, 2 * PI, 0);
        a = b;
    }
}

void WINAPI gluCylinder(GLUquadric *q, GLdouble base, GLdouble top, GLdouble h, GLint slices, GLint stacks) {
    GLdouble l = sqrt((base - top) * (base - top) + h * h), nr = l ? h / l : 1, nz = l ? (base - top) / l : 0;
    Ring a = {base, 0, nr, nz, 0};
    for (int i = 1; i <= stacks; i++) {
        GLdouble k = (GLdouble)i / stacks;
        Ring b = {base + (top - base) * k, h * k, nr, nz, k};
        band(q, &b, &a, slices, 0, 2 * PI, 0);
        a = b;
    }
}

void WINAPI gluPartialDisk(GLUquadric *q, GLdouble inner, GLdouble outer, GLint slices, GLint loops, GLdouble start, GLdouble sweep) {
    Ring a = {inner, 0, 0, 1, outer ? inner / outer : 0};
    for (int i = 1; i <= loops; i++) {
        GLdouble r = inner + (outer - inner) * i / loops;
        Ring b = {r, 0, 0, 1, outer ? r / outer : 0};
        band(q, &a, &b, slices, start * PI / 180, sweep * PI / 180, 1);
        a = b;
    }
}

void WINAPI gluDisk(GLUquadric *q, GLdouble inner, GLdouble outer, GLint slices, GLint loops) {
    gluPartialDisk(q, inner, outer, slices, loops, 0, 360);
}
