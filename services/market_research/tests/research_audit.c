/* SPDX-License-Identifier: Apache-2.0 */
/* Test-only capture ownership and synchronization, with no production hooks. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <sqlite3.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <unistd.h>

static sqlite3 *reader;
static int opens, queries, paused;
static long owner;

static void check(int ok) { if (!ok) _exit(90); }

static void event(char code)
{
    const char *fd = getenv("RESEARCH_EVENTS");
    if (fd) check(write(atoi(fd), &code, 1) == 1);
}

int sqlite3_open_v2(const char *path, sqlite3 **db, int flags, const char *vfs)
{
    int (*real)(const char *, sqlite3 **, int, const char *) = dlsym(RTLD_NEXT, "sqlite3_open_v2");
    owner = syscall(SYS_gettid);
    check(!reader && (flags & 7) == SQLITE_OPEN_READONLY && ((opens == 0) == (owner == getpid())));
    int rc = real(path, db, flags, vfs);
    if (rc == SQLITE_OK) {
        check(sqlite3_db_readonly(*db, "main") == 1);
        reader = *db;
        opens++;
        queries = 0;
    }
    return rc;
}

int sqlite3_prepare_v3(sqlite3 *db, const char *sql, int n, unsigned flags, sqlite3_stmt **stmt, const char **tail)
{
    int (*real)(sqlite3 *, const char *, int, unsigned, sqlite3_stmt **, const char **) =
        dlsym(RTLD_NEXT, "sqlite3_prepare_v3");
    const char prefix[] = "SELECT timestamp,open,high,low,close,volume FROM bars WHERE ";
    check(reader == db && owner == syscall(SYS_gettid));
    if (strncmp(sql, prefix, sizeof prefix - 1) == 0) {
        check(opens > 1 && !sqlite3_get_autocommit(db) && sqlite3_next_stmt(db, NULL) == NULL);
        if (++queries == 2 && !paused && getenv("RESEARCH_RELEASE")) {
            char code;
            paused = 1;
            check(sqlite3_txn_state(db, "main") == SQLITE_TXN_READ);
            event('H');
            check(read(atoi(getenv("RESEARCH_RELEASE")), &code, 1) == 1 && code == 'G');
        }
    }
    return real(db, sql, n, flags, stmt, tail);
}

int sqlite3_close_v2(sqlite3 *db)
{
    int (*real)(sqlite3 *) = dlsym(RTLD_NEXT, "sqlite3_close_v2");
    check(reader == db && owner == syscall(SYS_gettid) && sqlite3_next_stmt(db, NULL) == NULL);
    int rc = real(db);
    if (rc == SQLITE_OK) {
        reader = NULL;
        event(opens == 1 ? 'S' : 'C');
    }
    return rc;
}

int connect(int fd, const struct sockaddr *addr, socklen_t length)
{
    (void)fd;
    (void)addr;
    (void)length;
    _exit(91);
}