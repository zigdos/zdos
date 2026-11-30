/* COMPOSIX [path]: COM2 as /dev/ttyS1 (or path: /dev/ttyUSB0) through
   termios, against com-tests.py:
   PING, its PONG back (VMIN 0, VTIME: a time limit), then VMIN 0 VTIME 0
   returning at once */
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

static int fd;

static int done(const char *why) {
    char b[96];
    int n = snprintf(b, sizeof b, "DONE posix %s%s\r\n", why ? "FAIL " : "PASS", why ? why : "");
    write(fd, b, (size_t)n);
    fputs(b, stdout);
    return why ? 1 : 0;
}

int main(int argc, char **argv) {
    const char *path = argc > 1 ? argv[1] : "/dev/ttyS1";
    fd = open(path, O_RDWR | O_NOCTTY);
    if (fd < 0) {
        perror(path);
        return 1;
    }
    if (!isatty(fd))
        return done("not a terminal");
    struct termios t;
    if (tcgetattr(fd, &t) != 0)
        return done("tcgetattr");
    cfmakeraw(&t);
    cfsetispeed(&t, B19200);
    cfsetospeed(&t, B19200);
    t.c_cc[VMIN] = 0;
    t.c_cc[VTIME] = 100; /* 10 s for the reply's first byte */
    if (tcsetattr(fd, TCSANOW, &t) != 0)
        return done("tcsetattr");
    struct termios back;
    if (tcgetattr(fd, &back) != 0 || cfgetospeed(&back) != B19200)
        return done("speed not kept");
    write(fd, "PING posix\r\n", 12);
    char buf[64];
    size_t n = 0;
    while (n < sizeof buf - 1) {
        ssize_t got = read(fd, buf + n, 1);
        if (got <= 0)
            break;
        if (buf[n++] == '\n')
            break;
    }
    buf[n] = 0;
    if (strncmp(buf, "PONG posix", 10) != 0)
        return done("no PONG");
    t.c_cc[VTIME] = 0;
    tcsetattr(fd, TCSANOW, &t);
    time_t t0 = time(NULL);
    if (read(fd, buf, sizeof buf) != 0 || time(NULL) - t0 > 1)
        return done("read waited");
    int m = 0;
    if (ioctl(fd, TIOCMGET, &m) != 0 || !(m & TIOCM_DTR))
        return done("DTR not on");
    return done(NULL);
}
