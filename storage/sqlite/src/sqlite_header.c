/* SPDX-License-Identifier: Apache-2.0 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <sys/wait.h>
#include <unistd.h>

/* Do not open and close an independent descriptor in the parent: this can
 * release its SQLite POSIX record locks. No Ada or non-async-signal-safe work
 * in the child. _exit releases the descriptor even on the error paths. */
int market_sqlite_check_header(const char *path)
{
    static const unsigned char magic[16] = "SQLite format 3";
    pid_t child = fork();
    if (child < 0) return -1;
    if (child == 0) {
        unsigned char header[20];
        int fd;
        do { fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK); }
        while (fd < 0 && errno == EINTR);
        if (fd < 0) _exit(1);
        size_t used = 0;
        while (used < sizeof header) {
            ssize_t n = pread(fd, header + used, sizeof header - used, (off_t)used);
            if (n < 0 && errno == EINTR) continue;
            if (n < 0) _exit(1);
            if (n == 0) break;
            used += (size_t)n;
        }
        if (used == sizeof header && (header[18] == 2 || header[19] == 2)) {
            size_t i = 0;
            while (i < sizeof magic && header[i] == magic[i]) ++i;
            if (i == sizeof magic) _exit(2);
        }
        _exit(0);
    }
    int status;
    pid_t result;
    do { result = waitpid(child, &status, 0); } while (result < 0 && errno == EINTR);
    if (result != child || !WIFEXITED(status)) return -1;
    switch (WEXITSTATUS(status)) {
        case 0: return 0;
        case 2: return 1;
        default: return -1;
    }
}