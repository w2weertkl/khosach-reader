/*
 * ttsworker.c — worker thread cho backend TTS "Piper" của Kho Sách (KOReader Android).
 *
 * VÌ SAO CÓ FILE NÀY
 * ------------------
 * Bản cũ chỉ còn `libttsworker.so` arm64 (source thất lạc). Để build được bản ARM
 * 32-bit (máy Moaan InkPalm 5) và để CREDITS.md nói đúng sự thật ("nguồn trong dự
 * án"), file này viết lại đúng hợp đồng ABI mà Lua đang dùng — KHÔNG đổi phía Lua.
 *
 * HỢP ĐỒNG (deploy/plugins/tts.koplugin/tts_piper.lua, CDEF dòng 77-83)
 * ---------------------------------------------------------------------
 *   int  tts_worker_init(void *tts);                    // tts do LUA tạo, shim KHÔNG load model
 *   int  tts_worker_submit(const char *text, const char *out_path);
 *   int  tts_worker_submit_ex(const char *text, const char *out_path, float speed, int32_t sid);
 *   int  tts_worker_status(int job_id);                 // 0=đang chạy/queued · 1=xong · 2=lỗi · 3=bỏ
 *   int  tts_worker_pending(void);
 *   void tts_worker_clear(void);
 *   void tts_worker_shutdown(void);
 *
 * CÁC ĐIỂM DỄ SAI (đọc trước khi sửa)
 * -----------------------------------
 * 1. `init` KHÔNG được tự tạo/đọc model: `SherpaOnnxCreateOfflineTts` do Lua gọi
 *    (tts_piper.lua:231-236) rồi truyền pointer vào đây. Tự load = sai hợp đồng.
 * 2. `submit_ex` PHẢI truyền nguyên `sid` + `speed` xuống `SherpaOnnxOfflineTtsGenerate`.
 *    Model vi csa có 5 giọng (sid 0..4, mặc định 2 = nam "Quang Huy"). Hardcode sid 0
 *    là mất tính năng đã duyệt 17/11 — verify-tts.lua có check contract này.
 * 3. status 1 = worker đã GHI XONG file wav; việc "đã phát xong" do Lua/MediaPlayer
 *    quản riêng (Piper:status). Nhầm 1↔2 làm chunk bị bỏ hoặc "synth wait" vô hạn.
 * 4. Queue phải nhiều job (SM prefetch 5 — bài học A5 "ngừng 1-2s"). 1 worker thread
 *    + 1 mutex/cond, KHÔNG single-slot.
 * 5. `clear()`: đánh dấu mọi job chưa xong = 3, `remove()` file wav (nuốt ENOENT vì
 *    Lua cũng tự os.remove sau khi phát — double remove là bình thường).
 * 6. `shutdown()` phải `pthread_join` worker TRƯỚC khi Lua gọi
 *    `SherpaOnnxDestroyOfflineTts` (tts_piper.lua:500-510) — không thì use-after-free.
 * 7. Giữ node job đã xong tới `clear()/shutdown()`: Lua còn poll `status(id)` sau khi
 *    synth xong (Piper:status, :pump). Trả -1 sớm = chunk bị coi là "stale" và bỏ.
 *
 * Không dùng C++/exception để .so chỉ phụ thuộc libc + libsherpa-onnx-c-api.so.
 * Build: deploy/native/build-ttsworker.sh (NDK r23c, armeabi-v7a + arm64-v8a, cùng nguồn).
 */

#define _POSIX_C_SOURCE 200809L /* strdup + pthread */

#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* Khai báo trước (dùng nội bộ trong init, định nghĩa ở cuối file) */
void tts_worker_shutdown(void);

/* ---- sherpa-onnx C API (v1.13.8) — khai báo đúng như c-api.h ---- */
typedef struct SherpaOnnxOfflineTts SherpaOnnxOfflineTts;

typedef struct SherpaOnnxGeneratedAudio {
    const float *samples;
    int32_t n;
    int32_t sample_rate;
} SherpaOnnxGeneratedAudio;

extern SherpaOnnxGeneratedAudio *SherpaOnnxOfflineTtsGenerate(
    const SherpaOnnxOfflineTts *tts, const char *text, int32_t sid, float speed);
extern void SherpaOnnxDestroyOfflineTtsGeneratedAudio(SherpaOnnxGeneratedAudio *audio);
/* Trả 1 = ghi OK, 0 = lỗi (c-api.cc: return WriteWave(...) ? 1 : 0). */
extern int32_t SherpaOnnxWriteWave(const float *samples, int32_t n,
                                   int32_t sample_rate, const char *filename);

/* ---- trạng thái job (khớp Piper:status / Piper:play) ---- */
#define JOB_RUNNING 0 /* queued hoặc đang Generate → Lua coi là "running" */
#define JOB_DONE 1    /* wav đã ghi xong */
#define JOB_FAILED 2  /* Generate NULL hoặc WriteWave lỗi */
#define JOB_SKIPPED 3 /* bị clear() bỏ trước khi xong */

/* Giữ tối đa bao nhiêu node đã xong (Lua tự dọn map của nó; đây chỉ là chặn rò rỉ
 * cho phiên đọc rất dài khi người dùng không cancel). */
#define MAX_FINISHED_NODES 2048

typedef struct Job {
    int id;
    char *text;
    char *path;
    float speed;
    int32_t sid;
    volatile int status;
    int in_flight;         /* worker đang giữ con trỏ này (đã dequeue, chưa xong) */
    struct Job *next;      /* hàng đợi (chỉ job chưa dequeue) */
    struct Job *all_next;  /* danh sách giữ để tra status(id) */
} Job;

static pthread_mutex_t g_mu = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t g_cv = PTHREAD_COND_INITIALIZER;

static Job *g_head = NULL; /* queue head */
static Job *g_tail = NULL; /* queue tail */
static Job *g_all = NULL;  /* mọi job của phiên hiện tại */
static int g_all_count = 0;
static int g_next_id = 1;
static int g_queued = 0;
static int g_started = 0;
static int g_stop = 0;
static SherpaOnnxOfflineTts *g_tts = NULL;
static pthread_t g_thread;

static void job_free(Job *job) {
    if (!job) return;
    free(job->text);
    free(job->path);
    free(job);
}

/* Gọi khi đã giữ g_mu. */
static void free_all_locked(void) {
    Job *p = g_all;
    while (p) {
        Job *n = p->all_next;
        job_free(p);
        p = n;
    }
    g_all = NULL;
    g_head = NULL;
    g_tail = NULL;
    g_all_count = 0;
    g_queued = 0;
}

/* Gọi khi đã giữ g_mu: bỏ các node đã xong cũ nhất nếu vượt ngưỡng.
 * KHÔNG bao giờ free node đang in_flight (worker còn giữ con trỏ). */
static void prune_finished_locked(void) {
    if (g_all_count <= MAX_FINISHED_NODES) return;
    Job **link = &g_all;
    while (*link && g_all_count > MAX_FINISHED_NODES) {
        Job *j = *link;
        if (j->status != JOB_RUNNING && !j->in_flight) {
            *link = j->all_next;
            job_free(j);
            g_all_count--;
        } else {
            link = &j->all_next;
        }
    }
}

static void *worker_main(void *arg) {
    (void)arg;
    for (;;) {
        Job *job;
        SherpaOnnxOfflineTts *tts;
        char *text, *path;
        float speed;
        int32_t sid;

        pthread_mutex_lock(&g_mu);
        while (!g_stop && g_head == NULL) pthread_cond_wait(&g_cv, &g_mu);
        if (g_stop) {
            pthread_mutex_unlock(&g_mu);
            break;
        }
        job = g_head;
        g_head = job->next;
        if (!g_head) g_tail = NULL;
        job->next = NULL;
        if (g_queued > 0) g_queued--;
        /* clear() có thể đã đánh dấu job này trước khi worker kịp lấy */
        if (job->status != JOB_RUNNING) {
            pthread_mutex_unlock(&g_mu);
            if (job->path) remove(job->path);
            continue;
        }
        tts = g_tts;
        text = job->text;
        path = job->path;
        speed = job->speed;
        sid = job->sid;
        job->in_flight = 1; /* clear() không được free node này */
        pthread_mutex_unlock(&g_mu);

        SherpaOnnxGeneratedAudio *audio = NULL;
        int skipped = 0;
        int ok = 0;

        /* Generate là blocking (không huỷ được giữa chừng) — giống bản cũ */
        if (tts && text && path) {
            audio = SherpaOnnxOfflineTtsGenerate(tts, text, sid, speed);
        }

        pthread_mutex_lock(&g_mu);
        skipped = (job->status == JOB_SKIPPED);
        pthread_mutex_unlock(&g_mu);

        if (audio && !skipped) {
            ok = (SherpaOnnxWriteWave(audio->samples, audio->n,
                                      audio->sample_rate, path) == 1);
        }
        if (audio) SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio);

        pthread_mutex_lock(&g_mu);
        if (job->status == JOB_SKIPPED) {
            /* clear() đến muộn: dọn file vừa (không) ghi */
            if (path) remove(path);
        } else {
            job->status = ok ? JOB_DONE : JOB_FAILED;
        }
        job->in_flight = 0;
        free(job->text);
        job->text = NULL; /* giữ node để Lua poll status(id) */
        prune_finished_locked();
        pthread_mutex_unlock(&g_mu);
    }
    return NULL;
}

/* ---------------------------------------------------------------- API ---- */

int tts_worker_init(void *tts) {
    int rc;
    if (!tts) return -1;
    pthread_mutex_lock(&g_mu);
    if (g_started) {
        if (g_tts == (SherpaOnnxOfflineTts *)tts) {
            pthread_mutex_unlock(&g_mu);
            return 0;
        }
        /* tts KHÁC: đóng phiên cũ trước (join worker → không UAF) */
        pthread_mutex_unlock(&g_mu);
        tts_worker_shutdown();
        pthread_mutex_lock(&g_mu);
    }
    g_tts = (SherpaOnnxOfflineTts *)tts;
    g_stop = 0;
    g_started = 1;
    pthread_mutex_unlock(&g_mu);
    rc = pthread_create(&g_thread, NULL, worker_main, NULL);
    if (rc != 0) {
        pthread_mutex_lock(&g_mu);
        g_started = 0;
        g_tts = NULL;
        pthread_mutex_unlock(&g_mu);
        return -2;
    }
    return 0;
}

int tts_worker_submit_ex(const char *text, const char *out_path, float speed, int32_t sid) {
    Job *job;
    int id;

    if (!text || !out_path || text[0] == '\0') return -1;
    if (!(speed > 0.0f) || speed != speed) { /* <=0 / NaN */
        speed = 1.0f;
    }

    job = (Job *)calloc(1, sizeof(Job));
    if (!job) return -1;
    job->text = strdup(text);
    job->path = strdup(out_path);
    if (!job->text || !job->path) {
        job_free(job);
        return -1;
    }
    job->speed = speed;
    job->sid = sid;
    job->status = JOB_RUNNING;

    pthread_mutex_lock(&g_mu);
    if (!g_started || g_stop) {
        pthread_mutex_unlock(&g_mu);
        job_free(job);
        return -1;
    }
    id = g_next_id++;
    job->id = id;
    /* danh sách giữ để tra status */
    job->all_next = g_all;
    g_all = job;
    g_all_count++;
    /* hàng đợi FIFO */
    if (g_tail) g_tail->next = job; else g_head = job;
    g_tail = job;
    g_queued++;
    prune_finished_locked();
    pthread_cond_signal(&g_cv);
    pthread_mutex_unlock(&g_mu);
    return id;
}

int tts_worker_submit(const char *text, const char *out_path) {
    return tts_worker_submit_ex(text, out_path, 1.0f, 0);
}

int tts_worker_status(int job_id) {
    Job *p;
    int st = -1;
    if (job_id <= 0) return -1;
    pthread_mutex_lock(&g_mu);
    for (p = g_all; p; p = p->all_next) {
        if (p->id == job_id) {
            st = p->status;
            break;
        }
    }
    pthread_mutex_unlock(&g_mu);
    return st;
}

int tts_worker_pending(void) {
    int n;
    pthread_mutex_lock(&g_mu);
    n = g_queued; /* job đang Generate không tính là pending */
    pthread_mutex_unlock(&g_mu);
    return n;
}

void tts_worker_clear(void) {
    Job *p;
    Job *q;
    pthread_mutex_lock(&g_mu);
    for (p = g_all; p; p = p->all_next) {
        if (p->status == JOB_RUNNING) {
            p->status = JOB_SKIPPED;
            if (p->path) remove(p->path); /* ENOENT là bình thường — nuốt lỗi */
        }
    }
    /* Bỏ hàng đợi: worker sẽ thấy status=3 và skip (không Generate) */
    g_head = NULL;
    g_tail = NULL;
    g_queued = 0;
    /* Giữ node in_flight (worker còn trỏ tới), free phần còn lại */
    q = g_all;
    g_all = NULL;
    g_all_count = 0;
    while (q) {
        Job *n = q->all_next;
        if (q->in_flight) {
            q->all_next = g_all;
            g_all = q;
            g_all_count++;
        } else {
            job_free(q);
        }
        q = n;
    }
    pthread_mutex_unlock(&g_mu);
}

void tts_worker_shutdown(void) {
    int started;
    pthread_mutex_lock(&g_mu);
    started = g_started;
    g_stop = 1;
    pthread_mutex_unlock(&g_mu);
    if (started) {
        pthread_cond_broadcast(&g_cv);
        pthread_join(g_thread, NULL); /* chờ Generate đang chạy xong → an toàn UAF */
    }
    pthread_mutex_lock(&g_mu);
    free_all_locked();
    g_started = 0;
    g_stop = 0;
    g_tts = NULL;
    pthread_mutex_unlock(&g_mu);
}
