/* SPDX-License-Identifier: Apache-2.0 */
/* Test-only SQLite lifetime and inter-statement synchronization audit. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <sqlite3.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

static sqlite3 *reader;
static int opens, queries;

static void check(int ok)
{
    if (!ok) _exit(90);
}

static void notify(char code)
{
    check(write(atoi(getenv("REPLAY_EVENTS")), &code, 1) == 1);
}

int sqlite3_open_v2(const char *path, sqlite3 **db, int flags, const char *vfs)
{
    int (*real)(const char *, sqlite3 **, int, const char *) = dlsym(RTLD_NEXT, "sqlite3_open_v2");
    check(++opens == 1 && (flags & 7) == SQLITE_OPEN_READONLY);
    int rc = real(path, db, flags, vfs);
    if (rc == SQLITE_OK) reader = *db;
    return rc;
}

int sqlite3_prepare_v3(sqlite3 *db, const char *sql, int n, unsigned flags, sqlite3_stmt **stmt, const char **tail)
{
    int (*real)(sqlite3 *, const char *, int, unsigned, sqlite3_stmt **, const char **) =
        dlsym(RTLD_NEXT, "sqlite3_prepare_v3");
    const char prefix[] = "SELECT timestamp,open,high,low,close,volume FROM bars WHERE ";
    check(reader && db == reader);
    if (strncmp(sql, prefix, sizeof prefix - 1) == 0) {
        check(!sqlite3_get_autocommit(db) && sqlite3_next_stmt(db, NULL) == NULL);
        if (++queries == 2 && getenv("REPLAY_PAUSE")) {
            char code;
            check(sqlite3_txn_state(db, "main") == SQLITE_TXN_READ);
            notify('H');
            check(read(atoi(getenv("REPLAY_RELEASE")), &code, 1) == 1 && code == 'G');
        }
    }
    return real(db, sql, n, flags, stmt, tail);
}

int sqlite3_close_v2(sqlite3 *db)
{
    int (*real)(sqlite3 *) = dlsym(RTLD_NEXT, "sqlite3_close_v2");
    check(reader && db == reader && sqlite3_next_stmt(db, NULL) == NULL);
    int rc = real(db);
    check(rc == SQLITE_OK);
    reader = NULL;
    if (getenv("MINUTE_BENCHMARK"))
        fprintf(stderr, "%d\n", queries);
    else
        notify('C');
    return rc;
}

int clock_gettime(clockid_t id, struct timespec *result)
{
    int (*real)(clockid_t, struct timespec *) = dlsym(RTLD_NEXT, "clock_gettime");
    int rc = real(id, result);
    if (rc == 0 && id == CLOCK_REALTIME && getenv("REPLAY_CLOCK_SHIFT")) {
        /* Includes an apparent backwards jump after the first query. */
        result->tv_sec += queries < 1 ? 100000000 : -100000000;
    }
    return rc;
}

int gettimeofday(struct timeval *result, void *zone)
{
    int (*real)(struct timeval *, void *) = dlsym(RTLD_NEXT, "gettimeofday");
    int rc = real(result, zone);
    if (rc == 0 && getenv("REPLAY_CLOCK_SHIFT")) {
        result->tv_sec += queries < 1 ? 100000000 : -100000000;
    }
    return rc;
}