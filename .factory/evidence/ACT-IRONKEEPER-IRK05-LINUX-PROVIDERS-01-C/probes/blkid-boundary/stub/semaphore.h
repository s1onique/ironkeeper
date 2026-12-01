/* Harness-only stand-in for <semaphore.h>: macOS does not implement
 * sem_init/sem_timedwait (sem_init fails with ENOSYS), while the boundary under
 * test is compiled only on Linux, where glibc provides them. This shadow header
 * supplies the same primitives through pthread mutex/condvar so the boundary's
 * job lifecycle, channel framing and custody logic can be exercised here. It is
 * not evidence about Linux semaphores; it is evidence about the boundary's own
 * handling of them. */
#ifndef IRK_STUB_SEMAPHORE_H
#define IRK_STUB_SEMAPHORE_H
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <time.h>
typedef struct { pthread_mutex_t m; pthread_cond_t c; int count; } irk_sem_t;
#define sem_t irk_sem_t
static int sem_init(sem_t *s, int pshared, unsigned int value) {
  (void)pshared; s->count = (int)value;
  pthread_mutex_init(&s->m, NULL); pthread_cond_init(&s->c, NULL); return 0;
}
static int sem_destroy(sem_t *s) {
  pthread_mutex_destroy(&s->m); pthread_cond_destroy(&s->c); return 0;
}
static int sem_post(sem_t *s) {
  pthread_mutex_lock(&s->m); s->count++; pthread_cond_signal(&s->c);
  pthread_mutex_unlock(&s->m); return 0;
}
static int sem_trywait(sem_t *s) {
  pthread_mutex_lock(&s->m);
  int r = 0;
  if (s->count > 0) s->count--; else { errno = EAGAIN; r = -1; }
  pthread_mutex_unlock(&s->m); return r;
}
static int sem_timedwait(sem_t *s, const struct timespec *abst) {
  pthread_mutex_lock(&s->m);
  while (s->count == 0) {
    struct timespec now;
    clock_gettime(CLOCK_REALTIME, &now);
    if (now.tv_sec > abst->tv_sec ||
        (now.tv_sec == abst->tv_sec && now.tv_nsec >= abst->tv_nsec)) {
      errno = ETIMEDOUT; pthread_mutex_unlock(&s->m); return -1;
    }
    struct timespec nap; nap.tv_sec = 0; nap.tv_nsec = 2000000;
    pthread_cond_timedwait_relative_np(&s->c, &s->m, &nap);
  }
  s->count--; pthread_mutex_unlock(&s->m); return 0;
}
#endif
