/* SPDX-License-Identifier: Apache-2.0 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

static int outside_git(char path[PATH_MAX])
{
    char marker[PATH_MAX];
    struct stat st;
    for (;;) {
        char *slash = strrchr(path, '/');
        if (!strcmp(slash + 1, ".git")) return 0;
        int n = snprintf(marker, sizeof marker, "%s/.git", path);
        if (n < 0 || (size_t)n >= sizeof marker ||
            lstat(marker, &st) == 0 || (errno != ENOENT && errno != ENOTDIR))
            return 0;
        if (slash == path) {
            if (!path[1]) return 1;
            path[1] = '\0';
        } else {
            *slash = '\0';
        }
    }
}

static int private_file(const struct stat *st)
{
    return S_ISREG(st->st_mode) && st->st_uid == geteuid() &&
           (st->st_mode & 077) == 0 && st->st_nlink == 1;
}

/* SQLite can create -wal/-shm even during a read-only open. Version 2 in
 * either of the two SQLite header format bytes indicates WAL. Probe before
 * SQLite opens the file and do not use a no-lock/immutable SQLite connection.
 * Closing an independently opened descriptor in this process would release
 * POSIX locks owned by other SQLite connections in this process. A child
 * does the read, using only async-signal-safe operations after fork. */
static int reject_wal(const char *path)
{
    static const unsigned char magic[16] = "SQLite format 3";
    pid_t child = fork();
    if (child < 0) return -1;
    if (child == 0) {
        unsigned char header[20];
        int fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK);
        if (fd < 0) _exit(1);
        ssize_t n;
        do { n = pread(fd, header, sizeof header, 0); } while (n < 0 && errno == EINTR);
        if (n < 0) _exit(1);
        if (n == sizeof header && (header[18] == 2 || header[19] == 2)) {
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
        case 0: return 1;
        case 2: return -2;
        default: return -1;
    }
}

/* The containing directory and its ancestors must be trusted and stable.
 * Do not change the caller's process-global umask. SQLite's Unix VFS derives
 * rollback journal permissions from the pre-reserved owner-only main file. */
int market_storage_private_path(const char *path, char *out, size_t capacity,
                                int create)
{
    char absolute[PATH_MAX], parent[PATH_MAX], check[PATH_MAX], side[PATH_MAX];
    struct stat st;
    int n;

    if (!*path) return 0;
    if (*path == '/') {
        n = snprintf(absolute, sizeof absolute, "%s", path);
    } else {
        if (!getcwd(parent, sizeof parent)) return -1;
        n = snprintf(absolute, sizeof absolute, "%s/%s", parent, path);
    }
    if (n < 0 || (size_t)n >= sizeof absolute) return 0;
    char *name = strrchr(absolute, '/') + 1;
    if (!*name || !strcmp(name, ".") || !strcmp(name, "..") ||
        !strcmp(name, ".git")) return 0;
    if (name == absolute + 1) {
        strcpy(check, "/");
    } else {
        memcpy(check, absolute, (size_t)(name - absolute - 1));
        check[name - absolute - 1] = '\0';
    }
    if (!realpath(check, parent)) return -1;
    if (!outside_git(check)) return 0;
    strcpy(check, parent);
    if (!outside_git(check)) return 0;
    if (stat(parent, &st) < 0) return -1;
    if (!S_ISDIR(st.st_mode) || st.st_uid != geteuid() ||
        (st.st_mode & 077) != 0 || (st.st_mode & 0700) != 0700) return 0;

    /* Do not allow a symlink in the final component, even if it points out
     * of Git. Check sidecars before letting SQLite open anything. */
    n = snprintf(out, capacity, "%s/%s", parent, name);
    if (n < 0 || (size_t)n >= capacity) return 0;
    const char *suffixes[] = {"-journal", "-wal", "-shm"};
    int journal = 0;
    for (size_t i = 0; i < sizeof suffixes / sizeof *suffixes; ++i) {
        n = snprintf(side, sizeof side, "%s%s", out, suffixes[i]);
        if (n < 0 || (size_t)n >= sizeof side) return 0;
        if (lstat(side, &st) == 0) {
            if (i != 0 || !private_file(&st)) return 0;
            journal = 1;
        } else if (errno != ENOENT) {
            return -1;
        }
    }

    if (lstat(out, &st) == 0) {
        if (!private_file(&st)) return 0;
        return reject_wal(out);
    }
    if (errno != ENOENT || !create) return -1;
    if (journal) return 0;
    int fd = open(out, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return errno == EEXIST ? market_storage_private_path(path, out, capacity, 0) : -1;
    if (fchmod(fd, 0600) < 0) {
        close(fd);
        unlink(out);
        return -1;
    }
    return close(fd) == 0 ? 2 : -1;
}