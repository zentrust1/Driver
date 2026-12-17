/* Tes render di balik layar lewat Mesa Panfrost (surfaceless + FBO). */
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>

#define LANGKAH(x) do { printf("-> %s\n", x); fflush(stdout); } while (0)
#define GAGAL(x) do { printf("GAGAL: %s (egl 0x%x)\n", x, E.GetError ? E.GetError() : 0); return 1; } while (0)

static struct {
   EGLint (*GetError)(void);
} E;

int main(void)
{
   void *h = dlopen("libEGL_mesa.so", RTLD_NOW | RTLD_GLOBAL);
   if (!h) { printf("GAGAL dlopen: %s\n", dlerror()); return 1; }
   __eglMustCastToProperFunctionPointerType (*gpa)(const char *) =
      (void *)dlsym(h, "eglGetProcAddress");
   if (!gpa) { printf("GAGAL: eglGetProcAddress tidak ada\n"); return 1; }
#define F(ret, name, args) ret (*name) args = (ret (*) args)gpa(#name); \
   if (!name) { printf("GAGAL: %s tidak ada\n", #name); return 1; }
   F(EGLint, eglGetError, (void))
   E.GetError = eglGetError;
   F(EGLDisplay, eglGetPlatformDisplayEXT, (EGLenum, void *, const EGLint *))
   F(EGLBoolean, eglInitialize, (EGLDisplay, EGLint *, EGLint *))
   F(EGLBoolean, eglBindAPI, (EGLenum))
   F(EGLBoolean, eglChooseConfig, (EGLDisplay, const EGLint *, EGLConfig *, EGLint, EGLint *))
   F(EGLContext, eglCreateContext, (EGLDisplay, EGLConfig, EGLContext, const EGLint *))
   F(EGLBoolean, eglMakeCurrent, (EGLDisplay, EGLSurface, EGLSurface, EGLContext))

   LANGKAH("eglInitialize");
   EGLDisplay d = eglGetPlatformDisplayEXT(EGL_PLATFORM_SURFACELESS_MESA, NULL, NULL);
   if (d == EGL_NO_DISPLAY || !eglInitialize(d, NULL, NULL)) GAGAL("display");
   eglBindAPI(EGL_OPENGL_ES_API);
   const EGLint ca[] = { EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT, EGL_SURFACE_TYPE, 0, EGL_NONE };
   EGLConfig c; EGLint n = 0;
   if (!eglChooseConfig(d, ca, &c, 1, &n) || !n) GAGAL("config");
   const EGLint xa[] = { EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE };
   EGLContext x = eglCreateContext(d, c, EGL_NO_CONTEXT, xa);
   if (x == EGL_NO_CONTEXT) GAGAL("context");
   if (!eglMakeCurrent(d, EGL_NO_SURFACE, EGL_NO_SURFACE, x)) GAGAL("makeCurrent");

   F(const GLubyte *, glGetString, (GLenum))
   F(void, glGenTextures, (GLsizei, GLuint *))
   F(void, glBindTexture, (GLenum, GLuint))
   F(void, glTexImage2D, (GLenum, GLint, GLint, GLsizei, GLsizei, GLint, GLenum, GLenum, const void *))
   F(void, glGenFramebuffers, (GLsizei, GLuint *))
   F(void, glBindFramebuffer, (GLenum, GLuint))
   F(void, glFramebufferTexture2D, (GLenum, GLenum, GLenum, GLuint, GLint))
   F(GLenum, glCheckFramebufferStatus, (GLenum))
   F(void, glViewport, (GLint, GLint, GLsizei, GLsizei))
   F(void, glClearColor, (GLfloat, GLfloat, GLfloat, GLfloat))
   F(void, glClear, (GLbitfield))
   F(void, glFinish, (void))
   F(void, glReadPixels, (GLint, GLint, GLsizei, GLsizei, GLenum, GLenum, void *))
   F(GLuint, glCreateShader, (GLenum))
   F(void, glShaderSource, (GLuint, GLsizei, const GLchar *const *, const GLint *))
   F(void, glCompileShader, (GLuint))
   F(GLuint, glCreateProgram, (void))
   F(void, glAttachShader, (GLuint, GLuint))
   F(void, glBindAttribLocation, (GLuint, GLuint, const GLchar *))
   F(void, glLinkProgram, (GLuint))
   F(void, glGetProgramiv, (GLuint, GLenum, GLint *))
   F(void, glUseProgram, (GLuint))
   F(void, glVertexAttribPointer, (GLuint, GLint, GLenum, GLboolean, GLsizei, const void *))
   F(void, glEnableVertexAttribArray, (GLuint))
   F(void, glDrawArrays, (GLenum, GLint, GLsizei))

   printf("RENDERER: %s\nVERSION: %s\n", glGetString(GL_RENDERER), glGetString(GL_VERSION));

   GLuint t, f;
   glGenTextures(1, &t); glBindTexture(GL_TEXTURE_2D, t);
   glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 64, 64, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
   glGenFramebuffers(1, &f); glBindFramebuffer(GL_FRAMEBUFFER, f);
   glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, t, 0);
   if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) GAGAL("fbo");
   glViewport(0, 0, 64, 64);

   unsigned char p[4];
   LANGKAH("clear merah");
   glClearColor(1, 0, 0, 1); glClear(GL_COLOR_BUFFER_BIT); glFinish();
   glReadPixels(32, 32, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, p);
   printf("piksel clear: %d %d %d %d\n", p[0], p[1], p[2], p[3]);
   int ok_clear = p[0] == 255 && p[1] == 0;

   LANGKAH("gambar segitiga hijau");
   const char *vs = "attribute vec2 a; void main(){ gl_Position = vec4(a,0.0,1.0); }";
   const char *fs = "precision mediump float; void main(){ gl_FragColor = vec4(0.0,1.0,0.0,1.0); }";
   GLuint v = glCreateShader(GL_VERTEX_SHADER), g = glCreateShader(GL_FRAGMENT_SHADER);
   glShaderSource(v, 1, &vs, NULL); glCompileShader(v);
   glShaderSource(g, 1, &fs, NULL); glCompileShader(g);
   GLuint pr = glCreateProgram();
   glAttachShader(pr, v); glAttachShader(pr, g);
   glBindAttribLocation(pr, 0, "a"); glLinkProgram(pr);
   GLint ok = 0; glGetProgramiv(pr, GL_LINK_STATUS, &ok);
   if (!ok) GAGAL("link shader");
   glUseProgram(pr);
   static const float tri[] = { -0.8f, -0.8f, 0.8f, -0.8f, 0.0f, 0.8f };
   glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, tri);
   glEnableVertexAttribArray(0);
   glDrawArrays(GL_TRIANGLES, 0, 3); glFinish();
   glReadPixels(32, 32, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, p);
   printf("piksel tengah: %d %d %d %d\n", p[0], p[1], p[2], p[3]);
   int ok_tri = p[1] == 255 && p[0] == 0;
   glReadPixels(1, 62, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, p);
   printf("piksel pojok: %d %d %d %d\n", p[0], p[1], p[2], p[3]);
   ok_tri = ok_tri && p[0] == 255 && p[1] == 0;

   printf("HASIL: clear=%s segitiga=%s\n", ok_clear ? "LOLOS" : "GAGAL", ok_tri ? "LOLOS" : "GAGAL");
   return !(ok_clear && ok_tri);
}
