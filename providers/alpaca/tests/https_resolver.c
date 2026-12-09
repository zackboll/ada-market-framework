/* SPDX-License-Identifier: Apache-2.0 */
/* Test-only NSS boundary injection. Never forward test names to real DNS. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <netdb.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static void mark(const char *file)
{
    const char *directory = getenv("MARKET_TEST_RESOLVER_DIR");
    if (!directory) return;
    char path[4096];
    int len = snprintf(path, sizeof path, "%s/%s", directory, file);
    if (len < 0 || (size_t)len >= sizeof path) return;
    FILE *marker = fopen(path, "w");
    if (marker) fclose(marker);
}

int getaddrinfo(const char *name, const char *service, const struct addrinfo *hints,
                struct addrinfo **result)
{
    int (*next)(const char *, const char *, const struct addrinfo *, struct addrinfo **) =
        dlsym(RTLD_NEXT, "getaddrinfo");
    if (name && !strcmp(name, "probe-dns.invalid")) {
        mark("dns.seen");
        const struct timespec delay = {.tv_sec = 1};
        nanosleep(&delay, NULL);
        name = "127.0.0.1";
    } else if (name && !strcmp(name, "probe-nxdomain.invalid")) {
        mark("nxdomain.seen");
        return EAI_NONAME;
    }
    if (name && strcmp(name, "localhost") && strcmp(name, "127.0.0.1") && strcmp(name, "::1"))
        return EAI_NONAME;
    return next(name, service, hints, result);
}