/* SPDX-License-Identifier: Apache-2.0 */
/* Test-only process audit. Fail on any attempt, even if ignored by the caller. */
#include <sys/socket.h>
#include <unistd.h>

int socket(int domain, int type, int protocol)
{
    (void)domain;
    (void)type;
    (void)protocol;
    _exit(97);
}

int connect(int fd, const struct sockaddr *address, socklen_t length)
{
    (void)fd;
    (void)address;
    (void)length;
    _exit(97);
}
