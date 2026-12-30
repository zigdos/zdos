/* OpenAL Soft's config.h, config_backends.h, config_simd.h, and
 * version.h for ZDOS */
#define FORCE_ALIGN
#define HAVE_CXXMODULES 0
#define HAVE_DYNLOAD 0
#define HAVE_RTKIT 0
#define ALSOFT_UWP 0
#define ALSOFT_EAX 0

#define HAVE_ALSA 0
#define HAVE_OSS 0
#define HAVE_PIPEWIRE 0
#define HAVE_SOLARIS 0
#define HAVE_SNDIO 0
#define HAVE_WASAPI 0
#define HAVE_DSOUND 0
#define HAVE_WINMM 0
#define HAVE_PORTAUDIO 0
#define HAVE_PULSEAUDIO 0
#define HAVE_JACK 0
#define HAVE_COREAUDIO 0
#define HAVE_OPENSL 0
#define HAVE_OBOE 0
#define HAVE_WAVE 0
#define HAVE_SDL3 0
#define HAVE_SDL2 1

#if defined(__i386__) || defined(__x86_64__)
#define HAVE_CPUID_H
#define HAVE_GCC_GET_CPUID
#define HAVE_SSE 1
#define HAVE_SSE2 1
#define HAVE_SSE3 1
#define HAVE_SSE4_1 1
#else
#define HAVE_SSE 0
#define HAVE_SSE2 0
#define HAVE_SSE3 0
#define HAVE_SSE4_1 0
#endif
#if defined(__x86_64__)
#define HAVE_SSE_INTRINSICS 1
#else
#define HAVE_SSE_INTRINSICS 0
#endif
#if defined(__aarch64__)
#define HAVE_NEON 1
#else
#define HAVE_NEON 0
#endif

#define ALSOFT_GIT_BRANCH "release"
#define ALSOFT_GIT_COMMIT_HASH "zdos"
