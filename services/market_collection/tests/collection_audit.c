/* SPDX-License-Identifier: Apache-2.0 */
/* Test-only SQLite ownership and reader snapshot instrumentation. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <sqlite3.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <unistd.h>

static sqlite3 *reader, *writer;
static long reader_thread, writer_thread;
static int held;

static void check(int condition)
{
    if (!condition) _exit(90);
}

static void notify(char code)
{
    check(write(atoi(getenv("COLLECTION_AUDIT_EVENTS")), &code, 1) == 1);
}

int sqlite3_open_v2(const char *path, sqlite3 **db, int flags, const char *vfs)
{
    int (*original)(const char *, sqlite3 **, int, const char *) = dlsym(RTLD_NEXT, "sqlite3_open_v2");
    long self = syscall(SYS_gettid);
    int rc = original(path, db, flags, vfs);
    check(rc == SQLITE_OK && self != getpid());
    if (!reader) {
        check((flags & 7) == SQLITE_OPEN_READONLY);
        reader_thread = self;
        reader = *db;
    } else {
        check(!writer && self != reader_thread && ((flags & 7) == SQLITE_OPEN_READONLY || (flags & 7) == SQLITE_OPEN_READWRITE));
        writer_thread = self;
        writer = *db;
        if ((flags & 7) == SQLITE_OPEN_READWRITE) notify('W');
    }
    return rc;
}

int sqlite3_step(sqlite3_stmt *statement)
{
    int (*original)(sqlite3_stmt *) = dlsym(RTLD_NEXT, "sqlite3_step");
    const char prefix[] = "SELECT count(*),min(timestamp),max(timestamp),CASE ";
    long self = syscall(SYS_gettid);
    sqlite3 *db = sqlite3_db_handle(statement);
    if (self == reader_thread) check(db == reader);
    else check(self == writer_thread && db == writer);
    const char *sql = sqlite3_sql(statement);
    if (db != reader && sql && !strcmp(sql, "COMMIT")) notify('M');
    int rc = original(statement);
    if (db == reader && rc == SQLITE_ROW && !held && sql && !strncmp(sql, prefix, sizeof prefix - 1)) {
        check(sqlite3_stmt_readonly(statement));
        char go;
        held = 1;
        notify('H');
        check(read(atoi(getenv("COLLECTION_AUDIT_RELEASE")), &go, 1) == 1 && go == 'G');
    }
    return rc;
}

int sqlite3_close_v2(sqlite3 *db)
{
    int (*original)(sqlite3 *) = dlsym(RTLD_NEXT, "sqlite3_close_v2");
    long self = syscall(SYS_gettid);
    if (self == reader_thread) check(db == reader);
    else {
        check(self == writer_thread && db == writer);
        if (sqlite3_db_readonly(db, "main") == 0) notify('C');
        writer = NULL;
    }
    return original(db);
}