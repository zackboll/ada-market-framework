/* SPDX-License-Identifier: Apache-2.0 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

_Static_assert(PATH_MAX == 4096 && NAME_MAX == 255, "Ada path bounds must match Linux");

struct metadata { int permissions, owned, single_link; };

/* Missing is only ENOENT. In particular, never hide EACCES or ENOTDIR. */
int market_fs_inspect(const char *path, struct metadata *data)
{
    struct stat st;
    if (lstat(path, &st) < 0) return errno == ENOENT ? 0 : -1;
    data->permissions = st.st_mode & 0777;
    data->owned = st.st_uid == geteuid();
    data->single_link = st.st_nlink == 1;
    return S_ISDIR(st.st_mode) ? 1 : S_ISREG(st.st_mode) ? 2 : S_ISLNK(st.st_mode) ? 3 : 4;
}

int market_fs_canonical(const char *path, char resolved[PATH_MAX])
{
    return realpath(path, resolved) ? 0 : -1;
}

static int status(void) { return errno == EEXIST ? 1 : -1; }

static int finish_directory(const char *path)
{
    /* mkdir/mkdtemp already exclude other users. Restore owner access if
     * the caller's umask removed it, without changing that global setting. */
    if (chmod(path, 0700) == 0) return 0;
    rmdir(path);
    return -1;
}

int market_fs_mkdir(const char *path)
{
    return mkdir(path, 0700) == 0 ? finish_directory(path) : status();
}

int market_fs_temporary(char *name)
{
    return mkdtemp(name) ? finish_directory(name) : status();
}

int market_fs_reserve(const char *path)
{
    int fd = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return status();
    /* Never broaden access beyond owner read/write, even under a restrictive umask. */
    int mode_ok = fchmod(fd, 0600) == 0;
    int close_ok = close(fd) == 0;  /* Linux releases fd even on EINTR. */
    if (mode_ok && close_ok) return 0;
    unlink(path);  /* Only the file just created by this call; best effort. */
    return -1;
}

int market_fs_read_private(const char *path, char *data, size_t capacity)
{
    if (capacity > INT_MAX) return -2;
    int fd;
    do { fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK); }
    while (fd < 0 && errno == EINTR);
    if (fd < 0) return -1;

    struct stat st;
    int result = -1;
    if (fstat(fd, &st) == 0) {
        result = -2;
        if (S_ISREG(st.st_mode) && st.st_uid == geteuid() && st.st_nlink == 1 &&
            !(st.st_mode & 0077) && st.st_size >= 0 && (size_t)st.st_size <= capacity) {
            size_t used = 0;
            char extra;
            for (;;) {
                ssize_t n = read(fd, used < capacity ? data + used : &extra,
                                 used < capacity ? capacity - used : 1);
                if (n < 0 && errno == EINTR) continue;
                if (n < 0) { result = -1; break; }
                if (n == 0) { result = (int)used; break; }
                if (used == capacity) break;  /* One probe byte; refuse overflow. */
                used += (size_t)n;
            }
        }
    }
    if (close(fd) < 0 && result >= 0) return -1;
    return result;
}

int market_fs_rename(const char *source, const char *destination)
{
    return renameat2(AT_FDCWD, source, AT_FDCWD, destination, RENAME_NOREPLACE) == 0 ? 0 : status();
}