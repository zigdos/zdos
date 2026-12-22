# Git Makefile settings; build.sh adds CC, AR, and version.o.
# Paths as on Cygwin (compat/win32/path-utils.h): C:\DOCS, /C:/DOCS.
X = .app
# RUNTIME_PREFIX: paths from the git.app folder without APPS (the
# drive root): git.app in \APPS, the rest in \PROGRAMS\Git
RUNTIME_PREFIX = YesPlease
prefix = /
bindir = $(prefix)/APPS
gitexecdir = PROGRAMS/Git/libexec/git-core
template_dir = PROGRAMS/Git/share/git-core/templates
sysconfdir = PROGRAMS/Git/etc
sharedir = $(prefix)/PROGRAMS/Git/share
COMPAT_OBJS += compat/win32/path-utils.o

NO_GETTEXT = YesPlease
NO_TCLTK = YesPlease
NO_PERL = YesPlease
NO_PYTHON = YesPlease
NO_EXPAT = YesPlease
NO_OPENSSL = YesPlease
NO_ICONV = YesPlease
NO_MMAP = YesPlease
NO_UNIX_SOCKETS = YesPlease
NO_IPV6 = YesPlease
NO_INSTALL_HARDLINKS = YesPlease
SKIP_DASHED_BUILT_INS = YesPlease
HAVE_DEV_TTY = YesPlease
# ZDOS console programs (in PATH):
DEFAULT_EDITOR = KILO
DEFAULT_PAGER = MORE
HAVE_CLOCK_GETTIME = YesPlease
HAVE_CLOCK_MONOTONIC = YesPlease
CSPRNG_METHOD = arc4random
# FAT has no hard links; stat after a write may lag (as on Cygwin):
OBJECT_CREATION_USES_RENAMES = UnfortunatelyNeedsTo
UNRELIABLE_FSTAT = UnfortunatelyYes

# HTTPS: curl on Mbed TLS (ports/libs/curl)
CURL_LDFLAGS = -lcurl -lmbedtls -lmbedx509 -lmbedcrypto -lz
PTHREAD_LIBS =
