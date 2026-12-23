/* SPDX-License-Identifier: Apache-2.0 */
/* Test-only interposer: check SQLite ownership and hold the first availability
 * statement before prepare or after stepping. HISTORY_AUDIT_SQL names a file
 * that receives every prepared statement. No production hooks. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <sqlite3.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <unistd.h>

static sqlite3 *connection;
static long owner;
static int opened, held;

static void check(int ok)
{
    if (!ok) _exit(90);
}

static void event(char code)
{
    int fd = atoi(getenv("HISTORY_AUDIT_EVENTS"));
    ssize_t n;
    do { n = write(fd, &code, 1); } while (n < 0 && errno == EINTR);
    check(n == 1);
}

static void hold(void)
{
    held = 1;
    event('H');
    int fd = atoi(getenv("HISTORY_AUDIT_RELEASE"));
    char signal;
    ssize_t bytes;
    do { bytes = read(fd, &signal, 1); } while (bytes < 0 && errno == EINTR);
    check(bytes == 1 && signal == 'G');
}

/* The statement ends after n bytes, if n is not negative, or at a NUL. */
static void record(const char *sql, int n)
{
    const char *path = getenv("HISTORY_AUDIT_SQL");
    if (!path) return;
    int fd = open(path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
    size_t size = n < 0 ? strlen(sql) : strnlen(sql, (size_t)n);
    check(fd >= 0 && write(fd, sql, size) == (ssize_t)size && write(fd, "\n", 1) == 1);
    check(close(fd) == 0);
}

static int availability(const char *sql)
{
    const char prefix[] = "SELECT count(*),min(timestamp),max(timestamp),CASE ";
    if (getenv("HISTORY_AUDIT_ANALYSIS")) {
        const char bars[] = "SELECT timestamp,open,high,low,close,volume FROM bars WHERE ";
        return sql && strncmp(sql, bars, sizeof bars - 1) == 0;
    }
    if (getenv("HISTORY_AUDIT_WINDOW")) {
        const char window[] = "SELECT whole.n,whole.lo,whole.hi,";
        return sql && strncmp(sql, window, sizeof window - 1) == 0;
    }
    return sql && strncmp(sql, prefix, sizeof prefix - 1) == 0;
}

int sqlite3_open_v2(const char *path, sqlite3 **db, int flags, const char *vfs)
{
    int (*real_open)(const char *, sqlite3 **, int, const char *) = dlsym(RTLD_NEXT, "sqlite3_open_v2");
    owner = syscall(SYS_gettid);
    check(!opened++ && owner != getpid() && (flags & 7) == SQLITE_OPEN_READONLY);
    int rc = real_open(path, db, flags, vfs);
    check(rc == SQLITE_OK && sqlite3_db_readonly(*db, "main") == 1);
    connection = *db;
    return rc;
}

int sqlite3_prepare_v3(sqlite3 *db, const char *sql, int n, unsigned flags, sqlite3_stmt **stmt, const char **tail)
{
    int (*real_prepare)(sqlite3 *, const char *, int, unsigned, sqlite3_stmt **, const char **) =
        dlsym(RTLD_NEXT, "sqlite3_prepare_v3");
    check(syscall(SYS_gettid) == owner && db == connection);
    record(sql, n);
    if (!held && !getenv("HISTORY_AUDIT_SNAPSHOT") && availability(sql)) hold();
    return real_prepare(db, sql, n, flags, stmt, tail);
}

int sqlite3_step(sqlite3_stmt *stmt)
{
    int (*real_step)(sqlite3_stmt *) = dlsym(RTLD_NEXT, "sqlite3_step");
    if (!availability(sqlite3_sql(stmt))) return real_step(stmt);
    check(syscall(SYS_gettid) == owner && sqlite3_db_handle(stmt) == connection);
    check(sqlite3_stmt_readonly(stmt));
    int rc = real_step(stmt);
    if (rc == SQLITE_ROW && !held && getenv("HISTORY_AUDIT_SNAPSHOT")) hold();
    return rc;
}

int sqlite3_close_v2(sqlite3 *db)
{
    int (*real_close)(sqlite3 *) = dlsym(RTLD_NEXT, "sqlite3_close_v2");
    check(syscall(SYS_gettid) == owner && db == connection);
    int rc = real_close(db);
    check(rc == SQLITE_OK);
    event('C');
    return rc;
}

int connect(int sockfd, const struct sockaddr *addr, socklen_t addrlen)
{
    (void)sockfd;
    (void)addr;
    (void)addrlen;
    _exit(91);  /* No outbound connections, including the local data service. */
}