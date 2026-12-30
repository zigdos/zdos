// GLEW as far as Glest uses it. OPENGL.ZDL has no shaders and no
// framebuffer objects: Glest asks first, the calls below do nothing
#pragma once
#include "glu.h"

#define GLEW_OK 0
#define GLEW_VERSION 1

typedef unsigned int GLhandleARB;
typedef char GLcharARB;

#define GLEW_ARB_vertex_buffer_object 1
#define GLEW_ARB_texture_non_power_of_two 1
#define GLEW_ARB_pixel_buffer_object 0
#define GLEW_EXT_framebuffer_object 0

GLenum glewInit();
GLboolean glewIsSupported(const char *names);
const GLubyte *glewGetErrorString(GLenum error);
const GLubyte *glewGetString(GLenum name);

GLint gluScaleImage(GLenum format, GLsizei w, GLsizei h, GLenum type, const void *from,
	GLsizei tow, GLsizei toh, GLenum totype, void *to);

#define glActiveTextureARB glActiveTexture
#define glClientActiveTextureARB glClientActiveTexture
#define glMultiTexCoord2fARB glMultiTexCoord2f
#define glMultiTexCoord2fvARB glMultiTexCoord2fv
#define glGenBuffersARB glGenBuffers
#define glDeleteBuffersARB glDeleteBuffers
#define glBindBufferARB glBindBuffer
#define glBufferDataARB glBufferData
#define glBufferSubDataARB glBufferSubData
#define glMapBufferARB glMapBuffer
#define glUnmapBufferARB glUnmapBuffer

#define GL_PIXEL_PACK_BUFFER_ARB 0x88EB
#define GL_COMPRESSED_RGB_FXT1_3DFX 0x86B0
#define GL_COMPRESSED_RGBA_FXT1_3DFX 0x86B1
#define GL_TEXTURE_MAX_ANISOTROPY_EXT 0x84FE
#define GL_TEXTURE_COMPARE_MODE_ARB 0x884C
#define GL_TEXTURE_COMPARE_FUNC_ARB 0x884D
#define GL_VERTEX_SHADER_ARB 0x8B31
#define GL_FRAGMENT_SHADER_ARB 0x8B30
#define GL_OBJECT_COMPILE_STATUS_ARB 0x8B81
#define GL_OBJECT_LINK_STATUS_ARB 0x8B82
#define GL_OBJECT_VALIDATE_STATUS_ARB 0x8B83
#define GL_OBJECT_INFO_LOG_LENGTH_ARB 0x8B84
#define GL_FRAMEBUFFER_EXT 0x8D40
#define GL_RENDERBUFFER_EXT 0x8D41
#define GL_FRAMEBUFFER_COMPLETE_EXT 0x8CD5
#define GL_COLOR_ATTACHMENT0_EXT 0x8CE0
#define GL_DEPTH_ATTACHMENT_EXT 0x8D00

static inline GLhandleARB glCreateShaderObjectARB(GLenum) { return 0; }
static inline GLhandleARB glCreateProgramObjectARB() { return 0; }
static inline GLint glGetUniformLocationARB(GLhandleARB, const GLcharARB *) { return -1; }
static inline void glGetObjectParameterivARB(GLhandleARB, GLenum, GLint *v) { *v = 0; }
static inline void glGetInfoLogARB(GLhandleARB, GLsizei, GLsizei *n, GLcharARB *) { if (n) *n = 0; }
static inline void glShaderSourceARB(GLhandleARB, GLsizei, const GLcharARB **, const GLint *) {}
static inline void glCompileShaderARB(GLhandleARB) {}
static inline void glAttachObjectARB(GLhandleARB, GLhandleARB) {}
static inline void glLinkProgramARB(GLhandleARB) {}
static inline void glValidateProgramARB(GLhandleARB) {}
static inline void glUseProgramObjectARB(GLhandleARB) {}
static inline void glDeleteObjectARB(GLhandleARB) {}
static inline void glBindAttribLocationARB(GLhandleARB, GLuint, const GLcharARB *) {}
static inline void glUniform1iARB(GLint, GLint) {}
static inline void glUniform1fARB(GLint, GLfloat) {}
static inline void glUniform2fvARB(GLint, GLsizei, const GLfloat *) {}
static inline void glUniform3fvARB(GLint, GLsizei, const GLfloat *) {}
static inline void glUniform4fvARB(GLint, GLsizei, const GLfloat *) {}
static inline void glUniformMatrix3fvARB(GLint, GLsizei, GLboolean, const GLfloat *) {}
static inline void glUniformMatrix4fvARB(GLint, GLsizei, GLboolean, const GLfloat *) {}

/* None: the game must not draw into textures */
static void (*const glGenFramebuffersEXT)(GLsizei, GLuint *) = 0;
static inline void glDeleteFramebuffersEXT(GLsizei, const GLuint *) {}
static inline void glBindFramebufferEXT(GLenum, GLuint) {}
static inline GLenum glCheckFramebufferStatusEXT(GLenum) { return 0; }
static inline void glFramebufferTexture2DEXT(GLenum, GLenum, GLenum, GLuint, GLint) {}
static inline void glFramebufferRenderbufferEXT(GLenum, GLenum, GLenum, GLuint) {}
static inline void glGenRenderbuffersEXT(GLsizei, GLuint *v) { *v = 0; }
static inline void glDeleteRenderbuffersEXT(GLsizei, const GLuint *) {}
static inline void glBindRenderbufferEXT(GLenum, GLuint) {}
static inline void glRenderbufferStorageEXT(GLenum, GLenum, GLsizei, GLsizei) {}
