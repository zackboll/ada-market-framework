/* SPDX-License-Identifier: Apache-2.0 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <fts.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/file.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

static volatile sig_atomic_t stopping;
static void stop(int signal_number) { (void)signal_number; stopping = 1; }

int marketdata_process_init(void)
{
    struct sigaction action = {.sa_handler = stop};
    sigemptyset(&action.sa_mask);
    umask(077);
    return prctl(PR_SET_DUMPABLE, 0) == 0 &&
        sigaction(SIGTERM, &action, NULL) == 0 &&
        sigaction(SIGINT, &action, NULL) == 0 && signal(SIGPIPE, SIG_IGN) != SIG_ERR;
}

int marketdata_worker_timer(int seconds)
{
    timer_t timer;
    struct sigevent event = {.sigev_notify = SIGEV_SIGNAL, .sigev_signo = SIGKILL};
    struct itimerspec value = {.it_value.tv_sec = seconds};
    return timer_create(CLOCK_MONOTONIC, &event, &timer) == 0 &&
        timer_settime(timer, 0, &value, NULL) == 0;
}

int marketdata_stopping(void) { return stopping; }

int marketdata_lock(const char *path, int inherit)
{
    int fd = open(path, O_RDWR | O_CREAT | O_NOFOLLOW | (inherit ? 0 : O_CLOEXEC), 0600);
    struct stat st;
    if (fd < 0) return -1;
    if (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_nlink == 1 &&
        st.st_uid == geteuid() && (st.st_mode & 0777) == 0600 && flock(fd, LOCK_EX | LOCK_NB) == 0)
        return fd;
    close(fd);
    return -1;
}

/* Only called while holding the sibling socket lock in a trusted directory. */
int marketdata_socket_unlink(const char *path)
{
    struct stat st;
    if (lstat(path, &st) != 0) return errno == ENOENT;
    return S_ISSOCK(st.st_mode) && st.st_uid == geteuid() && unlink(path) == 0;
}

int marketdata_socket_mode(const char *path) { return chmod(path, 0660) == 0; }

/* Keep the singleton state flock inherited until the worker itself exits.
 * Accepted and listener sockets are close-on-exec. No shell, PATH lookup,
 * checkout executable, or request-derived executable/arguments. */
int marketdata_spawn(const char *config, int check)
{
    pid_t parent = getpid();
    pid_t pid = fork();
    if (pid == 0) {
        if (prctl(PR_SET_PDEATHSIG, SIGKILL) != 0 || getppid() != parent) _exit(125);
        execl("/proc/self/exe", "market-data-service", check ? "--check" : "--worker", config, (char *)NULL);
        _exit(125);
    }
    return pid;
}

/* 0 running, 1 successful exit, 2 failed exit, -1 unexpected wait error. */
int marketdata_reap(int pid, int terminate)
{
    int status;
    if (terminate) (void)kill(pid, SIGKILL);
    pid_t result;
    do { result = waitpid(pid, &status, terminate ? 0 : WNOHANG); } while (result < 0 && errno == EINTR);
    if (result <= 0) return result;
    return WIFEXITED(status) && WEXITSTATUS(status) == 0 ? 1 : 2;
}

int64_t marketdata_monotonic_ms(void)
{
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC, &now) != 0) return -1;
    return (int64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
}

int marketdata_commit_ledger(const char *temp, const char *target, const char *directory)
{
    int fd = open(temp, O_RDONLY | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) return 0;
    int ok = fsync(fd) == 0;
    if (close(fd) != 0 || !ok || rename(temp, target) != 0) return 0;
    fd = open(directory, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (fd < 0) return 0;
    ok = fsync(fd) == 0;
    return close(fd) == 0 && ok;
}

/* Physical walk, bounded by layout and entry count; never follow links.
 * Charge the greater of logical bytes rounded to 4 KiB and allocated bytes.
 * Only a bounded, trusted local filesystem with <=4 KiB fragments is supported. */
int marketdata_capacity(char *path, int budget, int reserve)
{
    struct statvfs fs;
    if (statvfs(path, &fs) != 0 || fs.f_frsize == 0 || fs.f_frsize > 4096) return -1;
    if (fs.f_bavail < ((unsigned)reserve + fs.f_frsize - 1) / fs.f_frsize) return 0;
    char *paths[] = {path, NULL};
    FTS *tree = fts_open(paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, NULL);
    if (!tree) return -1;
    int result = 1, entries = 0;
    dev_t device = 0;
    int64_t remaining = (int64_t)budget - reserve;
    while (remaining >= 0) {
        errno = 0;
        FTSENT *item = fts_read(tree);
        if (!item) { if (errno != 0) result = -1; break; }
        if (item->fts_info == FTS_DP) continue;
        if (++entries > 100000 || item->fts_level > 4 ||
            (item->fts_info != FTS_D && item->fts_info != FTS_F)) { result = -1; break; }
        struct stat *st = item->fts_statp;
        if (item->fts_level == 0) device = st->st_dev;
        if (st->st_dev != device || st->st_uid != geteuid() || (st->st_mode & 077) != 0 ||
            (item->fts_info == FTS_F && st->st_nlink != 1)) { result = -1; break; }
        if (st->st_blocks > budget / 512 || st->st_size > budget) { remaining = -1; break; }
        int64_t logical = ((st->st_size + 4095) / 4096) * 4096;
        int64_t physical = st->st_blocks * 512;
        remaining -= logical > physical ? logical : physical;
    }
    if (fts_close(tree) != 0) return -1;
    return remaining < 0 ? 0 : result;
}