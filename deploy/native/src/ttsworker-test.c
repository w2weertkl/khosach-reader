/*
 * ttsworker-test.c — harness host (x86_64) cho ttsworker.c, dùng MOCK sherpa.
 *
 * Mục đích: bắt bug queue/status/clear/shutdown/sid/speed TRƯỚC khi build ARM
 * (build lần đầu mất 1–3h). Không nằm trong APK, không nằm trong bundle.
 *
 * Chạy: bash deploy/native/build-ttsworker.sh host-test
 * (script tự gcc ttsworker.c + file này, rồi chạy)
 *
 * Kiểm:
 *  1. init(NULL) = -1 · submit trước init = -1
 *  2. submit_ex truyền ĐÚNG sid + speed xuống Generate (contract 17/11)
 *  3. status 0 → 1, file wav được tạo
 *  4. submit 2-arg = submit_ex(1.0, sid 0)
 *  5. queue nhiều job (prefetch 5) · FIFO · pending() = số job chờ
 *  6. clear() giữa chừng: status → 3, file bị remove (kể cả job đang Generate)
 *  7. shutdown() join sạch · submit sau shutdown = -1 · init lại được · init tts khác = restart
 */

#define _POSIX_C_SOURCE 200809L

#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

typedef struct SherpaOnnxOfflineTts SherpaOnnxOfflineTts;
typedef struct {
    const float *samples;
    int32_t n;
    int32_t sample_rate;
} SherpaOnnxGeneratedAudio;

/* ---- API shim (định nghĩa trong ttsworker.c) ---- */
int tts_worker_init(void *tts);
int tts_worker_submit(const char *text, const char *out_path);
int tts_worker_submit_ex(const char *text, const char *out_path, float speed, int32_t sid);
int tts_worker_status(int job_id);
int tts_worker_pending(void);
void tts_worker_clear(void);
void tts_worker_shutdown(void);

/* ---- MOCK sherpa ---- */
static int g_delay_ms = 0;
static int g_calls = 0;
static char g_last_text[256];
static float g_last_speed = -1;
static int32_t g_last_sid = -999;
static int g_order[64];
static int g_order_n = 0;
static float g_pcm[160];

static void msleep(int ms) {
    struct timespec ts;
    ts.tv_sec = ms / 1000;
    ts.tv_nsec = (long)(ms % 1000) * 1000000L;
    nanosleep(&ts, NULL);
}

SherpaOnnxGeneratedAudio *SherpaOnnxOfflineTtsGenerate(
    const SherpaOnnxOfflineTts *tts, const char *text, int32_t sid, float speed) {
    SherpaOnnxGeneratedAudio *a;
    (void)tts;
    g_calls++;
    g_last_speed = speed;
    g_last_sid = sid;
    snprintf(g_last_text, sizeof(g_last_text), "%s", text ? text : "(null)");
    if (g_order_n < (int)(sizeof(g_order) / sizeof(g_order[0]))) {
        g_order[g_order_n++] = atoi(text ? text : "0");
    }
    if (g_delay_ms > 0) msleep(g_delay_ms);
    a = (SherpaOnnxGeneratedAudio *)calloc(1, sizeof(*a));
    if (!a) return NULL;
    a->samples = g_pcm;
    a->n = (int32_t)(sizeof(g_pcm) / sizeof(g_pcm[0]));
    a->sample_rate = 22050;
    return a;
}

void SherpaOnnxDestroyOfflineTtsGeneratedAudio(SherpaOnnxGeneratedAudio *a) { free(a); }

int32_t SherpaOnnxWriteWave(const float *samples, int32_t n, int32_t sample_rate,
                            const char *filename) {
    FILE *f;
    (void)samples;
    (void)n;
    (void)sample_rate;
    f = fopen(filename, "wb");
    if (!f) return 0;
    fwrite("RIFFmock", 1, 8, f);
    fclose(f);
    return 1;
}

/* ---- harness ---- */
static int g_fail = 0;
static void check(int cond, const char *what) {
    printf("  %s  %s\n", cond ? "OK  " : "FAIL", what);
    if (!cond) g_fail++;
}

static int wait_status(int id, int want, int timeout_ms) {
    int waited = 0;
    while (waited < timeout_ms) {
        if (tts_worker_status(id) == want) return 1;
        msleep(10);
        waited += 10;
    }
    printf("  ... status(id=%d) = %d, chờ %d nhưng hết %dms\n", id,
           tts_worker_status(id), want, timeout_ms);
    return 0;
}

static int file_exists(const char *p) {
    FILE *f = fopen(p, "rb");
    if (!f) return 0;
    fclose(f);
    return 1;
}

int main(void) {
    char p1[] = "/tmp/opencode/ttsprobe/job_1.wav";
    char p2[] = "/tmp/opencode/ttsprobe/job_2.wav";
    char p3[] = "/tmp/opencode/ttsprobe/job_3.wav";
    char p4[] = "/tmp/opencode/ttsprobe/job_4.wav";
    char p5[] = "/tmp/opencode/ttsprobe/job_5.wav";
    char fake_tts = 0; /* pointer giả — mock không deref */
    int id, ok;

    remove(p1);
    remove(p2);
    remove(p3);
    remove(p4);
    remove(p5);

    printf("ttsworker host-test (mock sherpa)\n");
    check(tts_worker_init(NULL) == -1, "init(NULL) = -1");
    check(tts_worker_submit_ex("x", p1, 1.0f, 0) == -1, "submit trước init = -1");

    check(tts_worker_init(&fake_tts) == 0, "init(ptr) = 0");

    /* 1) sid + speed passthrough (contract 17/11) */
    g_delay_ms = 0;
    id = tts_worker_submit_ex("1", p1, 1.25f, 3);
    check(id >= 1, "submit_ex trả job_id >= 1");
    check(wait_status(id, 1, 2000) == 1, "status 0 → 1 (synth xong)");
    check(g_last_sid == 3, "sid=3 truyền xuống Generate (không hardcode 0)");
    check(g_last_speed > 1.24f && g_last_speed < 1.26f, "speed=1.25 truyền xuống Generate");
    check(strcmp(g_last_text, "1") == 0, "text nguyên vẹn");
    check(file_exists(p1) == 1, "file wav được tạo");

    /* 2) submit 2-arg = submit_ex(...,1.0,0) */
    id = tts_worker_submit("2", p2);
    check(id >= 1, "submit 2-arg trả job_id");
    check(wait_status(id, 1, 2000) == 1, "submit 2-arg xong");
    check(g_last_sid == 0, "submit 2-arg → sid 0");
    check(g_last_speed > 0.99f && g_last_speed < 1.01f, "submit 2-arg → speed 1.0");

    /* 3) queue sâu + FIFO + pending() */
    g_delay_ms = 120;
    g_order_n = 0;
    id = tts_worker_submit("11", p1);
    (void)tts_worker_submit("12", p2);
    (void)tts_worker_submit("13", p3);
    (void)tts_worker_submit("14", p4);
    (void)tts_worker_submit("15", p5);
    ok = tts_worker_pending();
    check(ok >= 3 && ok <= 5, "pending() đếm job chờ (3..5)");
    check(wait_status(id, 1, 3000) == 1, "job đầu xong");
    msleep(900);
    check(g_order_n == 5 && g_order[0] == 11 && g_order[4] == 15, "5 job chạy FIFO đúng thứ tự");

    /* 4) clear() khi đang Generate + còn queue */
    g_delay_ms = 400;
    id = tts_worker_submit("21", p1); /* sẽ in_flight */
    msleep(60);
    (void)tts_worker_submit("22", p2);
    (void)tts_worker_submit("23", p3);
    tts_worker_clear();
    check(tts_worker_status(id) == 3 || tts_worker_status(id) == 1,
          "clear(): job đang chạy → 3 (hoặc 1 nếu vừa xong)");
    msleep(700); /* để job in-flight kết thúc */
    check(tts_worker_status(id) == 3, "sau clear, job in-flight = 3 (đã bỏ)");
    check(file_exists(p1) == 0, "clear(): file wav bị remove");
    check(file_exists(p2) == 0 && file_exists(p3) == 0, "clear(): file job chờ bị remove");

    /* 5) submit lại sau clear vẫn chạy */
    g_delay_ms = 0;
    id = tts_worker_submit("31", p4);
    check(id >= 1 && wait_status(id, 1, 2000) == 1, "sau clear: submit mới vẫn xong");

    /* 6) status id lạ */
    check(tts_worker_status(999999) == -1, "status(id lạ) = -1");

    /* 7) shutdown sạch + init lại được */
    tts_worker_shutdown();
    tts_worker_shutdown(); /* gọi 2 lần không crash */
    check(tts_worker_submit_ex("x", p1, 1.0f, 0) == -1, "submit sau shutdown = -1");
    check(tts_worker_init(&fake_tts) == 0, "init lại sau shutdown = 0");

    /* 8) init tts KHÁC → restart (không treo, không UAF) */
    {
        char other = 0;
        check(tts_worker_init(&other) == 0, "init tts khác → restart OK");
        g_delay_ms = 0;
        id = tts_worker_submit("41", p5);
        check(id >= 1 && wait_status(id, 1, 2000) == 1, "restart: job chạy bình thường");
    }

    tts_worker_shutdown();
    printf("RESULT: %d failed\n", g_fail);
    return g_fail == 0 ? 0 : 1;
}
