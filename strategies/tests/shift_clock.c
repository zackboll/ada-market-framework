/* SPDX-License-Identifier: Apache-2.0 */
/* Test only: move the process wall clock forward without shifting monotonic time. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <sys/time.h>
#include <time.h>

int clock_gettime(clockid_t id, struct timespec *result)
{
    int (*real)(clockid_t, struct timespec *) = dlsym(RTLD_NEXT, "clock_gettime");
    int rc = real(id, result);
    if (rc == 0 && id == CLOCK_REALTIME)
        result->tv_sec += 400000000;
    return rc;
}

int gettimeofday(struct timeval *result, void *zone)
{
    int (*real)(struct timeval *, void *) = dlsym(RTLD_NEXT, "gettimeofday");
    int rc = real(result, zone);
    if (rc == 0)
        result->tv_sec += 400000000;
    return rc;
}
