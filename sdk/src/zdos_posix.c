/* POSIX processes, threads, signals, polling and terminals on ZDOS's tasks.
 * A process is a task (its ID the task's number); outside the metal
 * editions starting one fails with ENOSYS (exec works everywhere).
 *
 *   processes   posix_spawn(p), waitpid / wait, exec*, vfork (no fork),
 *               kill, alarm, pause, sysconf
 *   signals     sigaction, sigprocmask and the sigset functions, sigsuspend
 *               (the handlers themselves are in zdos_libc.c)
 *   threads     pthread_*: threads, mutexes (priority inheritance),
 *               conditions, read-write locks, barriers, keys, once;
 *               semaphores (sem_*), sched_*
 *   polling     poll, select
 *   terminals   termios (raw keyboard input), ioctl TIOCGWINSZ
 */

#include "zdos.h"
#include "zdos_errno.h"
#include "zdos_internal.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <pthread.h>
#include <sched.h>
#include <semaphore.h>
#include <setjmp.h>
#include <signal.h>
#include <spawn.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/ioctl.h>
#include <sys/resource.h>
#include <sys/select.h>
#include <sys/sysinfo.h>
#include <sys/time.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <sys/uio.h>
#include <unistd.h>

static int fail(int e) {
    errno = e;
    return -1;
}

static int fail_last(void) {
    errno = zdos_errno_from_last_error();
    return -1;
}

/* STARTING PROGRAMS */

// The command line for argv[1..]: words with a space, a tab or a quote (or
// empty) in double quotes, a quote inside as \" (zdos_crt0.c splits it back)
static char *join_args(char *const argv[], size_t *len_out) {
    size_t cap = 1;
    for (size_t i = 1; argv != NULL && argv[0] != NULL && argv[i] != NULL; i++) {
        cap += strlen(argv[i]) * 2 + 3;
    }
    char *s = malloc(cap);
    if (s == NULL) {
        return NULL;
    }
    size_t n = 0;
    for (size_t i = 1; argv != NULL && argv[0] != NULL && argv[i] != NULL; i++) {
        const char *a = argv[i];
        if (n > 0) {
            s[n++] = ' ';
        }
        bool quote = a[0] == '\0' || strpbrk(a, " \t\"") != NULL;
        if (quote) {
            s[n++] = '"';
        }
        /* backslashes before a quote doubled, the quote escaped; those
           before the closing quote doubled too (Windows' rule): */
        size_t slashes = 0;
        for (; *a; a++) {
            if (*a == '\\') {
                slashes++;
            } else if (*a == '"') {
                for (; slashes > 0; slashes--) {
                    s[n++] = '\\';
                }
                s[n++] = '\\';
            } else {
                slashes = 0;
            }
            s[n++] = *a;
        }
        if (quote) {
            for (; slashes > 0; slashes--) {
                s[n++] = '\\';
            }
            s[n++] = '"';
        }
    }
    s[n] = '\0';
    *len_out = n;
    return s;
}

// Whether name is a bare name, looked for in PATH
static bool bare_name(const char *name) {
    return strpbrk(name, "\\/:") == NULL;
}

// try(path) for name, then for each folder of PATH (;-separated) with name
// if name is bare and search is set: the first result other than NOT_FOUND
static int with_path(const char *name, bool search, int (*try)(const char *path, void *ctx), void *ctx) {
    int r = try(name, ctx);
    if (r != -2 || !search || !bare_name(name)) {
        return r;
    }
    const char *path = getenv("PATH");
    char buf[PATH_MAX];
    while (path != NULL && *path) {
        const char *end = strchr(path, ';');
        size_t len = end ? (size_t)(end - path) : strlen(path);
        if (len > 0 && len + strlen(name) + 2 < sizeof(buf)) {
            memcpy(buf, path, len);
            size_t n = len;
            if (buf[n - 1] != '\\' && buf[n - 1] != '/') {
                buf[n++] = '\\';
            }
            strcpy(buf + n, name);
            r = try(buf, ctx);
            if (r != -2) {
                return r;
            }
        }
        path = end ? end + 1 : NULL;
    }
    return -2;
}

struct start_ctx {
    const char *args;
    size_t args_len;
    zdos_spawn_options options;
    const char *env; /* a block for tasks->spawn_env; NULL: the global variables */
    size_t env_len;
};

// 1: tasks->spawn_env works, -1: this ZDOS lacks it, 0: not tried yet
static int spawn_env_state;

bool zdos_spawn_env_works(void) {
    if (spawn_env_state == 0 && zdos != NULL) {
        // An empty path: INVALID_ARGUMENT or NOT_FOUND where it exists
        zdos->tasks->spawn_env("", 0, "", 0, NULL, "", 0);
        spawn_env_state = zdos->programs->last_error() == ZDOS_ERROR_NOT_SUPPORTED ? -1 : 1;
    }
    return spawn_env_state > 0;
}

// envp's "NAME=value" entries, each ended by a 0 byte,
// for spawn_env (malloc'ed); NULL with errno
static char *env_block(char *const envp[], size_t *len) {
    size_t n = 0;
    for (char *const *e = envp; *e != NULL; e++) {
        n += strlen(*e) + 1;
    }
    char *b = malloc(n + 1);
    if (b == NULL) {
        errno = ENOMEM;
        return NULL;
    }
    size_t at = 0;
    for (char *const *e = envp; *e != NULL; e++) {
        size_t k = strlen(*e) + 1;
        memcpy(b + at, *e, k);
        at += k;
    }
    *len = at;
    return b;
}

// -2: not found (look further), -1: failed (errno), else the task's id
static int try_spawn(const char *path, void *p) {
    struct start_ctx *c = p;
    int32_t id = c->env != NULL ? zdos->tasks->spawn_env(path, strlen(path), c->args, c->args_len, &c->options, c->env, c->env_len)
                                : zdos->tasks->spawn_ex(path, strlen(path), c->args, c->args_len, &c->options);
    if (id >= 0) {
        return id;
    }
    uint32_t code = zdos->programs->last_error();
    if (code == ZDOS_ERROR_NOT_FOUND || code == ZDOS_ERROR_PATH_NOT_FOUND) {
        return -2;
    }
    errno = zdos_errno_from_code(code);
    return -1;
}

// The program as a new task with these standard streams and envp's
// variables (NULL, or a ZDOS without spawn_env: the global ones): its
// process ID
/* SCRIPTS
   A #! file runs with its interpreter: argv becomes the interpreter,
   its one argument if any, the script, then argv[1...].
   /bin/sh, bash, and dash are ash; /usr/bin/env NAME is NAME; PATH
   finds the interpreter. NULL: not a script (or no memory); else the
   new argv, its strings in one allocation. */
static char **script_argv(const char *path, char *const argv[]) {
    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        return NULL;
    }
    char line[160];
    ssize_t n = read(fd, line, sizeof(line) - 1);
    close(fd);
    if (n < 3 || line[0] != '#' || line[1] != '!') {
        return NULL;
    }
    line[n] = '\0';
    line[strcspn(line, "\r\n")] = '\0';
    char *words[2];
    int count = 0;
    char *rest = NULL;
    for (char *w = strtok_r(line + 2, " \t", &rest); w != NULL && count < 2; w = strtok_r(NULL, " \t", &rest)) {
        words[count++] = w;
    }
    if (count == 0) {
        return NULL;
    }
    // interpreter name only (PATH finds it), or env's argument:
    const char *names[2];
    int k = 0;
    const char *base = strrchr(words[0], '/');
    base = base != NULL ? base + 1 : words[0];
    if (strcmp(base, "env") == 0 && count == 2) {
        names[k++] = words[1];
    } else {
        names[k++] = base;
        if (count == 2) {
            names[k++] = words[1];
        }
    }
    if (strcmp(names[0], "sh") == 0 || strcmp(names[0], "bash") == 0 || strcmp(names[0], "dash") == 0) {
        names[0] = "ash";
    }
    int argc = 0;
    while (argv[argc] != NULL) {
        argc++;
    }
    size_t text = strlen(path) + 1;
    for (int i = 0; i < k; i++) {
        text += strlen(names[i]) + 1;
    }
    char **out = malloc((size_t)(k + argc + 2) * sizeof(char *) + text);
    if (out == NULL) {
        return NULL;
    }
    char *at = (char *)(out + k + argc + 2);
    int j = 0;
    for (int i = 0; i < k; i++) {
        out[j++] = strcpy(at, names[i]);
        at += strlen(at) + 1;
    }
    out[j++] = strcpy(at, path);
    for (int i = 1; i < argc; i++) {
        out[j++] = argv[i];
    }
    out[j] = NULL;
    return out;
}

static pid_t start_task(const char *path, char *const argv[], const int32_t std[3], char *const envp[], bool search) {
    if (zdos == NULL) {
        return fail(ENOSYS);
    }
    // a script path starts its interpreter:
    char **script = bare_name(path) ? NULL : script_argv(path, argv);
    if (script != NULL) {
        pid_t p = start_task(script[0], script, std, envp, true);
        free(script);
        return p;
    }
    struct start_ctx c = {.options = {sizeof(zdos_spawn_options), -1, std[0], std[1], std[2], -1}};
    char *block = NULL;
    if (envp != NULL && zdos_spawn_env_works()) {
        block = env_block(envp, &c.env_len);
        if (block == NULL) {
            return -1;
        }
        c.env = block;
    }
    char *args = join_args(argv, &c.args_len);
    if (args == NULL) {
        free(block);
        return fail(ENOMEM);
    }
    c.args = args;
    int r = with_path(path, search, try_spawn, &c);
    free(args);
    free(block);
    if (r == -2) {
        return fail(ENOENT);
    }
    return r < 0 ? -1 : (pid_t)r;
}

/* posix_spawn */

enum { ACT_CLOSE, ACT_DUP2, ACT_OPEN };

struct zdos_spawn_action {
    int kind;
    int fd;
    int new_fd;
    int flags;
    char *path;
};

int posix_spawn_file_actions_init(posix_spawn_file_actions_t *fa) {
    fa->count = 0;
    fa->actions = NULL;
    return 0;
}

int posix_spawn_file_actions_destroy(posix_spawn_file_actions_t *fa) {
    for (int i = 0; i < fa->count; i++) {
        free(fa->actions[i].path);
    }
    free(fa->actions);
    fa->actions = NULL;
    fa->count = 0;
    return 0;
}

static int add_action(posix_spawn_file_actions_t *fa, struct zdos_spawn_action a) {
    struct zdos_spawn_action *n = realloc(fa->actions, sizeof(*n) * (size_t)(fa->count + 1));
    if (n == NULL) {
        return ENOMEM;
    }
    fa->actions = n;
    fa->actions[fa->count++] = a;
    return 0;
}

int posix_spawn_file_actions_addclose(posix_spawn_file_actions_t *fa, int fd) {
    return add_action(fa, (struct zdos_spawn_action){ACT_CLOSE, fd, 0, 0, NULL});
}

int posix_spawn_file_actions_adddup2(posix_spawn_file_actions_t *fa, int fd, int new_fd) {
    return add_action(fa, (struct zdos_spawn_action){ACT_DUP2, fd, new_fd, 0, NULL});
}

int posix_spawn_file_actions_addopen(posix_spawn_file_actions_t *fa, int fd, const char *path, int flags, mode_t mode) {
    (void)mode;
    char *copy = strdup(path);
    if (copy == NULL) {
        return ENOMEM;
    }
    int r = add_action(fa, (struct zdos_spawn_action){ACT_OPEN, fd, 0, flags, copy});
    if (r != 0) {
        free(copy);
    }
    return r;
}

int posix_spawnattr_init(posix_spawnattr_t *a) {
    memset(a, 0, sizeof(*a));
    a->priority = -1;
    a->policy = -1;
    return 0;
}

int posix_spawnattr_destroy(posix_spawnattr_t *a) {
    (void)a;
    return 0;
}

int posix_spawnattr_setflags(posix_spawnattr_t *a, short flags) {
    a->flags = flags;
    return 0;
}

int posix_spawnattr_getflags(const posix_spawnattr_t *a, short *flags) {
    *flags = a->flags;
    return 0;
}

int posix_spawnattr_setsigmask(posix_spawnattr_t *a, const sigset_t *mask) {
    a->sigmask = *mask;
    return 0;
}

int posix_spawnattr_getsigmask(const posix_spawnattr_t *a, sigset_t *mask) {
    *mask = a->sigmask;
    return 0;
}

int posix_spawnattr_setsigdefault(posix_spawnattr_t *a, const sigset_t *set) {
    a->sigdefault = *set;
    return 0;
}

int posix_spawnattr_getsigdefault(const posix_spawnattr_t *a, sigset_t *set) {
    *set = a->sigdefault;
    return 0;
}

int posix_spawnattr_setschedparam(posix_spawnattr_t *a, const struct sched_param *p) {
    a->priority = p->sched_priority;
    return 0;
}

int posix_spawnattr_getschedparam(const posix_spawnattr_t *a, struct sched_param *p) {
    p->sched_priority = a->priority < 0 ? 16 : a->priority;
    return 0;
}

int posix_spawnattr_setpgroup(posix_spawnattr_t *a, pid_t group) {
    (void)a;
    (void)group;
    return 0; /* no process groups: accepted */
}

int posix_spawnattr_setschedpolicy(posix_spawnattr_t *a, int policy) {
    if (policy != SCHED_OTHER && policy != SCHED_FIFO && policy != SCHED_RR) {
        return EINVAL;
    }
    a->policy = policy;
    return 0;
}

int posix_spawnattr_getschedpolicy(const posix_spawnattr_t *a, int *policy) {
    *policy = a->policy < 0 ? SCHED_RR : a->policy;
    return 0;
}

static int spawn_common(pid_t *pid, const char *path, const posix_spawn_file_actions_t *fa,
                        const posix_spawnattr_t *attr, char *const argv[], char *const envp[], bool search) {
    if (zdos == NULL) {
        return ENOSYS;
    }
    // The child's standard streams after the actions; files opened for it
    // are closed here once it has them
    int32_t std[3] = {ZDOS_SAME_STREAM, ZDOS_CALLER_OUTPUT, ZDOS_CALLER_ERROR};
    int opened[16];
    int n_opened = 0;
    int err = 0;
    for (int i = 0; fa != NULL && i < fa->count && err == 0; i++) {
        const struct zdos_spawn_action *a = &fa->actions[i];
        if (a->kind == ACT_CLOSE) {
            if (a->fd >= 0 && a->fd < 3) {
                std[a->fd] = ZDOS_NUL_STREAM;
            }
        } else if (a->kind == ACT_DUP2) {
            int32_t h = a->fd >= 0 && a->fd < 3 ? std[a->fd] : zdos_fd_spawn_handle(a->fd);
            if (h == -100) {
                err = EBADF;
            } else if (a->new_fd >= 0 && a->new_fd < 3) {
                std[a->new_fd] = h;
            }
        } else {
            int fd = open(a->path, a->flags, 0666);
            if (fd < 0) {
                err = errno;
            } else if (n_opened == 16) {
                close(fd);
                err = EMFILE;
            } else {
                opened[n_opened++] = fd;
                if (a->fd >= 0 && a->fd < 3) {
                    std[a->fd] = zdos_fd_spawn_handle(fd);
                }
            }
        }
    }
    pid_t p = -1;
    if (err == 0) {
        p = start_task(path, argv, std, envp, search);
        if (p < 0) {
            err = errno;
        }
    }
    for (int i = 0; i < n_opened; i++) {
        close(opened[i]);
    }
    if (err != 0) {
        return err;
    }
    if (attr != NULL && attr->priority >= 0) {
        zdos->tasks->set_priority((uint32_t)p, (uint32_t)attr->priority);
    }
    // SCHED_OTHER is ZDOS's round robin:
    if (attr != NULL && attr->policy >= 0) {
        zdos->tasks->set_policy((uint32_t)p, attr->policy == SCHED_FIFO ? SCHED_FIFO : SCHED_RR);
    }
    if (pid != NULL) {
        *pid = p;
    }
    return 0;
}

// envp NULL: the global variables, as before spawn_env (POSIX leaves it open)
int posix_spawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *fa,
                const posix_spawnattr_t *attr, char *const argv[], char *const envp[]) {
    return spawn_common(pid, path, fa, attr, argv, envp, false);
}

int posix_spawnp(pid_t *pid, const char *file, const posix_spawn_file_actions_t *fa,
                 const posix_spawnattr_t *attr, char *const argv[], char *const envp[]) {
    return spawn_common(pid, file, fa, attr, argv, envp, true);
}

/* VFORK
   The child part runs on the parent's stack until exec or _exit; then the
   parent goes on from vfork's setjmp with the child's process ID. A child
   that _exits before exec gets a made-up ID whose status waitpid gives. */

static jmp_buf vfork_jmp;
static zdos_vfork_fds vfork_fds;
static pid_t vfork_pid;

#define MAX_FAKE 8
static struct {
    pid_t pid;
    int status;
} fake_children[MAX_FAKE];
static pid_t next_fake = 0x40000000;

jmp_buf *zdos_vfork_jmp(void) {
    return &vfork_jmp;
}

pid_t zdos_vfork_return(int jumped) {
    if (!jumped) {
        if (zdos_vfork_child != NULL) {
            return fail(EAGAIN); /* a vfork inside a vfork child */
        }
        memset(&vfork_fds, 0, sizeof(vfork_fds));
        vfork_fds.std[0] = ZDOS_SAME_STREAM;
        vfork_fds.std[1] = ZDOS_CALLER_OUTPUT;
        vfork_fds.std[2] = ZDOS_CALLER_ERROR;
        zdos_vfork_child = &vfork_fds;
        return 0;
    }
    zdos_vfork_child = NULL;
    for (int fd = 3; fd < ZDOS_MAX_FILES; fd++) {
        if (vfork_fds.opened[fd]) {
            close(fd); /* the child's own: the program it started has them */
        }
    }
    return vfork_pid;
}

static void vfork_finish(pid_t pid) __attribute__((noreturn));
static void vfork_finish(pid_t pid) {
    vfork_pid = pid;
    longjmp(vfork_jmp, 1);
}

static void vfork_exited(int status) __attribute__((noreturn));
static void vfork_exited(int status) {
    pid_t pid = next_fake++;
    for (int i = 0; i < MAX_FAKE; i++) {
        if (fake_children[i].pid == 0) {
            fake_children[i].pid = pid;
            fake_children[i].status = (status & 0xff) << 8;
            break;
        }
    }
    vfork_finish(pid);
}

// fork() itself is vfork (a macro in unistd.h); only a call through a
// pointer gets here
pid_t(fork)(void) {
    return fail(ENOSYS); /* one address space for all programs: see vfork */
}

// The same for vfork: configure's check for it links against this
pid_t(vfork)(void) {
    return fail(ENOSYS);
}

/* EXEC */

struct exec_ctx {
    const char *args;
    size_t args_len;
};

static int try_exec(const char *path, void *p) {
    struct exec_ctx *c = p;
    int32_t code = zdos->programs->exec(path, strlen(path), c->args, c->args_len);
    if (code >= 0) {
        _exit(code); /* the program ran in place of this one */
    }
    uint32_t e = zdos->programs->last_error();
    if (e == ZDOS_ERROR_NOT_FOUND || e == ZDOS_ERROR_PATH_NOT_FOUND) {
        return -2;
    }
    errno = zdos_errno_from_code(e);
    return -1;
}

// The variables become envp's for a program run in place of this one: its
// own scope (setenv's) set from envp, the others unset there
static int exec_env(char *const envp[]) {
    char buf[600];
    for (uint32_t i = 0, steps = 0; steps < 1000; steps++) {
        int64_t n = zdos->programs->var_at(i, buf, sizeof(buf));
        if (n < 0) {
            break;
        }
        buf[(size_t)n < sizeof(buf) ? (size_t)n : sizeof(buf) - 1] = '\0';
        char *eq = strchr(buf, '=');
        bool keep = false;
        if (eq != NULL) {
            *eq = '\0';
            size_t len = (size_t)(eq - buf);
            for (char *const *e = envp; *e != NULL && !keep; e++) {
                keep = strncasecmp(*e, buf, len) == 0 && (*e)[len] == '=';
            }
        }
        // Unsetting takes it out of what var_at lists: the same index again
        if (eq == NULL || keep || unsetenv(buf) != 0) {
            i++;
        }
    }
    for (char *const *e = envp; *e != NULL; e++) {
        if (putenv(*e) != 0) {
            return -1;
        }
    }
    return 0;
}

static int exec_common(const char *path, char *const argv[], char *const envp[], bool search) {
    if (zdos == NULL) {
        return fail(ENOSYS);
    }
    if (zdos_vfork_child != NULL) {
        // A vfork child: the program becomes a task, the parent goes on
        pid_t p = start_task(path, argv, zdos_vfork_child->std, envp, search);
        if (p < 0) {
            return -1; /* the child goes on (and usually _exits) */
        }
        vfork_finish(p);
    }
    char **script = bare_name(path) ? NULL : script_argv(path, argv);
    if (script != NULL) {
        // the interpreter replaces this program:
        int r = exec_common(script[0], script, envp, true);
        free(script);
        return r;
    }
    if (envp != NULL && exec_env(envp) != 0) {
        return -1;
    }
    zdos_flush_streams();
    struct exec_ctx c;
    char *args = join_args(argv, &c.args_len);
    if (args == NULL) {
        return fail(ENOMEM);
    }
    c.args = args;
    int r = with_path(path, search, try_exec, &c);
    free(args);
    return r == -2 ? fail(ENOENT) : -1;
}

int execv(const char *path, char *const argv[]) {
    return exec_common(path, argv, NULL, false);
}

int execve(const char *path, char *const argv[], char *const envp[]) {
    return exec_common(path, argv, envp, false);
}

int execvp(const char *file, char *const argv[]) {
    return exec_common(file, argv, NULL, true);
}

int execvpe(const char *file, char *const argv[], char *const envp[]) {
    return exec_common(file, argv, envp, true);
}

// The arguments of execl and its kin as an argv (at most 64)
#define MAX_EXEC_ARGS 64
static void collect_args(char **argv, const char *first, va_list ap) {
    int n = 0;
    argv[n++] = (char *)first;
    while (first != NULL && n < MAX_EXEC_ARGS) {
        char *a = va_arg(ap, char *);
        argv[n++] = a;
        if (a == NULL) {
            return;
        }
    }
    argv[MAX_EXEC_ARGS] = NULL;
}

int execl(const char *path, const char *arg, ...) {
    char *argv[MAX_EXEC_ARGS + 1];
    va_list ap;
    va_start(ap, arg);
    collect_args(argv, arg, ap);
    va_end(ap);
    return execv(path, argv);
}

int execlp(const char *file, const char *arg, ...) {
    char *argv[MAX_EXEC_ARGS + 1];
    va_list ap;
    va_start(ap, arg);
    collect_args(argv, arg, ap);
    va_end(ap);
    return execvp(file, argv);
}

// The environment follows the arguments' NULL
int execle(const char *path, const char *arg, ...) {
    char *argv[MAX_EXEC_ARGS + 1];
    va_list ap;
    va_start(ap, arg);
    collect_args(argv, arg, ap);
    va_end(ap);
    // collect_args's copy of ap moved on, not ours (x86): walk past the NULL
    va_start(ap, arg);
    for (const char *a = arg; a != NULL;) {
        a = va_arg(ap, const char *);
    }
    char *const *envp = va_arg(ap, char *const *);
    va_end(ap);
    return execve(path, argv, envp);
}

/* WAITPID */

static int encode_status(const zdos_task_end *e) {
    return e->signal != 0 ? (e->signal & 0x7f) : (e->code << 8);
}

pid_t waitpid(pid_t pid, int *status, int options) {
    if (zdos == NULL) {
        return fail(ECHILD);
    }
    for (int i = 0; i < MAX_FAKE; i++) {
        pid_t f = fake_children[i].pid;
        if (f != 0 && (pid <= 0 || pid == f)) {
            if (status != NULL) {
                *status = fake_children[i].status;
            }
            fake_children[i].pid = 0;
            return f;
        }
    }
    zdos_task_end e;
    if (pid <= 0) {
        int32_t id = zdos->tasks->wait_any((options & WNOHANG) ? ZDOS_WAIT_NO_HANG : 0, &e);
        if (id < 0) {
            return zdos->programs->last_error() == ZDOS_ERROR_NOT_SUPPORTED ? fail(ECHILD) : fail_last();
        }
        if (id == 0) {
            return 0;
        }
        if (status != NULL) {
            *status = encode_status(&e);
        }
        return (pid_t)id;
    }
    uint32_t id = (uint32_t)pid;
    if (options & WNOHANG) {
        uint8_t code;
        if (!zdos->tasks->ended(id, &code)) {
            return zdos->tasks->priority(id) < 0 ? fail(ECHILD) : 0;
        }
    }
    if (!zdos->tasks->wait_end(id, &e)) {
        uint32_t c = zdos->programs->last_error();
        return c == ZDOS_ERROR_INVALID_ARGUMENT || c == ZDOS_ERROR_NOT_SUPPORTED ? fail(ECHILD) : fail_last();
    }
    if (status != NULL) {
        *status = encode_status(&e);
    }
    return pid;
}

pid_t wait(int *status) {
    return waitpid(-1, status, 0);
}

ZDOS_WEAK pid_t wait4(pid_t pid, int *status, int options, struct rusage *usage) {
    pid_t got = waitpid(pid, status, options);
    if (got >= 0 && usage != NULL) {
        memset(usage, 0, sizeof(*usage));
    }
    return got;
}

ZDOS_WEAK pid_t wait3(int *status, int options, struct rusage *usage) {
    return wait4(-1, status, options, usage);
}

ZDOS_WEAK int waitid(idtype_t type, id_t id, siginfo_t *info, int options) {
    if ((type != P_ALL && type != P_PID && type != P_PGID) || !(options & WEXITED) || (options & WNOWAIT) ||
        info == NULL) {
        return fail(EINVAL);
    }
    int status;
    pid_t got = waitpid(type == P_PID ? (pid_t)id : -1, &status, options & WNOHANG);
    if (got < 0) {
        return -1;
    }
    memset(info, 0, sizeof(*info));
    if (got > 0) {
        info->si_signo = SIGCHLD;
        info->si_pid = got;
        info->si_code = WIFSIGNALED(status) ? CLD_KILLED : CLD_EXITED;
        info->si_status = WIFSIGNALED(status) ? WTERMSIG(status) : WEXITSTATUS(status);
    }
    return 0;
}

/* SIGNALS */

int kill(pid_t pid, int sig) {
    if (zdos == NULL || sig < 0 || sig >= ZDOS_NSIG - 1) {
        return fail(EINVAL);
    }
    if (pid == 0) {
        pid = getpid(); /* no process groups: the caller */
    }
    if (pid < 0) {
        return fail(EINVAL);
    }
    if (!zdos->signals->send((uint32_t)pid, (uint32_t)sig)) {
        uint32_t c = zdos->programs->last_error();
        return fail(c == ZDOS_ERROR_NOT_FOUND ? ESRCH : c == ZDOS_ERROR_NOT_SUPPORTED ? ENOSYS : EINVAL);
    }
    return 0;
}

int sigaction(int sig, const struct sigaction *act, struct sigaction *old) {
    if (zdos_runtime_host != NULL) {
        return zdos_runtime_host->sig_action(sig, act, old);
    }
    if (sig <= 0 || sig >= ZDOS_NSIG - 1 || (act != NULL && (sig == SIGKILL || sig == SIGSTOP))) {
        return fail(EINVAL);
    }
    if (old != NULL) {
        old->sa_handler = zdos_signal_handlers[sig];
        old->sa_mask = zdos_signal_masks[sig];
        old->sa_flags = zdos_signal_flags[sig];
    }
    if (act != NULL) {
        zdos_signal_handlers[sig] = act->sa_handler;
        zdos_signal_masks[sig] = act->sa_mask;
        zdos_signal_flags[sig] = act->sa_flags;
        zdos_signals_sync();
    }
    return 0;
}

int sigprocmask(int how, const sigset_t *set, sigset_t *old) {
    if (how < SIG_BLOCK || how > SIG_SETMASK) {
        return fail(EINVAL);
    }
    uint64_t prev = zdos != NULL ? zdos->signals->mask(set != NULL ? (uint32_t)how : SIG_BLOCK, set != NULL ? *set : 0) : 0;
    if (old != NULL) {
        *old = prev;
    }
    return 0;
}

void zdos_sigsetjmp_save(sigjmp_buf env, int save) {
    env->saved = save;
    if (save) {
        sigset_t now;
        sigprocmask(SIG_BLOCK, NULL, &now);
        env->mask = now;
    }
}

void siglongjmp(sigjmp_buf env, int val) {
    if (env->saved) {
        sigset_t mask = env->mask;
        sigprocmask(SIG_SETMASK, &mask, NULL);
    }
    longjmp(env->buf, val);
}

int pthread_sigmask(int how, const sigset_t *set, sigset_t *old) {
    return sigprocmask(how, set, old) == 0 ? 0 : errno;
}

int sigpending(sigset_t *set) {
    *set = zdos != NULL ? zdos->signals->pending() : 0;
    return 0;
}

int sigsuspend(const sigset_t *mask) {
    if (zdos != NULL) {
        zdos->signals->wait(*mask);
    }
    return fail(EINTR);
}

int pause(void) {
    if (zdos != NULL) {
        zdos->signals->wait(zdos->signals->mask(SIG_BLOCK, 0));
    }
    return fail(EINTR);
}

unsigned int alarm(unsigned int seconds) {
    if (zdos == NULL) {
        return 0;
    }
    uint64_t left = zdos->signals->alarm((uint64_t)seconds * 1000);
    return (unsigned int)((left + 999) / 1000);
}

/* THE TASK'S TIMER: SETITIMER (ITIMER_REAL) AND POSIX TIMERS
   One per task in ZDOS (signals->set_timer), shared with alarm */

static uint64_t tv_ns(const struct timeval *tv) {
    return (uint64_t)tv->tv_sec * 1000000000ULL + (uint64_t)tv->tv_usec * 1000ULL;
}

static void ns_tv(uint64_t ns, struct timeval *tv) {
    tv->tv_sec = (time_t)(ns / 1000000000ULL);
    tv->tv_usec = (suseconds_t)((ns % 1000000000ULL) / 1000ULL);
}

static uint64_t ts_ns(const struct timespec *ts) {
    return (uint64_t)ts->tv_sec * 1000000000ULL + (uint64_t)ts->tv_nsec;
}

static void ns_ts(uint64_t ns, struct timespec *ts) {
    ts->tv_sec = (time_t)(ns / 1000000000ULL);
    ts->tv_nsec = (long)(ns % 1000000000ULL);
}

static bool have_timer(void) {
    return zdos != NULL && zdos->signals->set_timer != NULL && zdos->signals->timer != NULL;
}

int setitimer(int which, const struct itimerval *value, struct itimerval *old) {
    if (which != ITIMER_REAL || value == NULL || value->it_value.tv_usec < 0 || value->it_value.tv_usec >= 1000000 ||
        value->it_interval.tv_usec < 0 || value->it_interval.tv_usec >= 1000000) {
        return fail(EINVAL);
    }
    if (!have_timer()) {
        return fail(ENOSYS);
    }
    zdos_timer_setting before;
    zdos->signals->set_timer(SIGALRM, tv_ns(&value->it_value), tv_ns(&value->it_interval), &before);
    if (old != NULL) {
        ns_tv(before.left, &old->it_value);
        ns_tv(before.interval, &old->it_interval);
    }
    return 0;
}

int getitimer(int which, struct itimerval *value) {
    if (which != ITIMER_REAL || value == NULL) {
        return fail(EINVAL);
    }
    if (!have_timer()) {
        return fail(ENOSYS);
    }
    zdos_timer_setting now;
    zdos->signals->timer(&now);
    ns_tv(now.left, &value->it_value);
    ns_tv(now.interval, &value->it_interval);
    return 0;
}

/* The one timer: its signal and clock while created */
static int timer_sig = 0; /* 0: none created */
static clockid_t timer_clock = CLOCK_MONOTONIC;

int timer_create(clockid_t clock, struct sigevent *ev, timer_t *id) {
    if ((clock != CLOCK_MONOTONIC && clock != CLOCK_REALTIME) || id == NULL) {
        return fail(EINVAL);
    }
    if (!have_timer()) {
        return fail(ENOSYS);
    }
    if (timer_sig != 0) {
        return fail(EAGAIN); /* one per task */
    }
    int sig = SIGALRM;
    if (ev != NULL) {
        if (ev->sigev_notify == SIGEV_NONE) {
            sig = -1;
        } else if (ev->sigev_notify == SIGEV_SIGNAL && ev->sigev_signo > 0 && ev->sigev_signo < 64) {
            sig = ev->sigev_signo;
        } else {
            return fail(EINVAL);
        }
    }
    timer_sig = sig;
    timer_clock = clock;
    *id = 1;
    return 0;
}

int timer_delete(timer_t id) {
    if (id != 1 || timer_sig == 0) {
        return fail(EINVAL);
    }
    zdos->signals->set_timer(SIGALRM, 0, 0, NULL);
    timer_sig = 0;
    return 0;
}

int timer_settime(timer_t id, int flags, const struct itimerspec *value, struct itimerspec *old) {
    if (id != 1 || timer_sig == 0 || value == NULL || value->it_value.tv_nsec < 0 || value->it_value.tv_nsec >= 1000000000L ||
        value->it_interval.tv_nsec < 0 || value->it_interval.tv_nsec >= 1000000000L) {
        return fail(EINVAL);
    }
    uint64_t first = ts_ns(&value->it_value);
    if (first != 0 && (flags & TIMER_ABSTIME)) {
        /* An absolute time on the timer's clock: as from now */
        struct timespec now;
        clock_gettime(timer_clock, &now);
        uint64_t n = ts_ns(&now);
        first = first > n ? first - n : 1;
    }
    /* SIGEV_NONE: a timer that runs without a signal; ZDOS's timer always
       signals, so it keeps SIGALRM's place unarmed (gettime then shows 0) */
    int sig = timer_sig > 0 ? timer_sig : SIGALRM;
    if (timer_sig < 0) {
        first = 0;
    }
    zdos_timer_setting before;
    zdos->signals->set_timer((uint32_t)sig, first, ts_ns(&value->it_interval), &before);
    if (old != NULL) {
        ns_ts(before.left, &old->it_value);
        ns_ts(before.interval, &old->it_interval);
    }
    return 0;
}

int timer_gettime(timer_t id, struct itimerspec *value) {
    if (id != 1 || timer_sig == 0 || value == NULL) {
        return fail(EINVAL);
    }
    zdos_timer_setting now;
    zdos->signals->timer(&now);
    ns_ts(now.left, &value->it_value);
    ns_ts(now.interval, &value->it_interval);
    return 0;
}

int timer_getoverrun(timer_t id) {
    if (id != 1 || timer_sig == 0) {
        return fail(EINVAL);
    }
    return 0;
}

/* SIGWAIT
   While a thread waits, its signals count as caught (ZDOS calls
   signal_dispatch for them, not the default action) and are let
   through; the hook takes the first for the waiting thread. */

static _Thread_local uint64_t wait_set;
static _Thread_local int wait_got;
static uint32_t wait_count[64]; /* threads waiting for each signal */

static bool sigwait_take(int sig) {
    if (sig <= 0 || sig >= 64 || !((wait_set >> sig) & 1) || wait_got != 0) {
        return false;
    }
    wait_got = sig;
    return true;
}

static void waiting(uint64_t set, bool start) {
    zdos_init_lock_take();
    uint64_t all = 0;
    for (int s = 1; s < 64; s++) {
        if ((set >> s) & 1) {
            wait_count[s] += start ? 1 : (uint32_t)-1;
        }
        if (wait_count[s] != 0) {
            all |= (uint64_t)1 << s;
        }
    }
    zdos_sigwait_hook = sigwait_take;
    zdos_signals_waited = all;
    zdos_signals_sync();
    zdos_init_lock_give();
}

// A signal of set, or -1 with errno (EAGAIN: timeout passed)
static int sig_take(const sigset_t *set, siginfo_t *info, const struct timespec *timeout) {
    uint64_t want = set != NULL ? *set & ~((uint64_t)1 | (uint64_t)1 << SIGKILL | (uint64_t)1 << SIGSTOP) : 0;
    if (want == 0 || (timeout != NULL && (timeout->tv_sec < 0 || timeout->tv_nsec < 0 ||
                                          timeout->tv_nsec >= 1000000000L))) {
        return fail(EINVAL);
    }
    /* in a library the handlers are the program's: */
    if (zdos == NULL || zdos->signals->set_handler == NULL || zdos_runtime_host != NULL) {
        return fail(ENOSYS);
    }
    wait_set = want;
    wait_got = 0;
    waiting(want, true);
    uint64_t old = zdos->signals->mask(SIG_BLOCK, 0);
    if (timeout == NULL || (zdos->signals->pending() & want) != 0) {
        while (wait_got == 0) {
            zdos->signals->wait(old & ~want);
        }
    } else {
        /* unblocked meanwhile, sleeping in naps of 10 ms (one that
           comes just before a nap is seen when it ends): */
        struct timespec now;
        clock_gettime(CLOCK_MONOTONIC, &now);
        uint64_t end = ts_ns(&now) + ts_ns(timeout);
        zdos->signals->mask(SIG_UNBLOCK, want);
        while (wait_got == 0) {
            clock_gettime(CLOCK_MONOTONIC, &now);
            uint64_t at = ts_ns(&now);
            if (at >= end) {
                break;
            }
            struct timespec nap = {0, (long)(end - at < 10000000 ? end - at : 10000000)};
            nanosleep(&nap, NULL);
        }
        zdos->signals->mask(SIG_SETMASK, old);
    }
    int sig = wait_got;
    wait_set = 0;
    wait_got = 0;
    waiting(want, false);
    if (sig == 0) {
        return fail(EAGAIN);
    }
    if (info != NULL) {
        memset(info, 0, sizeof(*info));
        info->si_signo = sig;
        info->si_code = SI_USER;
    }
    return sig;
}

ZDOS_WEAK int sigwait(const sigset_t *set, int *sig) {
    int got = sig_take(set, NULL, NULL);
    if (got < 0) {
        return errno;
    }
    *sig = got;
    return 0;
}

ZDOS_WEAK int sigwaitinfo(const sigset_t *set, siginfo_t *info) {
    return sig_take(set, info, NULL);
}

ZDOS_WEAK int sigtimedwait(const sigset_t *set, siginfo_t *info, const struct timespec *timeout) {
    return sig_take(set, info, timeout);
}

ZDOS_WEAK int sigqueue(pid_t pid, int sig, const union sigval value) {
    (void)value;
    return kill(pid, sig);
}

ZDOS_WEAK void psignal(int sig, const char *s) {
    if (s != NULL && s[0] != '\0') {
        fprintf(stderr, "%s: %s\n", s, strsignal(sig));
    } else {
        fprintf(stderr, "%s\n", strsignal(sig));
    }
}

int sigemptyset(sigset_t *set) {
    *set = 0;
    return 0;
}

int sigfillset(sigset_t *set) {
    *set = ~(sigset_t)1;
    return 0;
}

int sigaddset(sigset_t *set, int sig) {
    if (sig <= 0 || sig >= 64) {
        return fail(EINVAL);
    }
    *set |= (sigset_t)1 << sig;
    return 0;
}

int sigdelset(sigset_t *set, int sig) {
    if (sig <= 0 || sig >= 64) {
        return fail(EINVAL);
    }
    *set &= ~((sigset_t)1 << sig);
    return 0;
}

int sigismember(const sigset_t *set, int sig) {
    if (sig <= 0 || sig >= 64) {
        return fail(EINVAL);
    }
    return (*set >> sig) & 1;
}

int getdtablesize(void) {
    return ZDOS_MAX_FILES;
}

long sysconf(int name) {
    switch (name) {
        case _SC_CLK_TCK: return 1000;
        case _SC_OPEN_MAX: return ZDOS_MAX_FILES;
        case _SC_PAGESIZE: return 4096;
        case _SC_NPROCESSORS_CONF:
        case _SC_NPROCESSORS_ONLN: return zdos != NULL && zdos->cores->count != NULL ? (long)zdos->cores->count() : 1;
        case _SC_PHYS_PAGES:
        case _SC_AVPHYS_PAGES: {
            zdos_system_info info;
            zdos->programs->system_info(&info);
            return (long)((name == _SC_PHYS_PAGES ? info.total_memory : info.free_memory) / 4096);
        }
        case _SC_GETGR_R_SIZE_MAX:
        case _SC_GETPW_R_SIZE_MAX: return -1; /* no fixed size: errno unchanged */
        case _SC_TTY_NAME_MAX: return 16; /* ttyname's "/dev/tty" */
        case _SC_IOV_MAX: return IOV_MAX;
        default: return fail(EINVAL);
    }
}

/* sys/sysinfo.h */

ZDOS_WEAK int get_nprocs(void) {
    return (int)sysconf(_SC_NPROCESSORS_ONLN);
}

ZDOS_WEAK int get_nprocs_conf(void) {
    return (int)sysconf(_SC_NPROCESSORS_CONF);
}

ZDOS_WEAK long get_phys_pages(void) {
    return sysconf(_SC_PHYS_PAGES);
}

ZDOS_WEAK long get_avphys_pages(void) {
    return sysconf(_SC_AVPHYS_PAGES);
}

ZDOS_WEAK int sysinfo(struct sysinfo *info) {
    if (info == NULL) {
        return fail(EFAULT);
    }
    memset(info, 0, sizeof(*info));
    if (zdos == NULL) {
        return fail(ENOSYS);
    }
    zdos_system_info s;
    zdos->programs->system_info(&s);
    /* in units big enough for a 32-bit unsigned long: */
    unsigned int unit = 1;
    while (s.total_memory / unit > (uint64_t)(unsigned long)-1) {
        unit *= 2;
    }
    info->uptime = zdos->time->millis != NULL ? (long)(zdos->time->millis() / 1000) : 0;
    info->totalram = (unsigned long)(s.total_memory / unit);
    info->freeram = (unsigned long)(s.free_memory / unit);
    info->mem_unit = unit;
    return 0;
}

/* THREADS Each thread created here has a record (its errno first, so
   __errno_location finds it through threads->local, then its keys' values);
   the program's own thread uses main_thread. */

/* Key values: the first KEYS_INLINE here, the rest in blocks of
   KEY_BLOCK allocated when one is first set (as glibc) */
#define KEYS_INLINE 32
#define KEY_BLOCK 32

struct zdos_thread {
    int err;
    void *(*start)(void *);
    void *arg;
    void *values[KEYS_INLINE];
    void **more[(PTHREAD_KEYS_MAX - KEYS_INLINE) / KEY_BLOCK];
    void *tls; /* its thread_local block (zdos_tls.c) */
};

static struct zdos_thread main_thread;
static void (*key_destructors[PTHREAD_KEYS_MAX])(void *);
static bool key_used[PTHREAD_KEYS_MAX];

static struct zdos_thread *self_record(void) {
    if (!zdos_threads_started) {
        return &main_thread;
    }
    struct zdos_thread *t = (struct zdos_thread *)zdos->threads->local();
    return t != NULL ? t : &main_thread;
}

/* Where key k of t has its value; NULL: its block isn't there
   (and make is false, or no memory) */
static void **key_slot(struct zdos_thread *t, unsigned k, bool make) {
    if (k < KEYS_INLINE) {
        return &t->values[k];
    }
    void ***block = &t->more[(k - KEYS_INLINE) / KEY_BLOCK];
    if (*block == NULL && (!make || (*block = calloc(KEY_BLOCK, sizeof(void *))) == NULL)) {
        return NULL;
    }
    return &(*block)[(k - KEYS_INLINE) % KEY_BLOCK];
}

static void run_destructors(struct zdos_thread *t) {
    for (int round = 0; round < 4; round++) {
        bool any = false;
        for (unsigned k = 0; k < PTHREAD_KEYS_MAX; k++) {
            void **slot = key_slot(t, k, false);
            if (slot == NULL) {
                k += KEY_BLOCK - 1; /* a missing block: the next one */
                continue;
            }
            void *v = *slot;
            if (v != NULL && key_used[k] && key_destructors[k] != NULL) {
                *slot = NULL;
                key_destructors[k](v);
                any = true;
            }
        }
        if (!any) {
            return;
        }
    }
}

static void free_key_blocks(struct zdos_thread *t) {
    for (size_t b = 0; b < sizeof t->more / sizeof t->more[0]; b++) {
        free(t->more[b]);
    }
}

static void end_thread(void *result) __attribute__((noreturn));
static void end_thread(void *result) {
    struct zdos_thread *t = self_record();
    if (zdos_thread_dtors_hook != NULL) {
        zdos_thread_dtors_hook();
    }
    run_destructors(t);
    if (t != &main_thread) {
        zdos->threads->set_local(0);
        zdos->threads->set_thread_pointer(0);
        zdos_tls_free(t->tls);
        free_key_blocks(t);
        free(t);
    }
    zdos->threads->exit((uintptr_t)result);
}

static uintptr_t ZDOS_CALL thread_start(void *p) {
    struct zdos_thread *t = p;
    zdos->threads->set_local((uintptr_t)t);
    t->tls = zdos_tls_start();
    end_thread(t->start(t->arg));
}

// The lock that makes first uses (static initializers) safe once threads exist
static void lock_init(void) {
    zdos_init_lock_take();
}

static void unlock_init(void) {
    zdos_init_lock_give();
}

int pthread_attr_init(pthread_attr_t *a) {
    memset(a, 0, sizeof(*a));
    a->priority = -1;
    return 0;
}

int pthread_attr_destroy(pthread_attr_t *a) {
    (void)a;
    return 0;
}

int pthread_attr_setdetachstate(pthread_attr_t *a, int state) {
    a->detached = (a->detached & ~1) | (state == PTHREAD_CREATE_DETACHED);
    return 0;
}

int pthread_attr_getdetachstate(const pthread_attr_t *a, int *state) {
    *state = (a->detached & 1) ? PTHREAD_CREATE_DETACHED : PTHREAD_CREATE_JOINABLE;
    return 0;
}

int pthread_attr_setstacksize(pthread_attr_t *a, size_t size) {
    if (size < PTHREAD_STACK_MIN) {
        return EINVAL;
    }
    a->stack_size = size;
    return 0;
}

int pthread_attr_getstacksize(const pthread_attr_t *a, size_t *size) {
    size_t def = zdos->threads->default_stack_size();
    *size = a->stack_size != 0 ? a->stack_size : def != 0 ? def : 256 * 1024; /* 0: an older ZDOS */
    return 0;
}

int pthread_attr_setschedparam(pthread_attr_t *a, const struct sched_param *p) {
    if (p->sched_priority < 0 || p->sched_priority > 31) {
        return EINVAL;
    }
    a->priority = p->sched_priority;
    return 0;
}

int pthread_attr_getschedparam(const pthread_attr_t *a, struct sched_param *p) {
    p->sched_priority = a->priority < 0 ? 16 : a->priority;
    return 0;
}

/* The policy rides in `detached`'s bits 4-5 as policy + 1 (0: the
   creator's), keeping pthread_attr_t's size */
int pthread_attr_setschedpolicy(pthread_attr_t *a, int policy) {
    if (policy != SCHED_FIFO && policy != SCHED_RR && policy != SCHED_OTHER) {
        return EINVAL;
    }
    a->detached = (a->detached & 1) | (policy + 1) << 4;
    return 0;
}

int pthread_attr_getschedpolicy(const pthread_attr_t *a, int *policy) {
    int p = (a->detached >> 4) & 3;
    *policy = p != 0 ? p - 1 : SCHED_OTHER;
    return 0;
}

int pthread_attr_setinheritsched(pthread_attr_t *a, int inherit) {
    if (inherit == PTHREAD_INHERIT_SCHED) {
        a->detached &= 1;
    }
    return 0;
}

ZDOS_WEAK int pthread_attr_setstack(pthread_attr_t *a, void *addr, size_t size) {
    (void)addr;
    return pthread_attr_setstacksize(a, size);
}

ZDOS_WEAK int pthread_attr_setscope(pthread_attr_t *a, int scope) {
    (void)a;
    return scope == PTHREAD_SCOPE_SYSTEM ? 0 : scope == PTHREAD_SCOPE_PROCESS ? ENOTSUP : EINVAL;
}

ZDOS_WEAK int pthread_attr_getscope(const pthread_attr_t *a, int *scope) {
    (void)a;
    *scope = PTHREAD_SCOPE_SYSTEM;
    return 0;
}

/* A task's policy and priority (sched_setscheduler, pthread_setschedparam) */
static int set_sched(uint32_t id, int policy, const struct sched_param *p) {
    if ((policy != SCHED_OTHER && policy != SCHED_FIFO && policy != SCHED_RR) || p->sched_priority < 0 ||
        p->sched_priority > 31) {
        return EINVAL;
    }
    if (policy == SCHED_OTHER) {
        policy = SCHED_RR; /* ZDOS's default is round robin */
    }
    if (!zdos->tasks->set_priority(id, (uint32_t)p->sched_priority)) {
        return zdos->programs->last_error() == ZDOS_ERROR_ACCESS_DENIED ? EPERM : ESRCH;
    }
    if (!zdos->tasks->set_policy(id, (uint32_t)policy) && policy != SCHED_RR) {
        uint32_t e = zdos->programs->last_error();
        return e == ZDOS_ERROR_ACCESS_DENIED ? EPERM : e == ZDOS_ERROR_NOT_SUPPORTED ? ENOSYS : ESRCH;
    }
    return 0;
}

static int get_policy(uint32_t id) {
    int32_t p = zdos->tasks->policy(id);
    return p < 0 ? -1 : p == SCHED_FIFO ? SCHED_FIFO : p == SCHED_DEADLINE ? SCHED_DEADLINE : SCHED_RR; /* an older ZDOS answers 0 */
}

/* AFFINITY: ZDOS KEEPS UP TO 64 CORES PER TASK */

int __zdos_cpu_count(size_t size, const cpu_set_t *set) {
    int n = 0;
    for (size_t i = 0; i < size / sizeof(unsigned long); i++) {
        n += __builtin_popcountl(set->__bits[i]);
    }
    return n;
}

static int set_affinity(uint32_t id, size_t size, const cpu_set_t *set) {
    uint64_t mask = 0;
    for (size_t c = 0; c < 64 && c < size * 8; c++) {
        if (set->__bits[__ZDOS_CPU_W(c)] & __ZDOS_CPU_B(c)) {
            mask |= (uint64_t)1 << c;
        }
    }
    if (zdos->cores->set_affinity(id, mask)) {
        return 0;
    }
    uint32_t e = zdos->programs->last_error();
    return e == ZDOS_ERROR_ACCESS_DENIED ? EPERM : e == ZDOS_ERROR_NOT_SUPPORTED ? ENOSYS : EINVAL;
}

/* The task's set, limited to the cores there are (all ones means any) */
static int get_affinity(uint32_t id, size_t size, cpu_set_t *set) {
    uint64_t mask = zdos->cores->affinity(id);
    if (mask == 0) {
        mask = ~(uint64_t)0; /* an older ZDOS: any */
    }
    uint32_t n = zdos->cores->count();
    if (n < 64) {
        mask &= ((uint64_t)1 << n) - 1;
    }
    __builtin_memset(set, 0, size);
    for (size_t c = 0; c < 64 && c < size * 8; c++) {
        if (mask & ((uint64_t)1 << c)) {
            set->__bits[__ZDOS_CPU_W(c)] |= __ZDOS_CPU_B(c);
        }
    }
    return 0;
}

int pthread_setaffinity_np(pthread_t thread, size_t size, const cpu_set_t *set) {
    return set_affinity((uint32_t)thread, size, set);
}

int pthread_getaffinity_np(pthread_t thread, size_t size, cpu_set_t *set) {
    return get_affinity((uint32_t)thread, size, set);
}

int sched_setaffinity(pid_t pid, size_t size, const cpu_set_t *set) {
    int r = set_affinity(pid == 0 ? zdos->tasks->id() : (uint32_t)pid, size, set);
    return r == 0 ? 0 : fail(r);
}

int sched_getaffinity(pid_t pid, size_t size, cpu_set_t *set) {
    int r = get_affinity(pid == 0 ? zdos->tasks->id() : (uint32_t)pid, size, set);
    return r == 0 ? 0 : fail(r);
}

int pthread_create(pthread_t *thread, const pthread_attr_t *attr, void *(*start)(void *), void *arg) {
    if (zdos_runtime_host != NULL) {
        return zdos_runtime_host->thread_create(thread, attr, start, arg);
    }
    if (zdos == NULL) {
        return ENOSYS;
    }
    zdos_futex_ok(); /* asked before other threads share last_error */
    struct zdos_thread *t = calloc(1, sizeof(*t));
    if (t == NULL) {
        return EAGAIN;
    }
    t->start = start;
    t->arg = arg;
    zdos_threads_started = true;
    int32_t id = zdos->threads->create(thread_start, t, attr != NULL ? attr->stack_size : 0,
                                       attr != NULL ? attr->priority : -1);
    if (id < 0) {
        free(t);
        uint32_t c = zdos->programs->last_error();
        return c == ZDOS_ERROR_NOT_SUPPORTED ? ENOSYS : EAGAIN;
    }
    if (attr != NULL && (attr->detached >> 4) & 3) {
        zdos->tasks->set_policy((uint32_t)id, (uint32_t)(((attr->detached >> 4) & 3) - 1));
    }
    if (attr != NULL && (attr->detached & 1)) {
        zdos->threads->detach((uint32_t)id);
    }
    *thread = (pthread_t)id;
    return 0;
}

int pthread_join(pthread_t thread, void **result) {
    if (thread == pthread_self()) {
        return EDEADLK;
    }
    uintptr_t r;
    if (zdos == NULL || !zdos->threads->join((uint32_t)thread, &r)) {
        return ESRCH;
    }
    if (result != NULL) {
        *result = (void *)r;
    }
    return 0;
}

int pthread_detach(pthread_t thread) {
    return zdos != NULL && zdos->threads->detach((uint32_t)thread) ? 0 : ESRCH;
}

void pthread_exit(void *result) {
    if (zdos_runtime_host != NULL) {
        zdos_runtime_host->thread_exit(result);
    }
    end_thread(result);
}

pthread_t pthread_self(void) {
    return zdos != NULL ? (pthread_t)zdos->tasks->id() : 0;
}

int pthread_equal(pthread_t a, pthread_t b) {
    return a == b;
}

int pthread_kill(pthread_t thread, int sig) {
    if (zdos == NULL || !zdos->signals->send((uint32_t)thread, (uint32_t)sig)) {
        return ESRCH;
    }
    return 0;
}

int pthread_cancel(pthread_t thread) {
    (void)thread;
    return ENOSYS; /* no cancellation: let the thread end itself */
}

int pthread_setcancelstate(int state, int *old) {
    if (state != PTHREAD_CANCEL_ENABLE && state != PTHREAD_CANCEL_DISABLE) {
        return EINVAL;
    }
    if (old != NULL) {
        *old = PTHREAD_CANCEL_ENABLE;
    }
    return 0;
}

int pthread_setcanceltype(int type, int *old) {
    if (type != PTHREAD_CANCEL_DEFERRED && type != PTHREAD_CANCEL_ASYNCHRONOUS) {
        return EINVAL;
    }
    if (old != NULL) {
        *old = PTHREAD_CANCEL_DEFERRED;
    }
    return 0;
}

void pthread_testcancel(void) {
}

int pthread_setschedparam(pthread_t thread, int policy, const struct sched_param *p) {
    return set_sched((uint32_t)thread, policy, p);
}

int pthread_getschedparam(pthread_t thread, int *policy, struct sched_param *p) {
    int32_t prio = zdos->tasks->priority((uint32_t)thread);
    if (prio < 0) {
        return ESRCH;
    }
    *policy = get_policy((uint32_t)thread) < 0 ? SCHED_OTHER : get_policy((uint32_t)thread);
    p->sched_priority = prio;
    return 0;
}

/* 0 not yet, 1 running, 2 done, 3 running with waiters */
int pthread_once(pthread_once_t *once, void (*init)(void)) {
    uint32_t *w = (uint32_t *)once;
    for (;;) {
        uint32_t c = __atomic_load_n(w, __ATOMIC_ACQUIRE);
        if (c == 2) {
            return 0;
        }
        if (c == 0) {
            if (__atomic_compare_exchange_n(w, &c, 1, false, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) {
                init();
                if (__atomic_exchange_n(w, 2, __ATOMIC_ACQ_REL) == 3) {
                    zdos_futex_wake(w, INT32_MAX);
                }
                return 0;
            }
            continue;
        }
        if (c == 1 && !__atomic_compare_exchange_n(w, &c, 3, false, __ATOMIC_RELAXED, __ATOMIC_RELAXED)) {
            continue;
        }
        zdos_futex_wait(w, 3, -1);
    }
}

ZDOS_WEAK int pthread_yield(void) {
    return sched_yield();
}

/* No fork to call them around */
#define ATFORK_MAX 32
static struct {
    void (*prepare)(void);
    void (*parent)(void);
    void (*child)(void);
} atfork[ATFORK_MAX];
static int atfork_count;

ZDOS_WEAK int pthread_atfork(void (*prepare)(void), void (*parent)(void), void (*child)(void)) {
    zdos_init_lock_take();
    int i = atfork_count < ATFORK_MAX ? atfork_count++ : -1;
    if (i >= 0) {
        atfork[i].prepare = prepare;
        atfork[i].parent = parent;
        atfork[i].child = child;
    }
    zdos_init_lock_give();
    return i >= 0 ? 0 : ENOMEM;
}

int pthread_key_create(pthread_key_t *key, void (*destructor)(void *)) {
    if (zdos_runtime_host != NULL) {
        return zdos_runtime_host->key_create(key, destructor);
    }
    lock_init();
    for (int k = 0; k < PTHREAD_KEYS_MAX; k++) {
        if (!key_used[k]) {
            key_used[k] = true;
            key_destructors[k] = destructor;
            unlock_init();
            *key = (pthread_key_t)k;
            return 0;
        }
    }
    unlock_init();
    return EAGAIN;
}

int pthread_key_delete(pthread_key_t key) {
    if (zdos_runtime_host != NULL) {
        return zdos_runtime_host->key_delete(key);
    }
    if (key >= PTHREAD_KEYS_MAX) {
        return EINVAL;
    }
    key_used[key] = false;
    key_destructors[key] = NULL;
    return 0;
}

void *pthread_getspecific(pthread_key_t key) {
    if (zdos_runtime_host != NULL) {
        return zdos_runtime_host->get_specific(key);
    }
    void **slot = key < PTHREAD_KEYS_MAX ? key_slot(self_record(), key, false) : NULL;
    return slot != NULL ? *slot : NULL;
}

int pthread_setspecific(pthread_key_t key, const void *value) {
    if (zdos_runtime_host != NULL) {
        return zdos_runtime_host->set_specific(key, value);
    }
    if (key >= PTHREAD_KEYS_MAX || !key_used[key]) {
        return EINVAL;
    }
    void **slot = key_slot(self_record(), key, value != NULL);
    if (slot != NULL) {
        *slot = (void *)value;
    } else if (value != NULL) {
        return ENOMEM;
    }
    return 0;
}

const zdos_runtime zdos_runtime_offer = {
    ZDOS_RUNTIME_MAGIC, pthread_create, pthread_exit, pthread_key_create, pthread_key_delete,
    pthread_getspecific, pthread_setspecific, __errno_location, sigaction, raise,
    ZDOS_FDS_MAGIC, &zdos_fd_own, sizeof(zdos_fd_table), &zdos_main_task,
};

/* MUTEXES A lock word (zdos_libc.c) on ZDOS's futex; error-checking and
   recursive ones keep their owner. PTHREAD_PRIO_INHERIT: a ZDOS mutex
   (it inherits priority; 64 in all of ZDOS), made on first use. A mutex
   an older SDK's initializer made (lock -1) is taken as free. */

#define MUTEX_TYPE 0xff
#define MUTEX_PI 0x100
#define MUTEX_ROBUST 0x200 /* the attribute's only */
#define LEGACY_FREE UINT32_MAX

static bool valid_time(const struct timespec *at) {
    return at == NULL || (at->tv_nsec >= 0 && at->tv_nsec < 1000000000);
}

int pthread_mutexattr_init(pthread_mutexattr_t *a) {
    a->type = PTHREAD_MUTEX_DEFAULT;
    return 0;
}

int pthread_mutexattr_destroy(pthread_mutexattr_t *a) {
    (void)a;
    return 0;
}

int pthread_mutexattr_settype(pthread_mutexattr_t *a, int type) {
    if (type < PTHREAD_MUTEX_NORMAL || type > PTHREAD_MUTEX_ERRORCHECK) {
        return EINVAL;
    }
    a->type = (a->type & ~MUTEX_TYPE) | type;
    return 0;
}

int pthread_mutexattr_gettype(const pthread_mutexattr_t *a, int *type) {
    *type = a->type & MUTEX_TYPE;
    return 0;
}

int pthread_mutexattr_setprotocol(pthread_mutexattr_t *a, int protocol) {
    if (protocol == PTHREAD_PRIO_PROTECT) {
        return ENOTSUP;
    }
    if (protocol != PTHREAD_PRIO_NONE && protocol != PTHREAD_PRIO_INHERIT) {
        return EINVAL;
    }
    a->type = (a->type & (MUTEX_TYPE | MUTEX_ROBUST)) | (protocol == PTHREAD_PRIO_INHERIT ? MUTEX_PI : 0);
    return 0;
}

int pthread_mutexattr_getprotocol(const pthread_mutexattr_t *a, int *protocol) {
    *protocol = a->type & MUTEX_PI ? PTHREAD_PRIO_INHERIT : PTHREAD_PRIO_NONE;
    return 0;
}

int pthread_mutexattr_setpshared(pthread_mutexattr_t *a, int shared) {
    (void)a;
    (void)shared;
    return 0; /* one address space: always shared */
}

ZDOS_WEAK int pthread_mutexattr_setrobust(pthread_mutexattr_t *a, int robust) {
    if (robust != PTHREAD_MUTEX_STALLED && robust != PTHREAD_MUTEX_ROBUST) {
        return EINVAL;
    }
    a->type = (a->type & ~MUTEX_ROBUST) | (robust == PTHREAD_MUTEX_ROBUST ? MUTEX_ROBUST : 0);
    return 0;
}

ZDOS_WEAK int pthread_mutexattr_getrobust(const pthread_mutexattr_t *a, int *robust) {
    *robust = a->type & MUTEX_ROBUST ? PTHREAD_MUTEX_ROBUST : PTHREAD_MUTEX_STALLED;
    return 0;
}

/* Never inconsistent: no owner's end is noticed */
ZDOS_WEAK int pthread_mutex_consistent(pthread_mutex_t *m) {
    (void)m;
    return EINVAL;
}

int pthread_mutex_init(pthread_mutex_t *m, const pthread_mutexattr_t *a) {
    m->lock = 0;
    m->type = a != NULL ? a->type & ~MUTEX_ROBUST : PTHREAD_MUTEX_DEFAULT;
    m->count = 0;
    m->owner = 0;
    return 0;
}

// The ZDOS mutex of a PRIO_INHERIT one (+ 1), made on first use; 0: none left
static uint32_t pi_mutex(pthread_mutex_t *m) {
    uint32_t id = __atomic_load_n(&m->lock, __ATOMIC_ACQUIRE);
    if (id == 0 && zdos != NULL) {
        zdos_init_lock_take();
        id = m->lock;
        if (id == 0) {
            int32_t z = zdos->tasks->mutex_create();
            id = z >= 0 ? (uint32_t)z + 1 : 0;
            __atomic_store_n(&m->lock, id, __ATOMIC_RELEASE);
        }
        zdos_init_lock_give();
    }
    return id;
}

static int pi_take(pthread_mutex_t *m, const struct timespec *at, bool try_only) {
    uint32_t id = pi_mutex(m);
    if (id == 0) {
        return EAGAIN;
    }
    if (try_only || at != NULL) {
        for (;;) { /* timed: tries every millisecond */
            if (zdos->tasks->mutex_try_lock((int32_t)id - 1)) {
                return 0;
            }
            if (try_only) {
                return EBUSY;
            }
            if (zdos_ms_until(CLOCK_REALTIME, at) == 0) {
                return ETIMEDOUT;
            }
            zdos->time->nap(1);
        }
    }
    while (!zdos->tasks->mutex_lock((int32_t)id - 1)) {
        if (zdos->programs->last_error() != ZDOS_ERROR_INTERRUPTED) {
            return EINVAL;
        }
    }
    return 0;
}

// The lock itself, its owner left to the caller
static int mutex_acquire(pthread_mutex_t *m, const struct timespec *at, bool try_only) {
    if (m->type & MUTEX_PI) {
        return pi_take(m, at, try_only);
    }
    if (zdos_word_trylock(&m->lock)) {
        return 0;
    }
    uint32_t legacy = LEGACY_FREE;
    if (__atomic_compare_exchange_n(&m->lock, &legacy, 1, false, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) {
        return 0;
    }
    if (try_only) {
        return EBUSY;
    }
    return zdos_word_lock_until(&m->lock, at, CLOCK_REALTIME) ? 0 : ETIMEDOUT;
}

static void mutex_release(pthread_mutex_t *m) {
    if (m->type & MUTEX_PI) {
        zdos->tasks->mutex_unlock((int32_t)m->lock - 1);
    } else {
        zdos_word_unlock(&m->lock);
    }
}

static bool owner_kept(const pthread_mutex_t *m) {
    return m->type != PTHREAD_MUTEX_NORMAL; /* error-checking, recursive, PRIO_INHERIT */
}

static int mutex_take(pthread_mutex_t *m, const struct timespec *at, bool try_only) {
    if (!valid_time(at)) {
        return EINVAL;
    }
    if (!owner_kept(m)) {
        return mutex_acquire(m, at, try_only);
    }
    uint32_t me = zdos_self_id() + 1;
    if (__atomic_load_n(&m->owner, __ATOMIC_RELAXED) == me) {
        if ((m->type & MUTEX_TYPE) == PTHREAD_MUTEX_RECURSIVE) {
            if (m->count == INT_MAX) {
                return EAGAIN;
            }
            m->count++;
            return 0;
        }
        return try_only ? EBUSY : EDEADLK;
    }
    int e = mutex_acquire(m, at, try_only);
    if (e == 0) {
        __atomic_store_n(&m->owner, me, __ATOMIC_RELAXED);
        m->count = 1;
    }
    return e;
}

int pthread_mutex_lock(pthread_mutex_t *m) {
    if (m->type == PTHREAD_MUTEX_NORMAL && zdos_word_trylock(&m->lock)) {
        return 0;
    }
    return mutex_take(m, NULL, false);
}

int pthread_mutex_trylock(pthread_mutex_t *m) {
    return mutex_take(m, NULL, true);
}

int pthread_mutex_timedlock(pthread_mutex_t *m, const struct timespec *abstime) {
    return mutex_take(m, abstime, false);
}

int pthread_mutex_unlock(pthread_mutex_t *m) {
    if (!owner_kept(m)) {
        uint32_t was = __atomic_exchange_n(&m->lock, 0, __ATOMIC_RELEASE);
        if (was == 2) {
            zdos_futex_wake(&m->lock, 1);
        }
        return was == 0 ? EPERM : 0;
    }
    if (__atomic_load_n(&m->owner, __ATOMIC_RELAXED) != zdos_self_id() + 1 || m->count == 0) {
        return EPERM;
    }
    if (--m->count > 0) {
        return 0;
    }
    __atomic_store_n(&m->owner, 0, __ATOMIC_RELAXED);
    mutex_release(m);
    return 0;
}

int pthread_mutex_destroy(pthread_mutex_t *m) {
    if (m->type & MUTEX_PI) {
        if (m->count > 0) {
            return EBUSY;
        }
        if (m->lock != 0 && zdos != NULL) {
            zdos->tasks->mutex_destroy((int32_t)m->lock - 1);
        }
    } else if (m->lock != 0 && m->lock != LEGACY_FREE) {
        return EBUSY;
    }
    m->lock = 0;
    return 0;
}

/* CONDITIONS
   A sequence number as the futex word: a waiter reads it before letting
   the mutex go and sleeps while it is unchanged; signal and broadcast add
   1 and wake one or all. A waiter leaves the condition only after it has
   the mutex again (destroying it after a broadcast is safe once the
   waiters have their mutex). */

#define COND_MONOTONIC 1u

int pthread_condattr_init(pthread_condattr_t *a) {
    a->clock = CLOCK_REALTIME;
    return 0;
}

int pthread_condattr_destroy(pthread_condattr_t *a) {
    (void)a;
    return 0;
}

int pthread_condattr_setclock(pthread_condattr_t *a, clockid_t clock) {
    if (clock != CLOCK_REALTIME && clock != CLOCK_MONOTONIC) {
        return EINVAL;
    }
    a->clock = clock;
    return 0;
}

int pthread_condattr_getclock(const pthread_condattr_t *a, clockid_t *clock) {
    *clock = a->clock;
    return 0;
}

int pthread_cond_init(pthread_cond_t *c, const pthread_condattr_t *a) {
    c->seq = 0;
    c->waiters = a != NULL && a->clock == CLOCK_MONOTONIC ? COND_MONOTONIC : 0;
    return 0;
}

// clock -1: the condition's own
static int cond_wait(pthread_cond_t *c, pthread_mutex_t *m, const struct timespec *at, clockid_t on) {
    if (!valid_time(at)) {
        return EINVAL;
    }
    uint32_t me = 0;
    int count = 0;
    if (owner_kept(m)) {
        me = zdos_self_id() + 1;
        if (__atomic_load_n(&m->owner, __ATOMIC_RELAXED) != me) {
            return EPERM;
        }
        count = m->count; /* a recursive mutex goes all the way, and comes back so */
    }
    clockid_t clock = __atomic_fetch_add(&c->waiters, 2, __ATOMIC_SEQ_CST) & COND_MONOTONIC ? CLOCK_MONOTONIC
                                                                                          : CLOCK_REALTIME;
    if (on >= 0) {
        clock = on;
    }
    uint32_t seq = __atomic_load_n(&c->seq, __ATOMIC_SEQ_CST);
    if (me != 0) {
        m->count = 0;
        __atomic_store_n(&m->owner, 0, __ATOMIC_RELAXED);
    }
    mutex_release(m);
    int e = 0;
    for (;;) {
        int32_t ms = -1;
        if (at != NULL && (ms = zdos_ms_until(clock, at)) == 0) {
            e = ETIMEDOUT;
            break;
        }
        uint32_t r = zdos_futex_wait(&c->seq, seq, ms);
        // Woken, a signal (a spurious wake),
        // or seq moved on: done; else wait on
        if (r == ZDOS_ERROR_INTERRUPTED || __atomic_load_n(&c->seq, __ATOMIC_ACQUIRE) != seq) {
            break;
        }
    }
    mutex_acquire(m, NULL, false);
    if (me != 0) {
        __atomic_store_n(&m->owner, me, __ATOMIC_RELAXED);
        m->count = count;
    }
    __atomic_fetch_sub(&c->waiters, 2, __ATOMIC_RELEASE);
    return e;
}

int pthread_cond_wait(pthread_cond_t *c, pthread_mutex_t *m) {
    return cond_wait(c, m, NULL, -1);
}

int pthread_cond_timedwait(pthread_cond_t *c, pthread_mutex_t *m, const struct timespec *abstime) {
    return cond_wait(c, m, abstime, -1);
}

ZDOS_WEAK int pthread_cond_clockwait(pthread_cond_t *c, pthread_mutex_t *m, clockid_t clock,
                                     const struct timespec *abstime) {
    if (clock != CLOCK_REALTIME && clock != CLOCK_MONOTONIC) {
        return EINVAL;
    }
    return cond_wait(c, m, abstime, clock);
}

static int cond_wake(pthread_cond_t *c, uint32_t count) {
    __atomic_fetch_add(&c->seq, 1, __ATOMIC_SEQ_CST);
    if (__atomic_load_n(&c->waiters, __ATOMIC_SEQ_CST) >= 2) {
        zdos_futex_wake(&c->seq, count);
    }
    return 0;
}

int pthread_cond_signal(pthread_cond_t *c) {
    return cond_wake(c, 1);
}

int pthread_cond_broadcast(pthread_cond_t *c) {
    return cond_wake(c, INT32_MAX);
}

int pthread_cond_destroy(pthread_cond_t *c) {
    (void)c;
    return 0;
}

/* READ-WRITE LOCKS: MANY READERS OR ONE WRITER, WRITERS FIRST
   state counts the readers or is RW_WRITER; who can't have it sleeps on
   seq, which moves on (waking all) whenever the lock comes free. */

#define RW_WRITER 0x80000000u

int pthread_rwlock_init(pthread_rwlock_t *l, const void *attr) {
    (void)attr;
    memset(l, 0, sizeof(*l));
    return 0;
}

static void rw_wake(pthread_rwlock_t *l) {
    __atomic_fetch_add(&l->seq, 1, __ATOMIC_SEQ_CST);
    if (__atomic_load_n(&l->sleepers, __ATOMIC_SEQ_CST) > 0) {
        zdos_futex_wake(&l->seq, INT32_MAX);
    }
}

static bool rw_blocked(pthread_rwlock_t *l, uint32_t s, bool write) {
    return write ? s != 0 : (s & RW_WRITER) != 0 || __atomic_load_n(&l->writers, __ATOMIC_SEQ_CST) > 0;
}

static int rw_take(pthread_rwlock_t *l, bool write, bool try_only, const struct timespec *at) {
    if (!valid_time(at)) {
        return EINVAL;
    }
    bool queued = false; /* a writer counted in writers */
    for (;;) {
        uint32_t s = __atomic_load_n(&l->state, __ATOMIC_RELAXED);
        if (s == LEGACY_FREE) { /* an older SDK's initializer */
            __atomic_compare_exchange_n(&l->state, &s, 0, false, __ATOMIC_RELAXED, __ATOMIC_RELAXED);
            continue;
        }
        if (!rw_blocked(l, s, write)) {
            if (!write && s == RW_WRITER - 1) {
                return EAGAIN;
            }
            if (__atomic_compare_exchange_n(&l->state, &s, write ? RW_WRITER : s + 1, false, __ATOMIC_ACQUIRE,
                                            __ATOMIC_RELAXED)) {
                if (queued) {
                    __atomic_fetch_sub(&l->writers, 1, __ATOMIC_SEQ_CST);
                }
                return 0;
            }
            continue;
        }
        if (try_only) {
            return EBUSY;
        }
        int32_t ms = -1;
        if (at != NULL && (ms = zdos_ms_until(CLOCK_REALTIME, at)) == 0) {
            break;
        }
        if (write && !queued) {
            __atomic_fetch_add(&l->writers, 1, __ATOMIC_SEQ_CST);
            queued = true;
            continue;
        }
        __atomic_fetch_add(&l->sleepers, 1, __ATOMIC_SEQ_CST);
        uint32_t seq = __atomic_load_n(&l->seq, __ATOMIC_SEQ_CST);
        if (rw_blocked(l, __atomic_load_n(&l->state, __ATOMIC_SEQ_CST), write)) {
            zdos_futex_wait(&l->seq, seq, ms);
        }
        __atomic_fetch_sub(&l->sleepers, 1, __ATOMIC_SEQ_CST);
    }
    if (queued) { /* readers held back by this writer may go */
        __atomic_fetch_sub(&l->writers, 1, __ATOMIC_SEQ_CST);
        rw_wake(l);
    }
    return ETIMEDOUT;
}

int pthread_rwlock_rdlock(pthread_rwlock_t *l) {
    return rw_take(l, false, false, NULL);
}

int pthread_rwlock_wrlock(pthread_rwlock_t *l) {
    return rw_take(l, true, false, NULL);
}

int pthread_rwlock_tryrdlock(pthread_rwlock_t *l) {
    return rw_take(l, false, true, NULL);
}

int pthread_rwlock_trywrlock(pthread_rwlock_t *l) {
    return rw_take(l, true, true, NULL);
}

int pthread_rwlock_timedrdlock(pthread_rwlock_t *l, const struct timespec *abstime) {
    return rw_take(l, false, false, abstime);
}

int pthread_rwlock_timedwrlock(pthread_rwlock_t *l, const struct timespec *abstime) {
    return rw_take(l, true, false, abstime);
}

int pthread_rwlock_unlock(pthread_rwlock_t *l) {
    uint32_t s = __atomic_load_n(&l->state, __ATOMIC_RELAXED);
    uint32_t n;
    do {
        if (s == 0 || s == LEGACY_FREE) {
            return EPERM;
        }
        n = s == RW_WRITER ? 0 : s - 1;
    } while (!__atomic_compare_exchange_n(&l->state, &s, n, false, __ATOMIC_SEQ_CST, __ATOMIC_RELAXED));
    if (n == 0) {
        rw_wake(l);
    }
    return 0;
}

int pthread_rwlock_destroy(pthread_rwlock_t *l) {
    uint32_t s = l->state;
    return s != 0 && s != LEGACY_FREE ? EBUSY : 0;
}

/* BARRIERS: THE LAST TO ARRIVE STARTS THE NEXT ROUND */

int pthread_barrier_init(pthread_barrier_t *b, const void *attr, unsigned count) {
    (void)attr;
    if (count == 0) {
        return EINVAL;
    }
    memset(b, 0, sizeof(*b));
    b->count = count;
    return 0;
}

int pthread_barrier_wait(pthread_barrier_t *b) {
    int r = 0;
    __atomic_fetch_add(&b->inside, 1, __ATOMIC_RELAXED);
    uint32_t round = __atomic_load_n(&b->round, __ATOMIC_ACQUIRE);
    if (__atomic_add_fetch(&b->waiting, 1, __ATOMIC_ACQ_REL) == b->count) {
        __atomic_store_n(&b->waiting, 0, __ATOMIC_RELAXED);
        __atomic_store_n(&b->round, round + 1, __ATOMIC_RELEASE);
        zdos_futex_wake(&b->round, INT32_MAX);
        r = PTHREAD_BARRIER_SERIAL_THREAD;
    } else {
        while (__atomic_load_n(&b->round, __ATOMIC_ACQUIRE) == round) {
            zdos_futex_wait(&b->round, round, -1);
        }
    }
    __atomic_fetch_sub(&b->inside, 1, __ATOMIC_RELEASE);
    return r;
}

int pthread_barrier_destroy(pthread_barrier_t *b) {
    while (__atomic_load_n(&b->inside, __ATOMIC_ACQUIRE) != 0) { /* the last round's still leaving */
        sched_yield();
    }
    return 0;
}

/* SPIN LOCKS */

ZDOS_WEAK int pthread_spin_init(pthread_spinlock_t *l, int shared) {
    (void)shared;
    *l = 0;
    return 0;
}

ZDOS_WEAK int pthread_spin_destroy(pthread_spinlock_t *l) {
    (void)l;
    return 0;
}

ZDOS_WEAK int pthread_spin_lock(pthread_spinlock_t *l) {
    for (unsigned spins = 0; __atomic_exchange_n(l, 1, __ATOMIC_ACQUIRE) != 0;) {
        while (__atomic_load_n(l, __ATOMIC_RELAXED) != 0) {
            /* the holder may be waiting for this CPU: */
            if (++spins % 1024 == 0) {
                sched_yield();
            }
#if defined(__i386__) || defined(__x86_64__)
            __builtin_ia32_pause();
#elif defined(__aarch64__)
            __asm__ volatile("yield");
#elif defined(__riscv)
            __asm__ volatile(".4byte 0x0100000f"); /* pause (Zihintpause) */
#endif
        }
    }
    return 0;
}

ZDOS_WEAK int pthread_spin_trylock(pthread_spinlock_t *l) {
    return __atomic_exchange_n(l, 1, __ATOMIC_ACQUIRE) == 0 ? 0 : EBUSY;
}

ZDOS_WEAK int pthread_spin_unlock(pthread_spinlock_t *l) {
    __atomic_store_n(l, 0, __ATOMIC_RELEASE);
    return 0;
}

/* SEMAPHORES: the value is the futex word, SEM_SLEEPERS set while
   someone sleeps on it; a post then clears it and wakes them all
   (sem_t stays 4 bytes) */

#define SEM_SLEEPERS 0x80000000u

int sem_init(sem_t *s, int shared, unsigned value) {
    (void)shared;
    if (value > SEM_VALUE_MAX) {
        return fail(EINVAL);
    }
    s->value = value;
    return 0;
}

int sem_destroy(sem_t *s) {
    (void)s;
    return 0;
}

static int sem_take(sem_t *s, bool try_only, const struct timespec *at) {
    if (!valid_time(at)) {
        return fail(EINVAL);
    }
    for (;;) {
        uint32_t v = __atomic_load_n(&s->value, __ATOMIC_RELAXED);
        if ((v & ~SEM_SLEEPERS) > 0) {
            if (__atomic_compare_exchange_n(&s->value, &v, v - 1, false, __ATOMIC_ACQUIRE, __ATOMIC_RELAXED)) {
                return 0;
            }
            continue;
        }
        if (try_only) {
            return fail(EAGAIN);
        }
        int32_t ms = -1;
        if (at != NULL && (ms = zdos_ms_until(CLOCK_REALTIME, at)) == 0) {
            return fail(ETIMEDOUT);
        }
        if (v == 0 && !__atomic_compare_exchange_n(&s->value, &v, SEM_SLEEPERS, false, __ATOMIC_RELAXED,
                                                   __ATOMIC_RELAXED)) {
            continue;
        }
        if (zdos_futex_wait(&s->value, SEM_SLEEPERS, ms) == ZDOS_ERROR_INTERRUPTED) {
            return fail(EINTR);
        }
    }
}

int sem_wait(sem_t *s) {
    return sem_take(s, false, NULL);
}

int sem_trywait(sem_t *s) {
    return sem_take(s, true, NULL);
}

int sem_timedwait(sem_t *s, const struct timespec *abstime) {
    return sem_take(s, false, abstime);
}

int sem_post(sem_t *s) {
    uint32_t v = __atomic_load_n(&s->value, __ATOMIC_RELAXED);
    do {
        if ((v & ~SEM_SLEEPERS) >= SEM_VALUE_MAX) {
            return fail(EOVERFLOW);
        }
    } while (!__atomic_compare_exchange_n(&s->value, &v, (v & ~SEM_SLEEPERS) + 1, false, __ATOMIC_RELEASE,
                                          __ATOMIC_RELAXED));
    if (v & SEM_SLEEPERS) {
        zdos_futex_wake(&s->value, INT32_MAX);
    }
    return 0;
}

int sem_getvalue(sem_t *s, int *value) {
    *value = (int)(__atomic_load_n(&s->value, __ATOMIC_RELAXED) & ~SEM_SLEEPERS);
    return 0;
}

/* Named ones: the program's own list. Unlinked, a name is gone for
   sem_open; its semaphore lasts until the last sem_close. */
struct named_sem {
    sem_t sem; /* first: sem_close's pointer is the record's */
    struct named_sem *next;
    unsigned opens;
    bool unlinked;
    char name[];
};
static struct named_sem *named_sems;

static struct named_sem *named_find(const char *name) {
    for (struct named_sem *n = named_sems; n != NULL; n = n->next) {
        if (!n->unlinked && strcmp(n->name, name) == 0) {
            return n;
        }
    }
    return NULL;
}

static void named_drop(struct named_sem *n) {
    for (struct named_sem **p = &named_sems; *p != NULL; p = &(*p)->next) {
        if (*p == n) {
            *p = n->next;
            free(n);
            return;
        }
    }
}

ZDOS_WEAK sem_t *sem_open(const char *name, int flags, ...) {
    if (name == NULL || name[0] == '\0') {
        errno = EINVAL;
        return SEM_FAILED;
    }
    unsigned value = 0;
    if (flags & O_CREAT) {
        va_list ap;
        va_start(ap, flags);
        (void)va_arg(ap, int); /* the mode */
        value = va_arg(ap, unsigned);
        va_end(ap);
        if (value > SEM_VALUE_MAX) {
            errno = EINVAL;
            return SEM_FAILED;
        }
    }
    zdos_init_lock_take();
    struct named_sem *n = named_find(name);
    int e = 0;
    if (n != NULL && (flags & O_CREAT) && (flags & O_EXCL)) {
        e = EEXIST;
    } else if (n == NULL && !(flags & O_CREAT)) {
        e = ENOENT;
    } else if (n == NULL) {
        size_t len = strlen(name);
        n = malloc(sizeof(*n) + len + 1);
        if (n == NULL) {
            e = ENOMEM;
        } else {
            sem_init(&n->sem, 1, value);
            n->opens = 0;
            n->unlinked = false;
            memcpy(n->name, name, len + 1);
            n->next = named_sems;
            named_sems = n;
        }
    }
    if (e == 0) {
        n->opens++;
    }
    zdos_init_lock_give();
    if (e != 0) {
        errno = e;
        return SEM_FAILED;
    }
    return &n->sem;
}

ZDOS_WEAK int sem_close(sem_t *s) {
    zdos_init_lock_take();
    struct named_sem *n = named_sems;
    while (n != NULL && &n->sem != s) {
        n = n->next;
    }
    if (n != NULL && --n->opens == 0 && n->unlinked) {
        named_drop(n);
    }
    zdos_init_lock_give();
    return n != NULL ? 0 : fail(EINVAL);
}

ZDOS_WEAK int sem_unlink(const char *name) {
    zdos_init_lock_take();
    struct named_sem *n = name != NULL ? named_find(name) : NULL;
    if (n != NULL) {
        n->unlinked = true;
        if (n->opens == 0) {
            named_drop(n);
        }
    }
    zdos_init_lock_give();
    return n != NULL ? 0 : fail(ENOENT);
}

/* SCHEDULING: FIXED PRIORITIES 0-31 (HIGHER FIRST), FIFO OR ROUND ROBIN */

int sched_yield(void) {
    if (zdos != NULL) {
        zdos->tasks->yield();
    }
    return 0;
}

int sched_get_priority_min(int policy) {
    (void)policy;
    return 0;
}

int sched_get_priority_max(int policy) {
    (void)policy;
    return 31;
}

int sched_setparam(pid_t pid, const struct sched_param *p) {
    uint32_t id = pid == 0 ? zdos->tasks->id() : (uint32_t)pid;
    if (p->sched_priority < 0 || p->sched_priority > 31) {
        return fail(EINVAL);
    }
    return zdos->tasks->set_priority(id, (uint32_t)p->sched_priority) ? 0 : fail(ESRCH);
}

int sched_getparam(pid_t pid, struct sched_param *p) {
    uint32_t id = pid == 0 ? zdos->tasks->id() : (uint32_t)pid;
    int32_t prio = zdos->tasks->priority(id);
    if (prio < 0) {
        return fail(ESRCH);
    }
    p->sched_priority = prio;
    return 0;
}

int sched_setscheduler(pid_t pid, int policy, const struct sched_param *p) {
    int r = set_sched(pid == 0 ? zdos->tasks->id() : (uint32_t)pid, policy, p);
    return r == 0 ? 0 : fail(r);
}

int sched_getscheduler(pid_t pid) {
    int p = get_policy(pid == 0 ? zdos->tasks->id() : (uint32_t)pid);
    return p < 0 ? fail(ESRCH) : p;
}

int sched_setattr(pid_t pid, struct sched_attr *attr, unsigned int flags) {
    (void)flags;
    if (attr == NULL) {
        return fail(EINVAL);
    }
    uint32_t id = pid == 0 ? zdos->tasks->id() : (uint32_t)pid;
    if (attr->sched_policy != SCHED_DEADLINE) {
        struct sched_param p = {(int)attr->sched_priority};
        int r = set_sched(id, (int)attr->sched_policy, &p);
        return r == 0 ? 0 : fail(r);
    }
    if (zdos->tasks->set_deadline == NULL) {
        return fail(ENOSYS);
    }
    if (!zdos->tasks->set_deadline(id, attr->sched_runtime, attr->sched_deadline, attr->sched_period)) {
        int e = zdos_errno_from_last_error();
        return fail(e == EAGAIN ? EBUSY : e);
    }
    return 0;
}

int sched_getattr(pid_t pid, struct sched_attr *attr, unsigned int size, unsigned int flags) {
    (void)flags;
    if (attr == NULL || size < sizeof(struct sched_attr)) {
        return fail(EINVAL);
    }
    uint32_t id = pid == 0 ? zdos->tasks->id() : (uint32_t)pid;
    int p = get_policy(id);
    if (p < 0) {
        return fail(ESRCH);
    }
    memset(attr, 0, sizeof(*attr));
    attr->size = sizeof(*attr);
    attr->sched_policy = (unsigned int)p;
    zdos_deadline_setting d;
    if (p == SCHED_DEADLINE && zdos->tasks->deadline != NULL && zdos->tasks->deadline(id, &d)) {
        attr->sched_runtime = d.runtime;
        attr->sched_deadline = d.deadline;
        attr->sched_period = d.period;
    } else {
        attr->sched_priority = (unsigned int)zdos->tasks->priority(id);
    }
    return 0;
}

/* POLL AND SELECT */

int32_t zdos_fd_poll_handle(int fd); /* zdos_fs.c */

static bool tty_pending(void); /* TERMINALS */

int poll(struct pollfd *fds, nfds_t n, int timeout) {
    if (zdos == NULL) {
        return fail(ENOSYS);
    }
    zdos_poll_fd *k = malloc(sizeof(*k) * (n + 1));
    int *at = malloc(sizeof(int) * (n + 1));
    if (k == NULL || at == NULL) {
        free(k);
        free(at);
        return fail(ENOMEM);
    }
    int ready = 0;
    uint32_t count = 0;
    for (nfds_t i = 0; i < n; i++) {
        fds[i].revents = 0;
        if (fds[i].fd < 0) {
            continue;
        }
        int32_t h = zdos_fd_poll_handle(fds[i].fd);
        if (h == -100) {
            fds[i].revents = POLLNVAL;
            ready++;
        } else if (h == ZDOS_POLL_STDIN && (fds[i].events & POLLIN) && tty_pending()) {
            // a key's bytes not read yet (the rest of ESC [ A):
            fds[i].revents = POLLIN;
            ready++;
        } else if (h == -3) {
            fds[i].revents = fds[i].events & (POLLIN | POLLOUT);
            if (fds[i].revents) {
                ready++;
            }
        } else {
            k[count] = (zdos_poll_fd){h, (uint16_t)fds[i].events, 0};
            at[count++] = (int)i;
        }
    }
    if (count > 0) {
        int32_t r = zdos->files->poll(k, count, ready > 0 ? 0 : timeout);
        if (r < 0) {
            free(k);
            free(at);
            return fail_last();
        }
        for (uint32_t j = 0; j < count; j++) {
            fds[at[j]].revents = (short)k[j].revents;
            if (k[j].revents) {
                ready++;
            }
        }
    } else if (ready == 0 && timeout != 0) {
        // Nothing to look at: a sleep
        uint32_t left = zdos->time->nap(timeout < 0 ? 0xFFFFFFFFu : (uint32_t)timeout);
        if (left != 0) {
            free(k);
            free(at);
            return fail(EINTR);
        }
    }
    free(k);
    free(at);
    return ready;
}

/* Weak: a Win32 program linking WS2.ZDL's stubs gets Windows' (same names) */
#ifndef ZDOS_WS2_NAME
#define ZDOS_WS2_NAME __attribute__((weak))
#endif

ZDOS_WS2_NAME int select(int nfds, fd_set *rd, fd_set *wr, fd_set *ex, struct timeval *tv) {
    if (nfds < 0 || nfds > FD_SETSIZE) {
        return fail(EINVAL);
    }
    struct pollfd p[FD_SETSIZE];
    int n = 0;
    for (int fd = 0; fd < nfds; fd++) {
        short ev = 0;
        if (rd != NULL && FD_ISSET(fd, rd)) {
            ev |= POLLIN;
        }
        if (wr != NULL && FD_ISSET(fd, wr)) {
            ev |= POLLOUT;
        }
        if (ex != NULL && FD_ISSET(fd, ex)) {
            ev |= POLLPRI;
        }
        if (ev != 0) {
            p[n++] = (struct pollfd){fd, ev, 0};
        }
    }
    int timeout = tv == NULL ? -1 : (int)(tv->tv_sec * 1000 + (tv->tv_usec + 999) / 1000);
    int r = poll(p, (nfds_t)n, timeout);
    if (r < 0) {
        return -1;
    }
    if (rd != NULL) {
        FD_ZERO(rd);
    }
    if (wr != NULL) {
        FD_ZERO(wr);
    }
    if (ex != NULL) {
        FD_ZERO(ex);
    }
    int bits = 0;
    for (int i = 0; i < n; i++) {
        short re = p[i].revents;
        if (re & POLLNVAL) {
            return fail(EBADF);
        }
        if (rd != NULL && (re & (POLLIN | POLLHUP | POLLERR))) {
            FD_SET(p[i].fd, rd);
            bits++;
        }
        if (wr != NULL && (re & (POLLOUT | POLLERR))) {
            FD_SET(p[i].fd, wr);
            bits++;
        }
    }
    if (tv != NULL) {
        tv->tv_sec = 0;
        tv->tv_usec = 0;
    }
    return bits;
}

/* The mask is set around the wait, not with it in one step */
ZDOS_WEAK int ppoll(struct pollfd *fds, nfds_t n, const struct timespec *timeout, const sigset_t *sigmask) {
    int ms = -1;
    if (timeout != NULL) {
        if (timeout->tv_sec < 0 || timeout->tv_nsec < 0 || timeout->tv_nsec >= 1000000000L) {
            return fail(EINVAL);
        }
        uint64_t m = (uint64_t)timeout->tv_sec * 1000 + ((uint64_t)timeout->tv_nsec + 999999) / 1000000;
        ms = m > INT_MAX ? INT_MAX : (int)m;
    }
    sigset_t old;
    if (sigmask != NULL) {
        sigprocmask(SIG_SETMASK, sigmask, &old);
    }
    int r = poll(fds, n, ms);
    int e = errno;
    if (sigmask != NULL) {
        sigprocmask(SIG_SETMASK, &old, NULL);
    }
    errno = e;
    return r;
}

ZDOS_WEAK int pselect(int nfds, fd_set *rd, fd_set *wr, fd_set *ex, const struct timespec *timeout,
                      const uint64_t *sigmask) {
    struct timeval tv, *tvp = NULL;
    if (timeout != NULL) {
        if (timeout->tv_sec < 0 || timeout->tv_nsec < 0 || timeout->tv_nsec >= 1000000000L) {
            return fail(EINVAL);
        }
        tv.tv_sec = timeout->tv_sec;
        tv.tv_usec = (suseconds_t)((timeout->tv_nsec + 999) / 1000);
        tvp = &tv;
    }
    sigset_t old;
    if (sigmask != NULL) {
        sigprocmask(SIG_SETMASK, sigmask, &old);
    }
    int r = select(nfds, rd, wr, ex, tvp);
    int e = errno;
    if (sigmask != NULL) {
        sigprocmask(SIG_SETMASK, &old, NULL);
    }
    errno = e;
    return r;
}

/* TERMINALS
   One terminal: the keyboard and the screen. ICANON on (the default):
   stdin reads lines with zdos_fs.c's line editor. Off: keys as bytes, as a
   terminal sends them (arrows as ESC [ A ..., Enter as CR, or NL with
   ICRNL, Backspace as DEL), at least VMIN of them, with VTIME tenths of a
   second between them; ECHO shows the printable ones. ISIG off: Ctrl+C is
   a key (byte 3). */

static struct termios tty = {
    .c_iflag = ICRNL,
    .c_oflag = OPOST | ONLCR,
    .c_cflag = CS8 | CREAD,
    .c_lflag = ICANON | ECHO | ECHOE | ISIG | IEXTEN,
    .c_cc = {[VINTR] = 3, [VEOF] = 4, [VERASE] = 127, [VKILL] = 21, [VMIN] = 1, [VTIME] = 0},
};

static unsigned char key_bytes[8];
static size_t key_len, key_pos;

static bool tty_pending(void) {
    return !(tty.c_lflag & ICANON) && key_pos < key_len;
}

static bool is_tty(int fd) {
    return isatty(fd) != 0;
}

/* COM PORTS (/dev/ttyS0 ...: COM1 ...; /dev/ttyUSB0 ...): raw lines, their settings ZDOS's
   (files->serial); the termios fields that count map to them */
int32_t zdos_fd_poll_handle(int fd); /* zdos_fs.c */

static const struct { speed_t code; uint32_t baud; } com_speeds[] = {
    {B50, 50}, {B75, 75}, {B110, 110}, {B134, 134}, {B150, 150}, {B200, 200}, {B300, 300}, {B600, 600},
    {B1200, 1200}, {B1800, 1800}, {B2400, 2400}, {B4800, 4800}, {B9600, 9600}, {B19200, 19200},
    {B38400, 38400}, {B57600, 57600}, {B115200, 115200}, {B230400, 230400}, {B460800, 460800},
    {B921600, 921600},
};

/* The port's handle, its settings in c; -1 if fd isn't a port */
static int32_t com_handle(int fd, zdos_serial_config *c) {
    if (zdos == NULL || zdos->files->serial == NULL) {
        return -1;
    }
    int32_t h = zdos_fd_poll_handle(fd);
    if (h < 0) {
        return -1;
    }
    c->size = sizeof *c;
    return zdos->files->serial(h, ZDOS_SERIAL_GET, c) ? h : -1;
}

static void com_to_termios(const zdos_serial_config *c, struct termios *t) {
    memset(t, 0, sizeof *t);
    t->c_cflag = CREAD | CLOCAL;
    for (size_t k = 0; k < sizeof com_speeds / sizeof com_speeds[0]; k++) {
        if (com_speeds[k].baud == c->baud) {
            t->c_cflag |= com_speeds[k].code;
        }
    }
    static const tcflag_t sizes[] = {CS5, CS6, CS7, CS8};
    t->c_cflag |= sizes[(c->data_bits >= 5 && c->data_bits <= 8 ? c->data_bits : 8) - 5];
    if (c->parity != 0) {
        t->c_cflag |= PARENB | (c->parity == 1 ? PARODD : 0);
    }
    if (c->stop_bits >= 2) {
        t->c_cflag |= CSTOPB;
    }
    /* VMIN 1, VTIME 0 (the default): a read waits for a byte, then
       returns what is there; VTIME: tenths of a second */
    t->c_cc[VMIN] = c->read_any ? 1 : 0;
    t->c_cc[VTIME] = (cc_t)(c->read_total_ms > 0 ? c->read_total_ms / 100 : c->read_interval_ms > 0 ? c->read_interval_ms / 100 : 0);
    if (!c->read_any && c->read_total_ms < 0 && c->read_interval_ms < 0) {
        t->c_cc[VMIN] = 255;
    }
}

static int com_from_termios(int32_t h, zdos_serial_config *c, const struct termios *t) {
    speed_t code = t->c_cflag & CBAUD;
    for (size_t k = 0; k < sizeof com_speeds / sizeof com_speeds[0]; k++) {
        if (com_speeds[k].code == code) {
            c->baud = com_speeds[k].baud;
        }
    }
    c->data_bits = (uint8_t)(5 + ((t->c_cflag & CSIZE) >> 4));
    c->parity = (t->c_cflag & PARENB) ? ((t->c_cflag & PARODD) ? 1 : 2) : 0;
    c->stop_bits = (t->c_cflag & CSTOPB) ? 2 : 1;
    cc_t vmin = t->c_cc[VMIN], vtime = t->c_cc[VTIME];
    /* POSIX's four cases */
    if (vmin == 0 && vtime == 0) {
        c->read_total_ms = 0, c->read_interval_ms = -1, c->read_any = 0;
    } else if (vmin == 0) {
        c->read_total_ms = vtime * 100, c->read_interval_ms = -1, c->read_any = 1;
    } else if (vtime == 0) {
        c->read_total_ms = -1, c->read_interval_ms = -1, c->read_any = 1;
    } else {
        c->read_total_ms = -1, c->read_interval_ms = vtime * 100, c->read_any = 0;
    }
    if (code == B0) {
        c->lines &= ~3u; /* hang up: DTR and RTS off */
    }
    c->size = sizeof *c;
    return zdos->files->serial(h, ZDOS_SERIAL_SET, c) ? 0 : fail(EINVAL);
}

int tcgetattr(int fd, struct termios *t) {
    zdos_serial_config c;
    if (com_handle(fd, &c) >= 0) {
        com_to_termios(&c, t);
        return 0;
    }
    if (!is_tty(fd)) {
        return fail(ENOTTY);
    }
    *t = tty;
    return 0;
}

int tcsetattr(int fd, int actions, const struct termios *t) {
    (void)actions;
    zdos_serial_config c;
    int32_t h = com_handle(fd, &c);
    if (h >= 0) {
        return com_from_termios(h, &c, t);
    }
    if (!is_tty(fd)) {
        return fail(ENOTTY);
    }
    bool isig = (tty.c_lflag & ISIG) != 0;
    tty = *t;
    if (((tty.c_lflag & ISIG) != 0) != isig && zdos != NULL) {
        if (tty.c_lflag & ISIG) {
            zdos_signals_sync(); /* Ctrl+C as SIGINT wants it */
        } else {
            zdos->programs->set_ctrl_c(true); /* a key */
        }
    }
    return 0;
}

void cfmakeraw(struct termios *t) {
    t->c_iflag &= ~(tcflag_t)(IGNBRK | BRKINT | PARMRK | ISTRIP | INLCR | IGNCR | ICRNL | IXON);
    t->c_oflag &= ~(tcflag_t)OPOST;
    t->c_lflag &= ~(tcflag_t)(ECHO | ECHONL | ICANON | ISIG | IEXTEN);
    t->c_cflag &= ~(tcflag_t)(CSIZE | PARENB);
    t->c_cflag |= CS8;
    t->c_cc[VMIN] = 1;
    t->c_cc[VTIME] = 0;
}

/* The speed in c_cflag (CBAUD), one for both directions; the
   keyboard's terminal: B38400 */
speed_t cfgetispeed(const struct termios *t) {
    speed_t s = t->c_cflag & CBAUD;
    return s != 0 ? s : B38400;
}

speed_t cfgetospeed(const struct termios *t) {
    return cfgetispeed(t);
}

int cfsetispeed(struct termios *t, speed_t s) {
    if (s & ~(speed_t)CBAUD) {
        return fail(EINVAL);
    }
    t->c_cflag = (t->c_cflag & ~(tcflag_t)CBAUD) | s;
    return 0;
}

int cfsetospeed(struct termios *t, speed_t s) {
    return cfsetispeed(t, s);
}

int tcflush(int fd, int queue) {
    zdos_serial_config c;
    int32_t h = com_handle(fd, &c);
    if (h >= 0) {
        if (queue == TCIFLUSH || queue == TCIOFLUSH) {
            zdos->files->serial(h, ZDOS_SERIAL_PURGE_RX, NULL);
        }
        if (queue == TCOFLUSH || queue == TCIOFLUSH) {
            zdos->files->serial(h, ZDOS_SERIAL_PURGE_TX, NULL);
        }
        return 0;
    }
    if (!is_tty(fd)) {
        return fail(ENOTTY);
    }
    key_len = key_pos = 0;
    zdos_key k;
    while (zdos != NULL && zdos->console->poll_key(&k)) {
        /* dropped */
    }
    return 0;
}

/* A port: until what was written has gone into the chip */
int tcdrain(int fd) {
    zdos_serial_config c;
    if (com_handle(fd, &c) >= 0) {
        while (c.tx_waiting > 0 && com_handle(fd, &c) >= 0) {
            zdos->time->sleep(1);
        }
        return 0;
    }
    return is_tty(fd) ? 0 : fail(ENOTTY);
}

/* A port: a break of a quarter second (duration 0, as Linux) */
int tcsendbreak(int fd, int duration) {
    zdos_serial_config c;
    int32_t h = com_handle(fd, &c);
    if (h >= 0) {
        zdos->files->serial(h, ZDOS_SERIAL_BREAK_ON, NULL);
        zdos->time->sleep(duration > 0 ? (uint32_t)duration * 250 : 250);
        zdos->files->serial(h, ZDOS_SERIAL_BREAK_OFF, NULL);
        return 0;
    }
    return is_tty(fd) ? 0 : fail(ENOTTY);
}

int tcflow(int fd, int action) {
    if (action < TCOOFF || action > TCION) {
        return fail(EINVAL);
    }
    zdos_serial_config c;
    return com_handle(fd, &c) >= 0 || is_tty(fd) ? 0 : fail(ENOTTY);
}

int ioctl(int fd, unsigned long request, ...) {
    va_list ap;
    va_start(ap, request);
    void *arg = va_arg(ap, void *);
    va_end(ap);
    if (request == TIOCGWINSZ) {
        if (!is_tty(fd) || zdos == NULL) {
            return fail(ENOTTY);
        }
        zdos_pos size = zdos->console->screen_size();
        struct winsize *w = arg;
        w->ws_row = (unsigned short)size.row;
        w->ws_col = (unsigned short)size.col;
        w->ws_xpixel = 0;
        w->ws_ypixel = 0;
        return 0;
    }
    zdos_serial_config c;
    int32_t h = com_handle(fd, &c);
    if (h >= 0 && request == FIONREAD) {
        *(int *)arg = (int)c.rx_waiting;
        return 0;
    }
    if (h >= 0 && (request == TIOCMGET || request == TIOCMSET || request == TIOCMBIS || request == TIOCMBIC)) {
        /* ZDOS's lines: DTR 1, RTS 2, CTS 0x10, DSR 0x20, RI 0x40, DCD 0x80 */
        if (request == TIOCMGET) {
            int m = 0;
            m |= (c.lines & 1) ? TIOCM_DTR : 0;
            m |= (c.lines & 2) ? TIOCM_RTS : 0;
            m |= (c.lines & 0x10) ? TIOCM_CTS : 0;
            m |= (c.lines & 0x20) ? TIOCM_DSR : 0;
            m |= (c.lines & 0x40) ? TIOCM_RI : 0;
            m |= (c.lines & 0x80) ? TIOCM_CD : 0;
            *(int *)arg = m;
            return 0;
        }
        int m = *(int *)arg;
        uint32_t want = (m & TIOCM_DTR ? 1u : 0u) | (m & TIOCM_RTS ? 2u : 0u);
        uint32_t now = c.lines & 3;
        c.lines = request == TIOCMSET ? want : request == TIOCMBIS ? (now | want) : (now & ~want);
        c.size = sizeof c;
        return zdos->files->serial(h, ZDOS_SERIAL_SET, &c) ? 0 : fail(EINVAL);
    }
    if (request == FIONREAD) {
        *(int *)arg = (int)(key_len - key_pos);
        return 0;
    }
    return fail(EINVAL);
}

extern int zdos_tty_app_cursor; /* zdos_fs.c */

// A key as a terminal sends it, into key_bytes
static void key_to_bytes(zdos_key k) {
    key_len = key_pos = 0;
    static const char *const seq[] = {
        [ZDOS_SCAN_UP] = "\x1b[A", [ZDOS_SCAN_DOWN] = "\x1b[B", [ZDOS_SCAN_RIGHT] = "\x1b[C",
        [ZDOS_SCAN_LEFT] = "\x1b[D", [ZDOS_SCAN_HOME] = "\x1b[H", [ZDOS_SCAN_END] = "\x1b[F",
        [ZDOS_SCAN_INSERT] = "\x1b[2~", [ZDOS_SCAN_DELETE] = "\x1b[3~", [ZDOS_SCAN_PAGE_UP] = "\x1b[5~",
        [ZDOS_SCAN_PAGE_DOWN] = "\x1b[6~", [ZDOS_SCAN_F1] = "\x1bOP", [ZDOS_SCAN_F1 + 1] = "\x1bOQ",
        [ZDOS_SCAN_F1 + 2] = "\x1bOR", [ZDOS_SCAN_F1 + 3] = "\x1bOS",
    };
    /* after DECCKM (zdos_fs.c): arrows, Home and End as ESC O x */
    static const char app[] = {
        [ZDOS_SCAN_UP] = 'A', [ZDOS_SCAN_DOWN] = 'B', [ZDOS_SCAN_RIGHT] = 'C',
        [ZDOS_SCAN_LEFT] = 'D', [ZDOS_SCAN_HOME] = 'H', [ZDOS_SCAN_END] = 'F',
    };
    uint32_t c = k.char_;
    if (c == 0) {
        if (k.scan == ZDOS_SCAN_ESC) {
            key_bytes[key_len++] = 0x1b;
        } else if (zdos_tty_app_cursor && k.scan < sizeof(app) && app[k.scan] != 0) {
            key_bytes[key_len++] = 0x1b;
            key_bytes[key_len++] = 'O';
            key_bytes[key_len++] = (unsigned char)app[k.scan];
        } else if (k.scan < sizeof(seq) / sizeof(seq[0]) && seq[k.scan] != NULL) {
            for (const char *s = seq[k.scan]; *s; s++) {
                key_bytes[key_len++] = (unsigned char)*s;
            }
        }
        return;
    }
    if (c == '\r' && (tty.c_iflag & ICRNL)) {
        c = '\n';
    } else if (c == 8) {
        c = 127; /* Backspace */
    }
    if (c < 0x80) {
        key_bytes[key_len++] = (unsigned char)c;
    } else if (c < 0x800) {
        key_bytes[key_len++] = (unsigned char)(0xC0 | (c >> 6));
        key_bytes[key_len++] = (unsigned char)(0x80 | (c & 0x3F));
    } else {
        key_bytes[key_len++] = (unsigned char)(0xE0 | (c >> 12));
        key_bytes[key_len++] = (unsigned char)(0x80 | ((c >> 6) & 0x3F));
        key_bytes[key_len++] = (unsigned char)(0x80 | (c & 0x3F));
    }
    if ((tty.c_lflag & ECHO) && c >= 0x20 && c != 127) {
        zdos->console->print((const char *)key_bytes, key_len);
    }
}

// Waits up to ms (-1: no limit) for a key; false if none came
static bool next_key(int32_t ms) {
    zdos_key k;
    if (ms < 0) {
        k = zdos->console->read_key();
    } else {
        zdos_poll_fd p = {ZDOS_POLL_STDIN, ZDOS_POLLIN, 0};
        if (zdos->files->poll(&p, 1, ms) <= 0 || !zdos->console->poll_key(&k)) {
            return false;
        }
    }
    key_to_bytes(k);
    return true;
}

static ssize_t tty_read(void *buf, size_t count) {
    if (tty.c_lflag & ICANON) {
        return -2;
    }
    unsigned char *out = buf;
    size_t vmin = tty.c_cc[VMIN];
    int32_t vtime = (int32_t)tty.c_cc[VTIME] * 100;
    size_t n = 0;
    while (n < count) {
        if (key_pos < key_len) {
            out[n++] = key_bytes[key_pos++];
            continue;
        }
        if (n > 0 && n >= vmin) {
            break;
        }
        int32_t wait = -1;
        if (vmin == 0) {
            wait = vtime; /* 0: only what is there */
        } else if (n > 0 && vtime > 0) {
            wait = vtime; /* between bytes */
        }
        if (!next_key(wait)) {
            break;
        }
    }
    return (ssize_t)n;
}

// What zdos_fs.c and zdos_libc.c call through hooks (set before main)
__attribute__((constructor)) static void posix_hooks(void) {
    zdos_tty_read_hook = tty_read;
    zdos_vfork_exit_hook = vfork_exited;
}
