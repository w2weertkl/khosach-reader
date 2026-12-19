#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Tải model STT tiếng Việt (offline sherpa-onnx) → data/asr/.

Nguồn: release `asr-models` của k2-fsa/sherpa-onnx (bản đóng gói cho sherpa,
kèm tokens.txt) — KHÔNG tải bản huggingface gốc (cần convert metadata).

Model chốt (plan koreader-voice-input-viet §1.2):
  sherpa-onnx-zipformer-vi-30M-int8-2026-02-09
    - 30M tham số, int8, ~6000h giọng Việt (hynt/Zipformer-30M-RNNT-6000h)
    - archive 25.2MB → ~32MB sau bung

Khác với fetch-tts.py: THÊM verify sha256 của archive (release có publish) —
bổ sung an toàn so với pattern cũ (fetch-tts chỉ check file-exists).

Chạy từ deploy/:  python3 tools/fetch-asr.py
Yêu cầu: mạng + hashlib/stdllib. Tolerant: file đã có → bỏ qua (idempotent).
"""
import hashlib
import os
import shutil
import sys
import tarfile
import urllib.request

BASE = "https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/"
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.normpath(os.path.join(HERE, "..", "data", "asr"))

# (tên archive, sha256 của archive)
PACKS = [
    ("sherpa-onnx-zipformer-vi-30M-int8-2026-02-09.tar.bz2",
     "da8b637947091829d7ee9eda23da2a4ec7caa399233a3f4e34eb719fb2ea6b9b"),
]

# File PHẢI có sau khi bung (model + tokens) — dùng để verify cuối.
REQUIRED = [
    "encoder.int8.onnx",
    "decoder.onnx",
    "joiner.int8.onnx",
    "tokens.txt",
]

# Không stage/không giữ: test wav (chỉ để test host, không đưa vào APK).
DROP_DIRS = ["test_wavs"]


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def fetch(url, dest, expected_sha, tries=3):
    """Tải idempotent + verify sha256. File đã có mà hash đúng → skip."""
    if os.path.exists(dest):
        actual = sha256_file(dest)
        if actual == expected_sha:
            print(f"  đã có (sha256 OK): {os.path.basename(dest)}")
            return
        print(f"  đã có nhưng sha256 SAI → tải lại: {os.path.basename(dest)}")
        os.remove(dest)
    tmp = dest + ".part"
    for i in range(tries):
        try:
            print(f"  tải {os.path.basename(dest)} …")
            req = urllib.request.Request(url, headers={"User-Agent": "KhoSach-KOReader-V3"})
            with urllib.request.urlopen(req, timeout=120) as r, open(tmp, "wb") as f:
                shutil.copyfileobj(r, f)
            actual = sha256_file(tmp)
            if actual != expected_sha:
                raise ValueError(f"sha256 mismatch: {actual} != {expected_sha}")
            os.replace(tmp, dest)
            print(f"  sha256 OK: {actual[:16]}…")
            return
        except Exception as e:  # noqa: BLE001
            print(f"  lỗi ({i + 1}/{tries}): {e}")
            if i == tries - 1:
                raise
            import time
            time.sleep(3 * (i + 1))


def main():
    print(f"→ {OUT}")
    os.makedirs(OUT, exist_ok=True)

    # idempotent: đã đủ file model → không tải lại (G1: 0 re-download)
    if all(os.path.exists(os.path.join(OUT, fn)) for fn in REQUIRED):
        print("  đã đủ file model — bỏ qua tải (idempotent)")
        print("KẾT QUẢ: " + " ".join(f"{fn}=True" for fn in REQUIRED))
        print("Licence + attribution: data/asr/CREDITS.md (bắt buộc khi phân phối lại)")
        return 0

    for archive, sha in PACKS:
        archive_path = os.path.join(OUT, os.path.basename(archive))
        fetch(BASE + archive, archive_path, sha)

        # bung (idempotent: bung lại đè cũng không sao)
        print(f"  bung {os.path.basename(archive)} → {OUT}")
        with tarfile.open(archive_path, "r:bz2") as tf:
            names = tf.getnames()
            prefix = names[0].split("/")[0] + "/"
            for m in tf.getmembers():
                if not m.name.startswith(prefix):
                    continue
                rel = m.name[len(prefix):]
                if not rel or rel.endswith("/"):
                    continue
                # bỏ test_wavs/ (không stage vào APK)
                if rel.split("/")[0] in DROP_DIRS:
                    continue
                m.name = rel
                tf.extract(m, OUT)
        os.remove(archive_path)

    # verify cuối: đủ file model
    results = {}
    for fn in REQUIRED:
        results[fn] = os.path.exists(os.path.join(OUT, fn))
    ok = all(results.values())
    print("KẾT QUẢ: " + " ".join(f"{k}={v}" for k, v in results.items()))
    print("Licence + attribution: data/asr/CREDITS.md (bắt buộc khi phân phối lại)")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
