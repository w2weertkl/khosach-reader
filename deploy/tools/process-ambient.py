#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Gia công bản thu thật từ data/ambient-src/ → data/ambient/<cat>.ogg (V2).

Quy trình mỗi file nguồn:
  1. decode → mono 44.1kHz f32
  2. chọn cửa sổ 60s điển hình (RMS gần trung vị, tránh nổ/lách, khớp đầu/đuôi)
  3. loop equal-power crossfade 1.5s (đuôi → đầu, không kêu tách)
  4. loudnorm → -16 LUFS / TP -1.5 (2-pass tuyến tính → dynamic nếu hụt →
     volume+alimiter nếu vẫn lệch >1 LU)
  5. encode OGG q5 → ĐO lại; peak > -0.5dB (vorbis overshoot) → hạ gain + encode lại
  6. gate trên FILE TẠM — ĐẠT mới move vào data/ambient/; trượt → thử ứng viên kế;
     hết ứng viên → khôi phục file cũ, thiếu thì sinh lại bản procedural (gen-ambient).
  7. ghi data/ambient/CREDITS.md

Chạy qua tools/process-ambient.sh (docker: ffmpeg + python3 + numpy).
"""
import importlib.util
import json
import math
import os
import re
import shutil
import subprocess
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
SRC = os.path.join(ROOT, "data", "ambient-src")
DST = os.path.join(ROOT, "data", "ambient")
TMPD = "/tmp/opencode"

SR = 44100
LOOP_S = 60
XF_S = 1.5
TARGET_LUFS = -16.0
TARGET_TP = -1.5
PEAK_MAX = -0.5  # OGG decode phải ≤ đây (chừa chỗ vorbis overshoot)

# Ưu tiên theo tên/mục đích — file kế chỉ dùng khi file trước TRƯỢT ngưỡng.
PREFERRED = {
    "rain": [
        "Rain_on_leaves_%28Gravity_Sound%29.wav",
        "Rain_against_the_window.ogg",
        "Rain_%281%29.ogg",
    ],
    "sea": [
        "Oceanwavescrushing.ogg",
        "On_a_pebble_beach.ogg",
    ],
    "forest": [
        "Royal_Natal_National_Park_dawn_chorus_%28W1CDR0001146_BD3%29.ogg",
        "RainforestDawnChorus_Selaliparai_DM.ogg",
    ],
    "stream": [
        "433589_jackthemurray_stream-river-water-up-close.wav",
        "Water_flowing_pouring_trickling.ogg",
    ],
    "fire": [
        "WWS_Bonfireburning.ogg",
        "Bones_breaking_wood_fire_ice_crackling.ogg",
    ],
}

# Ngưỡng nghiệm thu trên OGG thành phẩm — hiệu chỉnh cho BẢN THU THẬT.
# - seam_step = bậc thang max quanh điểm nối / p99.9 toàn file → gate chống KÊU TẠCH.
# - seam_rms: join YÊN là bình thường (nội dung động); chỉ chặn join ồn >2 lần.
# - rain thật nghiêng mid (không ép hi như bản procedural).
GATES = {
    "rain":   dict(seam_step=1.6, seam_rms=(0.10, 2.0), lufs=(-18.0, -14.5),
                   peak=0.0, mid_min=25.0),
    "sea":    dict(seam_step=1.6, seam_rms=(0.10, 2.0), lufs=(-18.0, -14.5),
                   peak=0.0, mid_min=18.0),
    "forest": dict(seam_step=1.6, seam_rms=(0.10, 2.0), lufs=(-18.0, -14.5),
                   peak=0.0, mid_min=8.0),
    "stream": dict(seam_step=1.6, seam_rms=(0.10, 2.0), lufs=(-18.0, -14.5),
                   peak=0.0, midhi_min=50.0),
    "fire":   dict(seam_step=1.6, seam_rms=(0.10, 2.0), lufs=(-18.0, -14.5),
                   peak=0.0, mid_min=5.0, crest_min=10.0),
}


def run(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, **kw)


def decode(path):
    r = run(["ffmpeg", "-v", "error", "-i", path, "-f", "f32le", "-ac", "1",
             "-ar", str(SR), "-"])
    if r.returncode != 0:
        raise RuntimeError("decode fail %s: %s" % (path, r.stderr[:300]))
    return np.frombuffer(r.stdout, dtype=np.float32).astype(np.float64)


def pick_window(x):
    """Chọn cửa sổ LOOP_S điển hình: RMS gần median, tránh nổ/lách to,
    và HEAD/TAIL khớp nhau (nơi equal-power xfade nối → loop êm)."""
    n = len(x)
    loop_n = int(LOOP_S * SR)
    xf_n = int(XF_S * SR)
    if n <= loop_n + xf_n:
        return 0, n
    hops = list(range(0, n - loop_n, SR))
    best, best_score = hops[0], 1e9
    med_db = 20 * math.log10(np.sqrt(np.mean(x ** 2)) + 1e-12)
    for h in hops:
        w = x[h:h + loop_n]
        r = np.sqrt(np.mean(w ** 2)) + 1e-12
        rms_db = 20 * math.log10(r)
        crest = 20 * math.log10((np.max(np.abs(w)) + 1e-12) / r)
        head = x[h:h + xf_n]
        tail = x[h + loop_n:h + loop_n + xf_n]
        hr = np.sqrt(np.mean(head ** 2)) + 1e-12
        tr = np.sqrt(np.mean(tail ** 2)) + 1e-12
        mismatch = abs(20 * math.log10(hr) - 20 * math.log10(tr))
        quiet = max(0.0, -48.0 - 20 * math.log10(max(hr, tr)))
        score = (abs(rms_db - med_db)
                 + max(0.0, crest - 26.0) * 0.5
                 + mismatch * 1.5
                 + quiet * 2.0)
        if score < best_score:
            best, best_score = h, score
    return best, best + loop_n + xf_n


def make_loop(x):
    """Equal-power crossfade đuôi→đầu (x dài hơn loop đúng XF_S)."""
    n = len(x) - int(XF_S * SR)
    xf = len(x) - n
    out = np.empty(n)
    t = (np.arange(xf) + 1) / (xf + 1)
    out[:xf] = x[:xf] * np.sin(np.pi / 2 * t) + x[n:n + xf] * np.cos(np.pi / 2 * t)
    out[xf:] = x[xf:n]
    peak = np.max(np.abs(out))
    if peak > 0:
        out *= 0.95 / peak
    return out


def write_wav(path, x):
    import struct
    import wave
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(b"".join(
            struct.pack("<h", int(max(-1.0, min(1.0, float(v))) * 32767))
            for v in x))


def measure_lufs(path):
    r = run(["ffmpeg", "-nostdin", "-v", "info", "-i", path,
             "-af", "loudnorm=I=%f:TP=%f:print_format=json" % (TARGET_LUFS, TARGET_TP),
             "-f", "null", "-"])
    txt = r.stderr.decode(errors="replace")
    js = txt[txt.rfind("{"):txt.rfind("}") + 1]
    return float(json.loads(js)["input_i"])


def loudnorm2(src_wav, dst_wav):
    """Đưa loudness về -16 LUFS, giữ TP -1.5: tuyến tính → dynamic → volume+alimiter."""
    p1 = run(["ffmpeg", "-nostdin", "-v", "info", "-i", src_wav,
              "-af", "loudnorm=I=%f:TP=%f:LRA=11:print_format=json" % (TARGET_LUFS, TARGET_TP),
              "-f", "null", "-"])
    txt = p1.stderr.decode(errors="replace")
    js = txt[txt.rfind("{"):txt.rfind("}") + 1]
    try:
        m = json.loads(js)
        af = ("loudnorm=I=%f:TP=%f:LRA=11:measured_I=%s:measured_TP=%s:"
              "measured_LRA=%s:measured_thresh=%s:offset=%s:linear=true"
              % (TARGET_LUFS, TARGET_TP, m["input_i"], m["input_tp"], m["input_lra"],
                 m["input_thresh"], m["target_offset"]))
        r = run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", src_wav, "-af", af, dst_wav])
        ok = r.returncode == 0
    except Exception:
        ok = False
    if not ok:
        run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", src_wav,
             "-af", "loudnorm=I=%f:TP=%f:LRA=11" % (TARGET_LUFS, TARGET_TP), dst_wav])
        return
    # Tuyến tính bị TP kẹp gain (crest cao) → hụt >1.5 LU → dynamic single-pass
    try:
        if abs(measure_lufs(dst_wav) - TARGET_LUFS) > 1.5:
            run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", src_wav,
                 "-af", "loudnorm=I=%f:TP=%f:LRA=11" % (TARGET_LUFS, TARGET_TP), dst_wav])
    except Exception:
        pass
    # Vẫn lệch >1 LU → volume + alimiter (ceiling -3dB sample)
    try:
        m3 = measure_lufs(dst_wav)
        if abs(m3 - TARGET_LUFS) > 1.0:
            tmp = dst_wav + ".g.wav"
            run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", dst_wav,
                 "-af", ("volume=%+.2fdB,alimiter=limit=0.70" % (TARGET_LUFS - m3)), tmp])
            os.replace(tmp, dst_wav)
    except Exception:
        pass


def encode_ogg(wav, ogg):
    r = run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", wav,
             "-c:a", "libvorbis", "-q:a", "5", "-ac", "1", "-ar", str(SR), ogg])
    if r.returncode != 0:
        raise RuntimeError("encode fail: " + r.stderr.decode(errors="replace")[:300])


def encode_checked(ln_wav, ogg):
    """Encode + đo; nếu peak decode > PEAK_MAX (vorbis overshoot) → hạ gain, encode lại."""
    encode_ogg(ln_wav, ogg)
    m = measure(ogg)
    tries = 0
    while m["peak_db"] > PEAK_MAX and tries < 3:
        tries += 1
        gain = (PEAK_MAX - 0.3) - m["peak_db"]  # chốt decoded ≤ -0.3dB
        tmp = ln_wav + ".pk.wav"
        run(["ffmpeg", "-nostdin", "-v", "error", "-y", "-i", ln_wav,
             "-af", "volume=%.2fdB" % gain, tmp])
        os.replace(tmp, ln_wav)
        encode_ogg(ln_wav, ogg)
        m = measure(ogg)
    return m


def measure(ogg):
    x = decode(ogg)
    n = len(x)
    rms = float(np.sqrt(np.mean(x ** 2))) + 1e-12
    peak = float(np.max(np.abs(x)))
    crest = 20 * math.log10((peak + 1e-12) / rms)
    W = int(0.02 * SR)
    seam = np.concatenate([x[-W:], x[:W]])
    sr_seam = float(np.sqrt(np.mean(seam ** 2)))
    rng = np.random.RandomState(7)
    ref = [np.sqrt(np.mean(x[i:i + W] ** 2)) for i in rng.randint(0, n - W, 60)]
    seam_ratio = sr_seam / (float(np.median(ref)) + 1e-12)
    # Click test: bậc thang max quanh điểm nối vs p99.9 bậc thang toàn file
    d_seam = float(np.max(np.abs(np.diff(seam))))
    ref_step = float(np.percentile(np.abs(np.diff(x)), 99.9))
    seam_step = d_seam / (ref_step + 1e-12)
    N = 8192
    S = np.zeros(N // 2 + 1)
    cnt = 0
    for i in range(0, n - N, N * 4):
        S += np.abs(np.fft.rfft(x[i:i + N] * np.hanning(N))) ** 2
        cnt += 1
    S /= max(cnt, 1)
    f = np.fft.fftfreq(N, 1 / SR)[:N // 2 + 1]
    tot = float(S.sum()) + 1e-12

    def band(a, b):
        m = (f >= a) & (f < b)
        return 100.0 * float(S[m].sum()) / tot
    try:
        lufs = measure_lufs(ogg)
    except Exception:
        lufs = float("nan")
    return dict(sec=n / SR, rms_db=20 * math.log10(rms), peak_db=20 * math.log10(peak),
                crest=crest, seam=seam_ratio, seam_step=seam_step, lufs=lufs,
                lo=band(20, 300), mid=band(300, 3000), hi=band(3000, 11025),
                midhi=band(300, 11025))


def gate(cat, m):
    g = GATES[cat]
    fails = []
    if m["seam_step"] > g["seam_step"]:
        fails.append("seam_step=%.2f>%s" % (m["seam_step"], g["seam_step"]))
    if not (g["seam_rms"][0] <= m["seam"] <= g["seam_rms"][1]):
        fails.append("seam_rms=%.2f" % m["seam"])
    if not (g["lufs"][0] <= m["lufs"] <= g["lufs"][1]):
        fails.append("lufs=%.1f" % m["lufs"])
    if m["peak_db"] > g["peak"]:
        fails.append("peak=%.1fdB" % m["peak_db"])
    if "hi_min" in g and m["hi"] < g["hi_min"]:
        fails.append("hi=%.1f%%<%s" % (m["hi"], g["hi_min"]))
    if "mid_min" in g and m["mid"] < g["mid_min"]:
        fails.append("mid=%.1f%%<%s" % (m["mid"], g["mid_min"]))
    if "midhi_min" in g and m["midhi"] < g["midhi_min"]:
        fails.append("midhi=%.1f%%<%s" % (m["midhi"], g["midhi_min"]))
    if "crest_min" in g and m["crest"] < g["crest_min"]:
        fails.append("crest=%.1f<%s" % (m["crest"], g["crest_min"]))
    return fails


def credits_for(cat, fname):
    path = os.path.join(SRC, "CREDITS-src.md")
    if not os.path.exists(path):
        return None
    lines = open(path).read().splitlines()
    for i, ln in enumerate(lines):
        if ln.startswith("- **%s** — `%s`" % (cat, fname)):
            page = ""
            if i + 1 < len(lines) and "Nguồn:" in lines[i + 1]:
                page = lines[i + 1].split("Nguồn:")[-1].strip()
            return ln[2:].strip(), page
    return None


def regen_procedural(cat, dst_ogg):
    """Sinh lại bản procedural cho 1 nhóm (fallback khi không có nguồn thật đạt)."""
    spec = importlib.util.spec_from_file_location("gen_ambient", os.path.join(HERE, "gen-ambient.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    seeds = {"rain": 11, "forest": 22, "sea": 33, "stream": 44, "fire": 55}
    fns = {"rain": mod.gen_rain, "forest": mod.gen_forest, "sea": mod.gen_sea,
           "stream": mod.gen_stream, "fire": mod.gen_fire}
    samples = fns[cat](__import__("random").Random(seeds[cat]))
    tmp_wav = os.path.join(TMPD, "_fb_%s.wav" % cat)
    ln_wav = os.path.join(TMPD, "_fb_%s_ln.wav" % cat)
    mod.write_wav(tmp_wav, samples)
    loudnorm2(tmp_wav, ln_wav)
    encode_checked(ln_wav, dst_ogg)
    print("[FALLBACK] %s: đã sinh lại bản procedural (gen-ambient.py)" % cat)


def main():
    os.makedirs(DST, exist_ok=True)
    os.makedirs(TMPD, exist_ok=True)
    results = {}
    for cat, candidates in PREFERRED.items():
        final = os.path.join(DST, cat + ".ogg")
        keep = os.path.join(TMPD, "_keep_%s.ogg" % cat)  # bản cũ trước khi run
        if os.path.exists(final):
            shutil.copy2(final, keep)
        tmp_ogg = os.path.join(TMPD, "_cand_%s.ogg" % cat)
        chosen = None
        for fname in candidates:
            src = os.path.join(SRC, fname)
            if not os.path.exists(src):
                print("[SKIP] thiếu nguồn:", fname)
                continue
            try:
                x = decode(src)
                if len(x) < int(30 * SR):
                    print("[BỎ] quá ngắn (%.1fs): %s" % (len(x) / SR, fname))
                    continue
                a, b = pick_window(x)
                loop = make_loop(x[a:b])
                tmp_wav = os.path.join(TMPD, "_raw_%s.wav" % cat)
                ln_wav = os.path.join(TMPD, "_ln_%s.wav" % cat)
                write_wav(tmp_wav, loop)
                loudnorm2(tmp_wav, ln_wav)
                m = encode_checked(ln_wav, tmp_ogg)
                fails = gate(cat, m)
                print("[%-6s] %-56s %s" % (cat, fname[:56],
                      ("ĐẠT · step=%.2f seam=%.2f lufs=%.1f peak=%.1f mid=%d%%"
                       % (m["seam_step"], m["seam"], m["lufs"], m["peak_db"], m["mid"]))
                      if not fails else "TRƯỢT: " + ", ".join(fails)))
                if not fails:
                    chosen = (fname, m)
                    break
            except Exception as e:
                print("[LỖI] %s → %s" % (fname, e))
        if chosen:
            shutil.copy2(tmp_ogg, final)  # copy2 thay vì replace: /tmp ↔ /w khác thiết bị
            os.remove(tmp_ogg)
            results[cat] = chosen
        else:
            # KHÔNG để file trượt thành thành phẩm: khôi phục bản cũ / sinh procedural
            if os.path.exists(keep):
                shutil.copy2(keep, final)
                print("[FALLBACK] %s: giữ bản cũ có trong data/ambient/" % cat)
            elif not os.path.exists(final):
                regen_procedural(cat, final)
        for p in (keep, tmp_ogg):
            if os.path.exists(p):
                os.remove(p)

    # CREDITS cho file thành phẩm
    out = ["# Nguồn âm thanh — Âm thanh trí tuệ (V2)",
           "",
           "Các OGG trong thư mục này là bản thu thật từ Wikimedia Commons, đã gia công:",
           "loop crossfade 1.5s · mono 44.1kHz · loudnorm ~-16 LUFS · OGG Vorbis q5.",
           "Có thể thay bằng file .ogg CÙNG TÊN (bản thu của bạn) — app tự nhận.",
           ""]
    import urllib.parse as _up
    for cat, (fname, _) in sorted(results.items()):
        pretty = _up.unquote(fname)
        info = credits_for(cat, fname)
        if info:
            out.append("- `%s.ogg` ← %s" % (cat, info[0].replace("`%s`" % fname, "`%s`" % pretty)))
            if info[1]:
                out.append("  %s" % info[1])
        else:
            out.append("- `%s.ogg` ← `%s` (xem data/ambient-src/CREDITS-src.md)" % (cat, pretty))
    out.append("- Các âm còn lại (nếu có) là bản tổng hợp thủ tục (tools/gen-ambient.py) — không nguồn ngoài.")
    with open(os.path.join(DST, "CREDITS.md"), "w") as f:
        f.write("\n".join(out) + "\n")

    print("\n=== THÀNH PHẨM (đo lại từ file trên đĩa) ===")
    all_ok = True
    for cat in sorted(GATES):
        p = os.path.join(DST, cat + ".ogg")
        if os.path.exists(p):
            m = measure(p)
            fails = gate(cat, m)
            all_ok = all_ok and not fails
            print("%-7s %5.1fs  lufs=%6.1f  peak=%5.1fdB  step=%.2f seam=%.2f  lo/mid/hi=%4.1f/%4.1f/%4.1f%%  crest=%4.1fdB  %.0fKB  %s"
                  % (cat, m["sec"], m["lufs"], m["peak_db"], m["seam_step"], m["seam"],
                     m["lo"], m["mid"], m["hi"], m["crest"],
                     os.path.getsize(p) / 1024, "OK" if not fails else "FAIL:" + ",".join(fails)))
        else:
            all_ok = False
            print("%-7s THIẾU FILE" % cat)
    total = sum(os.path.getsize(os.path.join(DST, c + ".ogg"))
                for c in GATES if os.path.exists(os.path.join(DST, c + ".ogg")))
    print("tổng size: %.2f MB" % (total / 1048576))
    sys.exit(0 if all_ok else 1)


if __name__ == "__main__":
    main()
