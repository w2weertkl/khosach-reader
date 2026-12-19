#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Tải model Piper TTS (đã qua audit licence) → data/tts/{vi,en,zh}/ + espeak-ng-data.

Nguồn: release `tts-models` của k2-fsa/sherpa-onnx (bản đã add metadata cho
sherpa, kèm tokens.txt) — KHÔNG tải bản từ huggingface (cần convert metadata).

Chỉ tải 3 model chốt theo GĐ1 audit (xem data/tts/CREDITS.md):
  vi: vits-piper-vi_VN-vais1000-medium      (CC BY 4.0)
  en: vits-piper-en_US-libritts_r-medium    (CC BY 4.0)
  zh: vits-piper-zh_CN-chaowen-medium       (CC0) + lexicon/fst
  chung: espeak-ng-data.tar.bz2             (GPL-3.0, dùng cho vi+en)

Chạy từ deploy/:  python3 tools/fetch-tts.py
Yêu cầu: mạng + urllib stdlib. Tolerant: file đã có → bỏ qua (idempotent).

2026-11-17 (Phương án B — giọng nam): thêm model vi ĐA GIỌNG csa-v3 từ Hugging Face
(CakeByVPBank, MIT, sid 2 = nam) + sinh tokens-csa.txt từ json. Model cũ vai1000
giữ lại làm fallback.
"""
import os
import shutil
import sys
import tarfile
import urllib.request

BASE = "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/"
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.normpath(os.path.join(HERE, "..", "data", "tts"))

# (tên archive, thư mục đích trong data/tts/, danh sách member cần bung)
PACKS = [
    ("vits-piper-vi_VN-vais1000-medium.tar.bz2", "vi", None),
    ("vits-piper-en_US-libritts_r-medium.tar.bz2", "en", None),
    ("vits-piper-zh_CN-chaowen-medium.tar.bz2", "zh", None),
    ("espeak-ng-data.tar.bz2", ".", ["espeak-ng-data"]),
]


def fetch(url, dest, tries=3):
    if os.path.exists(dest):
        print(f"  đã có: {os.path.basename(dest)}")
        return
    tmp = dest + ".part"
    for i in range(tries):
        try:
            print(f"  tải {os.path.basename(dest)} …")
            req = urllib.request.Request(url, headers={"User-Agent": "KhoSach-KOReader-V3"})
            with urllib.request.urlopen(req, timeout=120) as r, open(tmp, "wb") as f:
                shutil.copyfileobj(r, f)
            os.replace(tmp, dest)
            return
        except Exception as e:  # noqa: BLE001
            print(f"  lỗi ({i + 1}/{tries}): {e}")
            if i == tries - 1:
                raise
            import time
            time.sleep(3 * (i + 1))


# Model vi ĐA GIỌNG (Phương án B, duyệt 2026-11-17) — nguồn Hugging Face
# (không có trong release tts-models). MIT — credit: data/tts/CREDITS.md.
# tokens-csa.txt KHÔNG tải từ HF (không có) — sinh từ phoneme_id_map của json
# (verify-tts T5b check 161 dòng).
CSA_BASE = "https://huggingface.co/CakeByVPBank/piper-pgl-v4-vi_VN-version39_epoch39/resolve/main/"
CSA_FILES = [
    "vi_VN-csa-voice-piper-v3-medium.onnx",
    "vi_VN-csa-voice-piper-v3-medium.onnx.json",
]


def main():
    print(f"→ {OUT}")
    for archive, sub, members in PACKS:
        dest_dir = os.path.join(OUT, sub) if sub != "." else OUT
        os.makedirs(dest_dir, exist_ok=True)
        archive_path = os.path.join(dest_dir, os.path.basename(archive))
        fetch(BASE + archive, archive_path)

        # bung (idempotent: bung lại đè cũng không sao)
        print(f"  bung {os.path.basename(archive)} → {dest_dir}")
        with tarfile.open(archive_path, "r:bz2") as tf:
            names = tf.getnames()
            if members:
                tf.extractall(dest_dir, members=members)
            else:
                # archive dạng <name>/<files> → lấy file trong <name>/
                prefix = names[0].split("/")[0] + "/"
                for m in tf.getmembers():
                    if m.name.startswith(prefix) and "/" in m.name[len(prefix):]:
                        m.name = m.name[len(prefix):]
                        tf.extract(m, dest_dir)
        os.remove(archive_path)

    # model vi đa giọng (csa-v3) — tải thẳng file từ HF
    vi_dir = os.path.join(OUT, "vi")
    os.makedirs(vi_dir, exist_ok=True)
    for fn in CSA_FILES:
        fetch(CSA_BASE + fn, os.path.join(vi_dir, fn))
    tok = os.path.join(vi_dir, "tokens-csa.txt")
    if not os.path.exists(tok):
        # sinh từ phoneme_id_map của json model csa (format "symbol id" như tokens.txt)
        import json
        with open(os.path.join(vi_dir, "vi_VN-csa-voice-piper-v3-medium.onnx.json"),
                  encoding="utf-8") as f:
            nmap = json.load(f)["phoneme_id_map"]
        lines = [f"{sym} {ids[0]}" for sym, ids in sorted(nmap.items(), key=lambda x: x[1][0])]
        assert [int(l.rsplit(" ", 1)[1]) for l in lines] == list(range(len(lines)))
        with open(tok, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        print(f"  sinh tokens-csa.txt ({len(lines)} dòng)")

    # espeak-ng-data có thể bị bung thành data/tts/espeak-ng-data (đúng) hoặc data/tts/./espeak-ng-data
    espeak = os.path.join(OUT, "espeak-ng-data")
    ok = os.path.isdir(espeak) and os.path.exists(os.path.join(espeak, "en_dict"))
    vi = os.path.exists(os.path.join(OUT, "vi", "vi_VN-vais1000-medium.onnx"))
    vi_csa = os.path.exists(os.path.join(OUT, "vi", "vi_VN-csa-voice-piper-v3-medium.onnx"))
    en = os.path.exists(os.path.join(OUT, "en", "en_US-libritts_r-medium.onnx"))
    zh = os.path.exists(os.path.join(OUT, "zh", "zh_CN-chaowen-medium.onnx"))
    print(f"KẾT QUẢ: vi={vi} vi_csa={vi_csa} en={en} zh={zh} espeak={ok}")
    print("Licence + attribution: data/tts/CREDITS.md (bắt buộc khi phân phối lại)")
    return 0 if (vi and vi_csa and en and zh and ok) else 1


if __name__ == "__main__":
    sys.exit(main())
