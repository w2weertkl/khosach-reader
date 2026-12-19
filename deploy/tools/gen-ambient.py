#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Sinh 5 file âm thanh ambient cho V2 (offline, loop seamless).

Chạy từ deploy/:
    python3 tools/gen-ambient.py          # → data/ambient/*.wav
    bash tools/encode-ambient.sh          # → data/ambient/*.ogg (ffmpeg trong docker)

5 âm: rain (mưa), forest (rừng), sea (biển), stream (suối), fire (lò sưởi).
Tổng hợp thủ tục (stdlib, seed cố định → kết quả lặp lại được). Loop 60s,
crossfade equal-power 1.5s nối đuôi → đầu → không nghe tiếng đứt.

CHỈ dùng python3 stdlib — không numpy.
"""
import math
import os
import random
import struct
import wave

SR = 22050          # Hz (mono)
LOOP_S = 60         # thời lượng loop (giây)
XF_S = 1.5          # crossfade (giây)
PEAK = 0.95         # chuẩn hoá đỉnh

OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "data", "ambient")

# ----------------------------------------------------------------- helpers


def smooth_noise(n, rate_hz, rnd):
    """Noise tần số thấp (linear interp giữa các mốc random) — làm LFO/độ nhớt."""
    step = SR / float(rate_hz)
    m = int(n / step) + 3
    keys = [rnd.uniform(-1.0, 1.0) for _ in range(m)]
    out = [0.0] * n
    for i in range(n):
        pos = i / step
        j = int(pos)
        frac = pos - j
        out[i] = keys[j] * (1.0 - frac) + keys[j + 1] * frac
    return out


def one_pole_lp(x, a):
    y = 0.0
    out = [0.0] * len(x)
    for i in range(len(x)):
        y += a * (x[i] - y)
        out[i] = y
    return out


def one_pole_hp(x, a):
    """hp = x - lp(x, a)."""
    y = 0.0
    out = [0.0] * len(x)
    for i in range(len(x)):
        y += a * (x[i] - y)
        out[i] = x[i] - y
    return out


def add_burst(out, start, length, amp, tone, rnd, decay=0.3, hp=False):
    """Burst ngắn (giọt mưa / nổ lò sưởi) — env suy giảm exp, dừng khi vượt biên."""
    n = len(out)
    yprev = 0.0
    ph = rnd.uniform(0.0, 6.283)
    w = 2.0 * math.pi * tone / SR
    for k in range(length):
        idx = start + k
        if idx >= n:
            break
        env = math.exp(-k / (length * decay))
        white = rnd.uniform(-1.0, 1.0)
        sig = white
        if hp:  # nhấn cao tần cho tiếng nổ
            sig = white - yprev
            yprev = white
        tone_part = math.sin(ph + w * k) * 0.6
        out[idx] += amp * env * (sig * 0.7 + tone_part)


def add_chirp(out, start, f0, f1, dur, amp):
    """Tiếng chim hót — quét tần số + rung nhẹ, envelope sin."""
    n = len(out)
    L = int(dur * SR)
    ph = 0.0
    for k in range(L):
        idx = start + k
        if idx >= n:
            break
        t = k / float(L)
        f = f0 + (f1 - f0) * math.sin(math.pi * t)   # hốt lên rồi tụt xuống
        f += 50.0 * math.sin(2.0 * math.pi * 9.0 * k / SR)
        ph += 2.0 * math.pi * f / SR
        env = math.sin(math.pi * t) ** 1.4
        out[idx] += amp * env * math.sin(ph)


def finish(buf, n, xf):
    """Crossfade equal-power đuôi→đầu: out[i<xf] = D[i]*sin + D[n+i]*cos."""
    out = [0.0] * n
    for i in range(xf):
        t = (i + 1) / float(xf + 1)
        a = math.sin(math.pi / 2 * t)   # head fade-in
        b = math.cos(math.pi / 2 * t)   # tail fade-out
        out[i] = buf[i] * a + buf[n + i] * b
    for i in range(xf, n):
        out[i] = buf[i]
    # chuẩn hoá đỉnh
    peak = max(1e-9, max(abs(v) for v in out))
    g = PEAK / peak
    return [v * g for v in out]


def write_wav(path, samples):
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(b"".join(
            struct.pack("<h", int(max(-1.0, min(1.0, v)) * 32767)) for v in samples))
    print("  → %s (%.1f MB)" % (os.path.basename(path),
                                os.path.getsize(path) / 1048576.0))


# ------------------------------------------------------------------ 5 âm


def gen_rain(rnd):
    n = int(LOOP_S * SR)
    N = n + int(XF_S * SR)
    out = [0.0] * N
    # nền: white noise hơi mềm (lp 8k)
    y = 0.0
    for i in range(N):
        y += 0.85 * (rnd.uniform(-1.0, 1.0) - y)
        out[i] = y * 0.45
    # giọt mưa: ~80/s, 4–16ms, tone 1.8–6.5k
    for _ in range(int(LOOP_S * 80)):
        st = rnd.randrange(N)
        add_burst(out, st, int(rnd.uniform(0.004, 0.016) * SR),
                  rnd.uniform(0.03, 0.16), rnd.uniform(1800, 6500), rnd, 0.35)
    # thỉnh thoảng có giọt to (tàn mái tôn)
    for _ in range(int(LOOP_S * 3)):
        st = rnd.randrange(N)
        add_burst(out, st, int(rnd.uniform(0.01, 0.03) * SR),
                  rnd.uniform(0.2, 0.35), rnd.uniform(900, 2200), rnd, 0.4)
    return finish(out, n, int(XF_S * SR))


def gen_forest(rnd):
    n = int(LOOP_S * SR)
    N = n + int(XF_S * SR)
    # gió qua lá: bandpass noise, biên độ biến thiên chậm
    white = [rnd.uniform(-1.0, 1.0) for _ in range(N)]
    band = one_pole_lp(one_pole_hp(white, 0.12), 0.55)
    mod = smooth_noise(N, 0.18, rnd)
    mod2 = smooth_noise(N, 0.07, rnd)
    out = [0.0] * N
    for i in range(N):
        m = 0.55 + 0.45 * (0.6 * mod[i] + 0.4 * mod2[i])
        m = max(0.05, m)
        rustle = band[i] * (0.5 + 0.5 * m)
        out[i] = rustle * 0.75 + white[i] * 0.06 * m * m + band[i] * 0.1
    # gió trầm thấp
    low = one_pole_lp(white, 0.03)
    for i in range(N):
        out[i] += low[i] * 0.35
    # chim hót rải rác (~14 con / phút)
    for _ in range(int(LOOP_S * 0.24)):
        st = rnd.randrange(0, N - int(1.2 * SR))
        add_chirp(out, st, rnd.uniform(2400, 3400), rnd.uniform(3800, 5200),
                  rnd.uniform(0.25, 0.7), rnd.uniform(0.05, 0.14))
    return finish(out, n, int(XF_S * SR))


def gen_sea(rnd):
    n = int(LOOP_S * SR)
    N = n + int(XF_S * SR)
    # brown noise (sóng) + LFO đợt sóng + bọt foam cao tần
    b = 0.0
    brown = [0.0] * N
    for i in range(N):
        b = b * 0.996 + rnd.uniform(-1.0, 1.0) * 0.06
        brown[i] = b
    brown = one_pole_lp(brown, 0.35)
    white = [rnd.uniform(-1.0, 1.0) for _ in range(N)]
    foam = one_pole_hp(white, 0.5)
    swell1 = smooth_noise(N, 0.10, rnd)
    swell2 = smooth_noise(N, 0.045, rnd)
    out = [0.0] * N
    for i in range(N):
        s = 0.5 + 0.5 * (0.65 * swell1[i] + 0.35 * swell2[i])
        s = max(0.03, s)
        out[i] = brown[i] * (0.55 + 0.75 * s) + foam[i] * (s ** 2.4) * 0.30
    # tiếng vỗ bọt thỉnh thoảng
    for _ in range(int(LOOP_S * 2)):
        st = rnd.randrange(N)
        add_burst(out, st, int(rnd.uniform(0.05, 0.15) * SR),
                  rnd.uniform(0.05, 0.12), rnd.uniform(700, 1600), rnd, 0.5)
    return finish(out, n, int(XF_S * SR))


def gen_stream(rnd):
    n = int(LOOP_S * SR)
    N = n + int(XF_S * SR)
    white = [rnd.uniform(-1.0, 1.0) for _ in range(N)]
    mid = one_pole_lp(one_pole_hp(white, 0.18), 0.62)   # dòng nước
    high = one_pole_hp(white, 0.6)                       # lấp lánh mặt nước
    gurgle = smooth_noise(N, 2.5, rnd)
    mod = smooth_noise(N, 0.4, rnd)
    out = [0.0] * N
    for i in range(N):
        g = 0.6 + 0.4 * gurgle[i]
        m = 0.7 + 0.3 * mod[i]
        out[i] = mid[i] * 0.85 * g * m + high[i] * 0.18 * g * g
    # tiếng "bloop" nhỏ (giọt rơi vào vũng)
    for _ in range(int(LOOP_S * 4)):
        st = rnd.randrange(N)
        add_burst(out, st, int(rnd.uniform(0.02, 0.06) * SR),
                  rnd.uniform(0.05, 0.13), rnd.uniform(300, 900), rnd, 0.45)
    return finish(out, n, int(XF_S * SR))


def gen_fire(rnd):
    n = int(LOOP_S * SR)
    N = n + int(XF_S * SR)
    # rumble lửa: brown thấp + hơi lửa cao tần nhẹ
    b = 0.0
    out = [0.0] * N
    for i in range(N):
        b = b * 0.99 + rnd.uniform(-1.0, 1.0) * 0.05
        out[i] = b
    out = one_pole_lp(out, 0.25)
    white = [rnd.uniform(-1.0, 1.0) for _ in range(N)]
    hiss = one_pole_hp(white, 0.55)
    flick = smooth_noise(N, 4.0, rnd)
    for i in range(N):
        f = 0.55 + 0.45 * flick[i]
        out[i] = out[i] * 1.4 + hiss[i] * 0.10 * max(0.0, f)
    # nổ lò sưởi: ~25/s nhỏ + thỉnh thoảng tiếng nổ to
    for _ in range(int(LOOP_S * 25)):
        st = rnd.randrange(N)
        add_burst(out, st, int(rnd.uniform(0.003, 0.02) * SR),
                  rnd.uniform(0.04, 0.20), rnd.uniform(600, 3000), rnd, 0.3, hp=True)
    for _ in range(int(LOOP_S * 2.5)):
        st = rnd.randrange(N)
        add_burst(out, st, int(rnd.uniform(0.02, 0.07) * SR),
                  rnd.uniform(0.25, 0.5), rnd.uniform(150, 600), rnd, 0.45)
    return finish(out, n, int(XF_S * SR))


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    jobs = [
        ("rain", gen_rain, 11),
        ("forest", gen_forest, 22),
        ("sea", gen_sea, 33),
        ("stream", gen_stream, 44),
        ("fire", gen_fire, 55),
    ]
    for name, fn, seed in jobs:
        print("sinh %s (seed=%d)…" % (name, seed))
        samples = fn(random.Random(seed))
        write_wav(os.path.join(OUT_DIR, name + ".wav"), samples)
    print("DONE → " + os.path.abspath(OUT_DIR))


if __name__ == "__main__":
    main()
