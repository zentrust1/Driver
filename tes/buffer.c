/* Tes: render Panfrost ke AHardwareBuffer buatan gralloc ROM (platform Android). */
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>
#include <GLES2/gl2ext.h>
#include <android/hardware_buffer.h>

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
   F(EGLDisplay, eglGetDisplay, (EGLNativeDisplayType))
   F(EGLBoolean, eglInitialize, (EGLDisplay, EGLint *, EGLint *))
   F(EGLBoolean, eglBindAPI, (EGLenum))
   F(EGLBoolean, eglChooseConfig, (EGLDisplay, const EGLint *, EGLConfig *, EGLint, EGLint *))
   F(EGLContext, eglCreateContext, (EGLDisplay, EGLConfig, EGLContext, const EGLint *))
   F(EGLBoolean, eglMakeCurrent, (EGLDisplay, EGLSurface, EGLSurface, EGLContext))

   LANGKAH("eglInitialize (platform Android)");
   EGLDisplay d = eglGetDisplay(EGL_DEFAULT_DISPLAY);
   if (d == EGL_NO_DISPLAY || !eglInitialize(d, NULL, NULL)) GAGAL("display");
   eglBindAPI(EGL_OPENGL_ES_API);
   const EGLint ca[] = { EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT, EGL_NONE };
   EGLConfig c; EGLint n = 0;
   if (!eglChooseConfig(d, ca, &c, 1, &n) || !n) GAGAL("config");
   const EGLint xa[] = { EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE };
   EGLContext x = eglCreateContext(d, c, EGL_NO_CONTEXT, xa);
   if (x == EGL_NO_CONTEXT) GAGAL("context");
   if (!eglMakeCurrent(d, EGL_NO_SURFACE, EGL_NO_SURFACE, x)) GAGAL("makeCurrent");

   /* Mesa tidak punya fungsi ini; di Android ia ada di libEGL.so sistem */
   void *sistem = dlopen("libEGL.so", RTLD_NOW | RTLD_LOCAL);
   EGLClientBuffer (*eglGetNativeClientBufferANDROID)(const struct AHardwareBuffer *) =
      sistem ? (EGLClientBuffer (*)(const struct AHardwareBuffer *))dlsym(sistem, "eglGetNativeClientBufferANDROID") : NULL;
   if (!eglGetNativeClientBufferANDROID) { printf("GAGAL: libEGL sistem: %s\n", dlerror()); return 1; }
   F(EGLImageKHR, eglCreateImageKHR, (EGLDisplay, EGLContext, EGLenum, EGLClientBuffer, const EGLint *))
   F(void, glEGLImageTargetTexture2DOES, (GLenum, GLeglImageOES))
   F(const GLubyte *, glGetString, (GLenum))
   F(GLenum, glGetError, (void))
   F(void, glGenTextures, (GLsizei, GLuint *))
   F(void, glBindTexture, (GLenum, GLuint))
   F(void, glGenFramebuffers, (GLsizei, GLuint *))
   F(void, glBindFramebuffer, (GLenum, GLuint))
   F(void, glFramebufferTexture2D, (GLenum, GLenum, GLenum, GLuint, GLint))
   F(GLenum, glCheckFramebufferStatus, (GLenum))
   F(void, glViewport, (GLint, GLint, GLsizei, GLsizei))
   F(void, glClearColor, (GLfloat, GLfloat, GLfloat, GLfloat))
   F(void, glClear, (GLbitfield))
   F(void, glEnable, (GLenum))
   F(void, glDisable, (GLenum))
   F(void, glScissor, (GLint, GLint, GLsizei, GLsizei))
   F(void, glFinish, (void))
   F(void, glReadPixels, (GLint, GLint, GLsizei, GLsizei, GLenum, GLenum, void *))
   printf("RENDERER: %s\n", glGetString(GL_RENDERER));

   const struct { const char *nama; uint64_t usage; } kasus[] = {
      { "baca-CPU-sering", AHARDWAREBUFFER_USAGE_GPU_COLOR_OUTPUT | AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE |
                           AHARDWAREBUFFER_USAGE_CPU_READ_OFTEN },
      { "mirip-tampilan", AHARDWAREBUFFER_USAGE_GPU_COLOR_OUTPUT | AHARDWAREBUFFER_USAGE_GPU_SAMPLED_IMAGE |
                          AHARDWAREBUFFER_USAGE_COMPOSER_OVERLAY | AHARDWAREBUFFER_USAGE_CPU_READ_RARELY },
   };
   int gagal = 0;
   for (int i = 0; i < 2; i++) {
      LANGKAH(kasus[i].nama);
      AHardwareBuffer_Desc ds = { .width = 720, .height = 256, .layers = 1,
         .format = AHARDWAREBUFFER_FORMAT_R8G8B8A8_UNORM, .usage = kasus[i].usage };
      AHardwareBuffer *b = NULL;
      if (AHardwareBuffer_allocate(&ds, &b)) { printf("GAGAL: alokasi gralloc\n"); gagal++; continue; }
      AHardwareBuffer_describe(b, &ds);
      EGLImageKHR im = eglCreateImageKHR(d, EGL_NO_CONTEXT, EGL_NATIVE_BUFFER_ANDROID,
                                         eglGetNativeClientBufferANDROID(b), NULL);
      if (im == EGL_NO_IMAGE_KHR) { printf("GAGAL: impor EGLImage (egl 0x%x)\n", eglGetError()); gagal++; continue; }
      GLuint t, f;
      glGenTextures(1, &t); glBindTexture(GL_TEXTURE_2D, t);
      glEGLImageTargetTexture2DOES(GL_TEXTURE_2D, (GLeglImageOES)im);
      glGenFramebuffers(1, &f); glBindFramebuffer(GL_FRAMEBUFFER, f);
      glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, t, 0);
      if (glCheckFramebufferStatus(GL_FRAMEBUFFER) != GL_FRAMEBUFFER_COMPLETE) {
         printf("GAGAL: fbo (gl 0x%x)\n", glGetError()); gagal++; continue; }
      glViewport(0, 0, 720, 256);
      glDisable(GL_SCISSOR_TEST); /* jangan terbawa dari kasus sebelumnya */
      glClearColor(1, 0, 0, 1); glClear(GL_COLOR_BUFFER_BIT);
      glEnable(GL_SCISSOR_TEST); glScissor(100, 50, 300, 100);
      glClearColor(0, 1, 0, 1); glClear(GL_COLOR_BUFFER_BIT);
      glFinish();
      unsigned char g1[4];
      glReadPixels(5, 5, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, g1);
      printf("dibaca GPU  latar : %d %d %d %d\n", g1[0], g1[1], g1[2], g1[3]);
      unsigned char *p = NULL;
      if (AHardwareBuffer_lock(b, AHARDWAREBUFFER_USAGE_CPU_READ_RARELY, -1, NULL, (void **)&p)) {
         printf("GAGAL: lock CPU\n"); gagal++; continue; }
      const unsigned char *a1 = p + ((long)5 * ds.stride + 5) * 4;
      const unsigned char *a2 = p + ((long)100 * ds.stride + 200) * 4;
      printf("dibaca CPU  latar : %d %d %d %d\n", a1[0], a1[1], a1[2], a1[3]);
      printf("dibaca CPU  kotak : %d %d %d %d\n", a2[0], a2[1], a2[2], a2[3]);
      long salah = 0;
      for (int y = 0; y < 256; y++)
         for (int xx = 0; xx < 720; xx++) {
            const unsigned char *q = p + ((long)y * ds.stride + xx) * 4;
            int hijau = xx >= 100 && xx < 400 && y >= 50 && y < 150;
            if (q[0] != (hijau ? 0 : 255) || q[1] != (hijau ? 255 : 0)) salah++;
         }
      AHardwareBuffer_unlock(b, NULL);
      printf("HASIL %s: stride=%u piksel salah=%ld dari %d -> %s\n", kasus[i].nama, ds.stride,
             salah, 720 * 256, salah ? "GAGAL" : "LOLOS");
      gagal += salah != 0;
   }
   return gagal;
}
