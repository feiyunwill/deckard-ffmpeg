/*
 * This file is part of FFmpeg.
 *
 * FFmpeg is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 2.1 of the License, or (at your option) any later version.
 *
 * FFmpeg is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Lesser General Public License for more details.
 *
 * You should have received a copy of the GNU Lesser General Public
 * License along with FFmpeg; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA
 */

#include <stdatomic.h>
#include "cpu.h"
#include "internal.h"
#include "slicethread.h"
#include "mem.h"
#include "thread.h"
#include "avassert.h"
#if defined(_MSC_VER) && (defined(_M_X64) || defined(_M_IX86))
#include <emmintrin.h>
#endif

#define MAX_AUTO_THREADS 16

#if HAVE_PTHREADS || HAVE_W32THREADS || HAVE_OS2THREADS

static inline void slice_cpu_pause(void)
{
#if defined(_MSC_VER) && (defined(_M_X64) || defined(_M_IX86))
    _mm_pause();
#elif defined(__x86_64__) || defined(__i386__)
    __asm__ volatile("pause" ::: "memory");
#elif defined(__aarch64__)
    __asm__ volatile("yield" ::: "memory");
#endif
}

typedef struct WorkerContext {
    AVSliceThread   *ctx;
    pthread_t       thread;
    int             worker_idx;
    uint8_t         pad[64];
} WorkerContext;

struct AVSliceThread {
    WorkerContext   *workers;
    int             nb_threads;
    int             nb_active_threads;
    int             nb_jobs;
    int             active_workers;

    uint8_t         pad0[64];
    atomic_uint     dispatch_epoch;
    atomic_uint     sleeping_workers;
    atomic_uint     workers_ready;
    pthread_mutex_t dispatch_mutex;
    pthread_cond_t  dispatch_cond;

    uint8_t         pad1[64];
    atomic_uint     first_job;
    uint8_t         pad2[64];
    atomic_uint     current_job;
    uint8_t         pad3[64];
    atomic_uint     workers_done;
    atomic_uint     main_waiting;
    uint8_t         pad4[64];
    pthread_mutex_t done_mutex;
    pthread_cond_t  done_cond;
    int             finished;
    atomic_int      error;

    void            *priv;
    int            (*worker_func)(void *priv, int jobnr, int threadnr, int nb_jobs, int nb_threads);
    int            (*main_func)(void *priv);

#if LIBAVUTIL_VERSION_MAJOR < 62
    void           (*worker_func_v1)(void *priv, int jobnr, int threadnr, int nb_jobs, int nb_threads);
    void           (*main_func_v1)(void *priv);
    void            *priv_v1;
#endif
};

static void run_job_range(AVSliceThread *ctx, unsigned start, unsigned end,
                          unsigned first_job, unsigned nb_jobs, unsigned nb_active_threads)
{
    for (unsigned job = start; job < end; job++) {
        int ret = atomic_load_explicit(&ctx->error, memory_order_relaxed);
        if (ret)
            break;
        ret = ctx->worker_func(ctx->priv, job, first_job, nb_jobs, nb_active_threads);
        if (ret) {
            int prev = 0;
            atomic_compare_exchange_strong_explicit(&ctx->error, &prev, ret,
                                                    memory_order_relaxed,
                                                    memory_order_relaxed);
            break;
        }
    }
}

static int run_jobs(AVSliceThread *ctx)
{
    unsigned nb_jobs           = ctx->nb_jobs;
    unsigned nb_active_threads = ctx->nb_active_threads;
    unsigned first_job         = atomic_fetch_add_explicit(&ctx->first_job, 1, memory_order_acq_rel);
    unsigned cur;

    if (first_job < nb_jobs)
        run_job_range(ctx, first_job, first_job + 1, first_job, nb_jobs, nb_active_threads);

    /* Guided Self-Scheduling (GSS): large 16-job chunks during bulk, tapering smoothly to 1 */
    cur = atomic_load_explicit(&ctx->current_job, memory_order_relaxed);
    while (cur < nb_jobs) {
        unsigned rem, chunk;
        if (atomic_load_explicit(&ctx->error, memory_order_relaxed))
            break;
        rem = nb_jobs - cur;
        chunk = rem / (2U * nb_active_threads);
        if (chunk > 16U)
            chunk = 16U;
        else if (chunk < 1U)
            chunk = 1U;
        if (atomic_compare_exchange_weak_explicit(&ctx->current_job, &cur, cur + chunk,
                                                  memory_order_relaxed,
                                                  memory_order_relaxed)) {
            run_job_range(ctx, cur, FFMIN(cur + chunk, nb_jobs),
                          first_job, nb_jobs, nb_active_threads);
            cur = atomic_load_explicit(&ctx->current_job, memory_order_relaxed);
        }
    }

    return atomic_fetch_add_explicit(&ctx->workers_done, 1, memory_order_acq_rel) == nb_active_threads - 1;
}

static void *attribute_align_arg thread_worker(void *v)
{
    WorkerContext *w = v;
    AVSliceThread *ctx = w->ctx;
    unsigned my_epoch = 0;

    pthread_mutex_lock(&ctx->dispatch_mutex);
    atomic_fetch_add_explicit(&ctx->workers_ready, 1, memory_order_release);
    pthread_cond_broadcast(&ctx->dispatch_cond);
    pthread_mutex_unlock(&ctx->dispatch_mutex);

    while (1) {
        unsigned cur_epoch = atomic_load_explicit(&ctx->dispatch_epoch, memory_order_acquire);
        if (cur_epoch == my_epoch) {
            for (int spin = 0; spin < 2048; spin++) {
                slice_cpu_pause();
                cur_epoch = atomic_load_explicit(&ctx->dispatch_epoch, memory_order_acquire);
                if (cur_epoch != my_epoch)
                    break;
            }
        }
        if (cur_epoch == my_epoch) {
            pthread_mutex_lock(&ctx->dispatch_mutex);
            atomic_fetch_add_explicit(&ctx->sleeping_workers, 1, memory_order_seq_cst);
            while ((cur_epoch = atomic_load_explicit(&ctx->dispatch_epoch, memory_order_acquire)) == my_epoch)
                pthread_cond_wait(&ctx->dispatch_cond, &ctx->dispatch_mutex);
            atomic_fetch_sub_explicit(&ctx->sleeping_workers, 1, memory_order_relaxed);
            pthread_mutex_unlock(&ctx->dispatch_mutex);
        }
        my_epoch = cur_epoch;

        if (ctx->finished)
            return NULL;

        if (w->worker_idx < ctx->active_workers && run_jobs(ctx)) {
            atomic_thread_fence(memory_order_seq_cst);
            if (atomic_load_explicit(&ctx->main_waiting, memory_order_relaxed)) {
                pthread_mutex_lock(&ctx->done_mutex);
                pthread_cond_signal(&ctx->done_cond);
                pthread_mutex_unlock(&ctx->done_mutex);
            }
        }
    }
}

av_cold
int avpriv_slicethread_create2(AVSliceThread **pctx, void *priv,
                               int (*worker_func)(void *priv, int jobnr, int threadnr, int nb_jobs, int nb_threads),
                               int (*main_func)(void *priv),
                               int nb_threads)
{
    AVSliceThread *ctx;
    int nb_workers, i;
    int ret;

    av_assert0(nb_threads >= 0);
    if (!nb_threads) {
        int nb_cpus = av_cpu_count();
        if (nb_cpus > 1)
            nb_threads = FFMIN(nb_cpus + 1, MAX_AUTO_THREADS);
        else
            nb_threads = 1;
    }

    nb_workers = nb_threads;
    if (!main_func)
        nb_workers--;

    *pctx = ctx = av_mallocz(sizeof(*ctx));
    if (!ctx)
        return AVERROR(ENOMEM);

    if (nb_workers && !(ctx->workers = av_calloc(nb_workers, sizeof(*ctx->workers)))) {
        av_freep(pctx);
        return AVERROR(ENOMEM);
    }

    ctx->priv        = priv;
    ctx->worker_func = worker_func;
    ctx->main_func   = main_func;
    ctx->nb_threads  = nb_threads;
    ctx->nb_active_threads = 0;
    ctx->nb_jobs     = 0;
    ctx->active_workers = 0;
    ctx->finished    = 0;

    atomic_init(&ctx->dispatch_epoch, 0);
    atomic_init(&ctx->sleeping_workers, 0);
    atomic_init(&ctx->workers_ready, 0);
    atomic_init(&ctx->first_job, 0);
    atomic_init(&ctx->current_job, 0);
    atomic_init(&ctx->workers_done, 0);
    atomic_init(&ctx->main_waiting, 0);

    ret = pthread_mutex_init(&ctx->dispatch_mutex, NULL);
    if (ret) {
        av_freep(&ctx->workers);
        av_freep(pctx);
        return AVERROR(ret);
    }
    ret = pthread_cond_init(&ctx->dispatch_cond, NULL);
    if (ret) {
        pthread_mutex_destroy(&ctx->dispatch_mutex);
        av_freep(&ctx->workers);
        av_freep(pctx);
        return AVERROR(ret);
    }
    ret = pthread_mutex_init(&ctx->done_mutex, NULL);
    if (ret) {
        pthread_cond_destroy(&ctx->dispatch_cond);
        pthread_mutex_destroy(&ctx->dispatch_mutex);
        av_freep(&ctx->workers);
        av_freep(pctx);
        return AVERROR(ret);
    }
    ret = pthread_cond_init(&ctx->done_cond, NULL);
    if (ret) {
        pthread_mutex_destroy(&ctx->done_mutex);
        pthread_cond_destroy(&ctx->dispatch_cond);
        pthread_mutex_destroy(&ctx->dispatch_mutex);
        av_freep(&ctx->workers);
        av_freep(pctx);
        return AVERROR(ret);
    }

    for (i = 0; i < nb_workers; i++) {
        WorkerContext *w = &ctx->workers[i];
        w->ctx = ctx;
        w->worker_idx = i;
        if ((ret = pthread_create(&w->thread, NULL, thread_worker, w))) {
            ctx->nb_threads = main_func ? i : i + 1;
            avpriv_slicethread_free(pctx);
            return AVERROR(ret);
        }
    }

    if (nb_workers > 0) {
        pthread_mutex_lock(&ctx->dispatch_mutex);
        while (atomic_load_explicit(&ctx->workers_ready, memory_order_acquire) < (unsigned)nb_workers)
            pthread_cond_wait(&ctx->dispatch_cond, &ctx->dispatch_mutex);
        pthread_mutex_unlock(&ctx->dispatch_mutex);
    }

    return nb_threads;
}

int avpriv_slicethread_execute2(AVSliceThread *ctx, int nb_jobs, int execute_main)
{
    int nb_workers, is_last = 0, ret = 0;
    unsigned nb_active;

    av_assert0(nb_jobs > 0);
    ctx->nb_jobs           = nb_jobs;
    ctx->nb_active_threads = FFMIN(nb_jobs, ctx->nb_threads);
    nb_active              = ctx->nb_active_threads;
    atomic_store_explicit(&ctx->error, 0, memory_order_relaxed);
    atomic_store_explicit(&ctx->first_job, 0, memory_order_relaxed);
    atomic_store_explicit(&ctx->current_job, nb_active, memory_order_relaxed);
    atomic_store_explicit(&ctx->workers_done, 0, memory_order_relaxed);
    atomic_store_explicit(&ctx->main_waiting, 0, memory_order_relaxed);

    nb_workers = ctx->nb_active_threads;
    if (!ctx->main_func || !execute_main)
        nb_workers--;
    ctx->active_workers = nb_workers;

    if (nb_workers > 0) {
        atomic_fetch_add_explicit(&ctx->dispatch_epoch, 1, memory_order_release);
        atomic_thread_fence(memory_order_seq_cst);
        if (atomic_load_explicit(&ctx->sleeping_workers, memory_order_relaxed) > 0) {
            pthread_mutex_lock(&ctx->dispatch_mutex);
            if (atomic_load_explicit(&ctx->sleeping_workers, memory_order_relaxed) > 0)
                pthread_cond_broadcast(&ctx->dispatch_cond);
            pthread_mutex_unlock(&ctx->dispatch_mutex);
        }
    }

    if (ctx->main_func && execute_main) {
        ret = ctx->main_func(ctx->priv);
    } else
        is_last = run_jobs(ctx);

    if (!is_last) {
        int done = 0;
        for (int spin = 0; spin < 512; spin++) {
            if (atomic_load_explicit(&ctx->workers_done, memory_order_acquire) >= nb_active) {
                done = 1;
                break;
            }
            slice_cpu_pause();
        }
        if (!done) {
            pthread_mutex_lock(&ctx->done_mutex);
            atomic_store_explicit(&ctx->main_waiting, 1, memory_order_seq_cst);
            while (atomic_load_explicit(&ctx->workers_done, memory_order_acquire) < nb_active)
                pthread_cond_wait(&ctx->done_cond, &ctx->done_mutex);
            atomic_store_explicit(&ctx->main_waiting, 0, memory_order_relaxed);
            pthread_mutex_unlock(&ctx->done_mutex);
        }
    }

    if (!ret)
        ret = atomic_load_explicit(&ctx->error, memory_order_relaxed);

    return ret;
}

av_cold void avpriv_slicethread_free(AVSliceThread **pctx)
{
    AVSliceThread *ctx = *pctx;
    int nb_workers, i;

    if (!ctx)
        return;

    nb_workers = ctx->nb_threads;
    if (!ctx->main_func)
        nb_workers--;

    ctx->finished = 1;
    ctx->active_workers = 0;
    if (nb_workers > 0) {
        pthread_mutex_lock(&ctx->dispatch_mutex);
        atomic_fetch_add_explicit(&ctx->dispatch_epoch, 1, memory_order_seq_cst);
        pthread_cond_broadcast(&ctx->dispatch_cond);
        pthread_mutex_unlock(&ctx->dispatch_mutex);
    }

    for (i = 0; i < nb_workers; i++) {
        WorkerContext *w = &ctx->workers[i];
        pthread_join(w->thread, NULL);
    }

    pthread_cond_destroy(&ctx->done_cond);
    pthread_mutex_destroy(&ctx->done_mutex);
    pthread_cond_destroy(&ctx->dispatch_cond);
    pthread_mutex_destroy(&ctx->dispatch_mutex);
    av_freep(&ctx->workers);
    av_freep(pctx);
}

/**
 * Backwards compatibility wrapper for the deprecated avpriv_ slicethread API.
 */

#if LIBAVUTIL_VERSION_MAJOR < 62

static int wrapper_worker(void *priv, int jobnr, int threadnr, int nb_jobs, int nb_threads)
{
    AVSliceThread *ctx = priv;
    ctx->worker_func_v1(ctx->priv_v1, jobnr, threadnr, nb_jobs, nb_threads);
    return 0;
}

static int wrapper_main(void *priv)
{
    AVSliceThread *ctx = priv;
    ctx->main_func_v1(ctx->priv_v1);
    return 0;
}

int avpriv_slicethread_create(AVSliceThread **pctx, void *priv,
                              void (*worker_func)(void *priv, int jobnr, int threadnr, int nb_jobs, int nb_threads),
                              void (*main_func)(void *priv),
                              int nb_threads)
{
    int ret = avpriv_slicethread_create2(pctx, NULL, wrapper_worker,
                                         main_func ? wrapper_main : NULL,
                                         nb_threads);
    if (ret < 0)
        return ret;

    (*pctx)->priv           = *pctx;
    (*pctx)->priv_v1        = priv;
    (*pctx)->worker_func_v1 = worker_func;
    (*pctx)->main_func_v1   = main_func;
    return ret;
}

void avpriv_slicethread_execute(AVSliceThread *ctx, int nb_jobs, int execute_main)
{
    avpriv_slicethread_execute2(ctx, nb_jobs, execute_main);
}

#endif /* LIBAVUTIL_VERSION_MAJOR < 62 */

#else /* HAVE_PTHREADS || HAVE_W32THREADS || HAVE_OS32THREADS */

int avpriv_slicethread_create2(AVSliceThread **pctx, void *priv,
                               int (*worker_func)(void *priv, int jobnr, int threadnr, int nb_jobs, int nb_threads),
                               int (*main_func)(void *priv),
                               int nb_threads)
{
    *pctx = NULL;
    return AVERROR(ENOSYS);
}

int avpriv_slicethread_execute2(AVSliceThread *ctx, int nb_jobs, int execute_main)
{
    av_assert0(0);
}

void avpriv_slicethread_free(AVSliceThread **pctx)
{
    av_assert0(!pctx || !*pctx);
}

#if LIBAVUTIL_VERSION_MAJOR < 62

int avpriv_slicethread_create(AVSliceThread **pctx, void *priv,
                              void (*worker_func)(void *priv, int jobnr, int threadnr, int nb_jobs, int nb_threads),
                              void (*main_func)(void *priv),
                              int nb_threads)
{
    *pctx = NULL;
    return AVERROR(ENOSYS);
}

void avpriv_slicethread_execute(AVSliceThread *ctx, int nb_jobs, int execute_main)
{
    av_assert0(0);
}

#endif /* LIBAVUTIL_VERSION_MAJOR < 62 */

#endif /* HAVE_PTHREADS || HAVE_W32THREADS || HAVE_OS32THREADS */
