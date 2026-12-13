/* SPDX-License-Identifier: Apache-2.0 */

/* Test-only Linux/GNAT link wrappers. Arm before the experiment, query after
 * the join. Both wrapped operations are called by the activator, not workers. */
#include <errno.h>
#include <pthread.h>

static int fail_control_block, fail_thread, control_blocks, threads;

void arm_worker_fault(int control_block, int thread)
{
    fail_control_block = control_block;
    fail_thread = thread;
    control_blocks = threads = 0;
}

int worker_control_blocks(void) { return control_blocks; }
int worker_threads(void) { return threads; }

extern void __gnat_rcheck_SE_Explicit_Raise(const char *, int) __attribute__((noreturn));
extern void *__real_system__task_primitives__operations__atcb_allocation__new_atcb(int) __attribute__((weak));

void *__wrap_system__task_primitives__operations__atcb_allocation__new_atcb(int entries)
{
    if (++control_blocks == fail_control_block)
        __gnat_rcheck_SE_Explicit_Raise(__FILE__, __LINE__);
    return __real_system__task_primitives__operations__atcb_allocation__new_atcb(entries);
}

extern int __real_pthread_create(pthread_t *, const pthread_attr_t *, void *(*)(void *), void *);

int __wrap_pthread_create(pthread_t *id, const pthread_attr_t *attr, void *(*body)(void *), void *arg)
{
    if (++threads == fail_thread)
        return EAGAIN;
    return __real_pthread_create(id, attr, body, arg);
}