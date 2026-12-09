/* SPDX-License-Identifier: Apache-2.0 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

/* Reject any Git working tree (ordinary or linked worktree), not just the
 * current directory or a checkout inferred from the executable location. */
static int outside_git(const char *path)
{
    char ancestor[PATH_MAX], marker[PATH_MAX];
    struct stat st;
    strcpy(ancestor, path);
    for (;;) {
        int n = snprintf(marker, sizeof marker, "%s/.git", ancestor);
        if (n < 0 || (size_t)n >= sizeof marker ||
            lstat(marker, &st) == 0 || errno != ENOENT)
            return 0;
        char *slash = strrchr(ancestor, '/');
        if (slash == ancestor) {
            if (!ancestor[1]) return 1;
            ancestor[1] = '\0';
        } else {
            *slash = '\0';
        }
    }
}

/* Resolve existing parents before creating anything. Refuse dangling
 * symlinks and traversal through nonexistent components (e.g. NEW/..). */
static int output_directory(const char *path, char resolved[PATH_MAX])
{
    char prefix[PATH_MAX], suffix[PATH_MAX];
    size_t len = strlen(path);
    if (len == 0 || len >= sizeof prefix) return 0;
    strcpy(prefix, path);
    while (len > 1 && prefix[len - 1] == '/') prefix[--len] = '\0';
    for (;;) {
        if (realpath(prefix, resolved)) break;
        struct stat st;
        if (errno != ENOENT || lstat(prefix, &st) == 0 || errno != ENOENT)
            return 0;
        char *slash = strrchr(prefix, '/');
        if (!slash) {
            len = 0;
            if (!realpath(".", resolved)) return 0;
            break;
        }
        len = (size_t)(slash - prefix);
        if (len == 0) {
            strcpy(resolved, "/");
            break;
        }
        *slash = '\0';
        while (len > 1 && prefix[len - 1] == '/') prefix[--len] = '\0';
    }
    struct stat st;
    if (stat(resolved, &st) != 0 || !S_ISDIR(st.st_mode) || !outside_git(resolved))
        return 0;
    strcpy(suffix, path + len);
    /* Validate the whole suffix before mkdir, including any dot components. */
    char check[PATH_MAX];
    strcpy(check, suffix);
    char *save;
    for (char *part = strtok_r(check, "/", &save); part; part = strtok_r(NULL, "/", &save))
        if (!strcmp(part, ".") || !strcmp(part, "..") || !strcmp(part, ".git")) return 0;
    for (char *part = strtok_r(suffix, "/", &save); part; part = strtok_r(NULL, "/", &save)) {
        size_t used = strlen(resolved);
        int n = snprintf(resolved + used, PATH_MAX - used, "%s%s", used == 1 ? "" : "/", part);
        if (n < 0 || (size_t)n >= PATH_MAX - used || mkdir(resolved, 0700) != 0) return 0;
    }
    return 1;
}

int market_begin_run(const char *output, char *temporary, size_t capacity)
{
    char base[PATH_MAX];
    if (!output_directory(output, base)) return 0;
    int n = snprintf(temporary, capacity, "%s%s.incomplete-XXXXXX", base,
                     !strcmp(base, "/") ? "" : "/");
    return n >= 0 && (size_t)n < capacity && mkdtemp(temporary) != NULL;
}

int market_publish_run(const char *temporary, const char *final)
{
    /* Linux no-replace semantics also protect a pre-existing empty run. */
    return renameat2(AT_FDCWD, temporary, AT_FDCWD, final, RENAME_NOREPLACE) == 0;
}