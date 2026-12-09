/* SPDX-License-Identifier: Apache-2.0 */
/* Test-only, scoped to the synthetic paths explicitly passed by the oracle. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static void *symbol(const char *name)
{
    void *p = dlsym(RTLD_NEXT, name);
    if (!p) _exit(125);
    return p;
}

int open(const char *path, int flags, ...)
{
    int (*actual)(const char *, int, ...) = symbol("open");
    mode_t mode = 0;
    if ((flags & O_CREAT) || (flags & O_TMPFILE) == O_TMPFILE) {
        va_list args;
        va_start(args, flags);
        mode = va_arg(args, mode_t);
        va_end(args);
    }
    const char *test = getenv("MARKET_TEST_FS_PATH");
    if (test && (flags & O_EXCL) && !strcmp(path, test)) {
        const char *winner = getenv("MARKET_TEST_FS_WINNER");
        if (winner && link(winner, path) == 0 && unlink(winner) == 0) {
            errno = EEXIST;
            return -1;
        }
    }
    return actual(path, flags, mode);
}

int fchmod(int fd, mode_t mode)
{
    int (*actual)(int, mode_t) = symbol("fchmod");
    if (getenv("MARKET_TEST_FS_FCHMOD") && mode == 0600) {
        errno = EIO;
        return -1;
    }
    return actual(fd, mode);
}