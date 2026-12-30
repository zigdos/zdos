/* <GL/glu.h>: GLU's matrices, mipmaps, and quadrics (a static part of
   -lopengl32); no tessellator, no NURBS */
#pragma once
#pragma GCC system_header
#include "gl.h"
#ifdef __cplusplus
extern "C" {
#endif

#define GLU_FALSE 0
#define GLU_TRUE 1
#define GLU_VERSION 100800
#define GLU_EXTENSIONS 100801
#define GLU_INVALID_ENUM 100900
#define GLU_INVALID_VALUE 100901
#define GLU_OUT_OF_MEMORY 100902
#define GLU_SMOOTH 100000
#define GLU_FLAT 100001
#define GLU_NONE 100002
#define GLU_POINT 100010
#define GLU_LINE 100011
#define GLU_FILL 100012
#define GLU_SILHOUETTE 100013
#define GLU_OUTSIDE 100020
#define GLU_INSIDE 100021

typedef struct GLUquadric GLUquadric, GLUquadricObj;

const GLubyte *WINAPI gluErrorString(GLenum error);
const GLubyte *WINAPI gluGetString(GLenum name);
void WINAPI gluOrtho2D(GLdouble left, GLdouble right, GLdouble bottom, GLdouble top);
void WINAPI gluPerspective(GLdouble fovy, GLdouble aspect, GLdouble zNear, GLdouble zFar);
void WINAPI gluPickMatrix(GLdouble x, GLdouble y, GLdouble w, GLdouble h, GLint *viewport);
void WINAPI gluLookAt(GLdouble ex, GLdouble ey, GLdouble ez, GLdouble cx, GLdouble cy, GLdouble cz, GLdouble ux, GLdouble uy, GLdouble uz);
int WINAPI gluProject(GLdouble x, GLdouble y, GLdouble z, const GLdouble model[16], const GLdouble proj[16], const GLint view[4], GLdouble *wx, GLdouble *wy, GLdouble *wz);
int WINAPI gluUnProject(GLdouble wx, GLdouble wy, GLdouble wz, const GLdouble model[16], const GLdouble proj[16], const GLint view[4], GLdouble *x, GLdouble *y, GLdouble *z);
int WINAPI gluBuild2DMipmaps(GLenum target, GLint components, GLint w, GLint h, GLenum format, GLenum type, const void *data);
int WINAPI gluBuild1DMipmaps(GLenum target, GLint components, GLint w, GLenum format, GLenum type, const void *data);
GLUquadric *WINAPI gluNewQuadric(void);
void WINAPI gluDeleteQuadric(GLUquadric *q);
void WINAPI gluQuadricDrawStyle(GLUquadric *q, GLenum style);
void WINAPI gluQuadricNormals(GLUquadric *q, GLenum normals);
void WINAPI gluQuadricOrientation(GLUquadric *q, GLenum way);
void WINAPI gluQuadricTexture(GLUquadric *q, GLboolean on);
void WINAPI gluSphere(GLUquadric *q, GLdouble r, GLint slices, GLint stacks);
void WINAPI gluCylinder(GLUquadric *q, GLdouble base, GLdouble top, GLdouble h, GLint slices, GLint stacks);
void WINAPI gluDisk(GLUquadric *q, GLdouble inner, GLdouble outer, GLint slices, GLint loops);
void WINAPI gluPartialDisk(GLUquadric *q, GLdouble inner, GLdouble outer, GLint slices, GLint loops, GLdouble start, GLdouble sweep);

#ifdef __cplusplus
}
#endif
