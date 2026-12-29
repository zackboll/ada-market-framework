/* SPDX-License-Identifier: Apache-2.0 */
/* Test-only allocation faults in the unmodified executable. The first run of the
   research task is left alone. In run N + 1 the Nth large allocation after its SQLite connection closed
   returns NULL once, which Ada raises as Storage_Error. The log records each
   fault with its call stack, and the research task's live heap blocks at the
   start of every run.

   Allocations of at most RESEARCH_FAULT_SMALL (default SMALL) bytes are left alone. They include the numbers of
   Ada.Numerics.Big_Numbers, whose Adjust in GNAT 14 and 16 keeps a shared
   pointer when it cannot allocate, so that the runtime then frees it twice. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <execinfo.h>
#include <sqlite3.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <unistd.h>

extern void *__libc_malloc(size_t);
extern void *__libc_calloc(size_t, size_t);
extern void *__libc_realloc(void *, size_t);
extern void __libc_free(void *);

enum { SLOTS = 1 << 18, SMALL = 100 };
static uintptr_t blocks[SLOTS];
static atomic_long live;
static atomic_flag busy = ATOMIC_FLAG_INIT;
static atomic_long worker;
static long run, count;
static int armed;
static size_t small = SMALL;

static int on_worker(void) { return worker && syscall(SYS_gettid) == worker; }

static void record(const char *text)
{
    const char *fd = getenv("RESEARCH_FAULTS");
    if (!fd || write(atoi(fd), text, strlen(text)) < 0) _exit(92);
}

static size_t place(void *p) { return ((uintptr_t)p >> 4) * 2654435761u % SLOTS; }

/* Tombstones (1) keep probe chains intact. */
static void track(void *p, int add)
{
    if (!p) return;
    while (atomic_flag_test_and_set(&busy)) { }
    size_t i = place(p), n = 0;
    for (; n < SLOTS; n++, i = (i + 1) % SLOTS) {
        if (add ? blocks[i] <= 1 : blocks[i] == (uintptr_t)p) {
            blocks[i] = add ? (uintptr_t)p : 1;
            live += add ? 1 : -1;
            break;
        }
        if (!add && blocks[i] == 0) break;
    }
    atomic_flag_clear(&busy);
    if (add && n == SLOTS) _exit(93);
}

/* The first backtrace loads a library and allocates, so it happens here. */
__attribute__((constructor)) static void prepare(void)
{
    void *frame[1];
    const char *limit = getenv("RESEARCH_FAULT_SMALL");
    backtrace(frame, 1);
    if (limit) small = strtoul(limit, NULL, 10);
}

static int refuse(size_t size)
{
    char text[96];
    void *frames[24];
    if (size <= small || !on_worker() || !armed || ++count != run - 1) return 0;
    armed = 0;
    snprintf(text, sizeof text, "fault %ld %zu\n", run - 1, size);
    record(text);
    /* The minute summary buffer is allocated during projection. Keep the
       worker there until the test has inspected the reactor's public state. */
    if (size > 64512) {
        char code;
        if (write(atoi(getenv("RESEARCH_EVENTS")), "F", 1) != 1 ||
            read(atoi(getenv("RESEARCH_RELEASE")), &code, 1) != 1 || code != 'G') _exit(94);
    }
    backtrace_symbols_fd(frames, backtrace(frames, 24), atoi(getenv("RESEARCH_FAULTS")));
    return 1;
}

void *malloc(size_t size)
{
    if (refuse(size)) return NULL;
    void *p = __libc_malloc(size);
    if (on_worker()) track(p, 1);
    return p;
}

void *calloc(size_t n, size_t size)
{
    void *p = __libc_calloc(n, size);
    if (on_worker()) track(p, 1);
    return p;
}

void *realloc(void *old, size_t size)
{
    if (worker) track(old, 0);
    void *p = __libc_realloc(old, size);
    if (on_worker()) track(p, 1);
    return p;
}

void free(void *p)
{
    if (worker) track(p, 0);
    __libc_free(p);
}

int sqlite3_open_v2(const char *path, sqlite3 **db, int flags, const char *vfs)
{
    int (*real)(const char *, sqlite3 **, int, const char *) = dlsym(RTLD_NEXT, "sqlite3_open_v2");
    if (syscall(SYS_gettid) != getpid()) {
        char text[96];
        worker = syscall(SYS_gettid);
        armed = 0;
        run++;
        snprintf(text, sizeof text, "run %ld %ld\n", run, live);
        record(text);
    }
    return real(path, db, flags, vfs);
}

int sqlite3_close_v2(sqlite3 *db)
{
    int (*real)(sqlite3 *) = dlsym(RTLD_NEXT, "sqlite3_close_v2");
    int rc = real(db);
    if (on_worker()) {
        count = 0;
        armed = 1;
    }
    return rc;
}
