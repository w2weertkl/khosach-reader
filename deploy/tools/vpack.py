#!/usr/bin/env python3
"""V-PACK — kiểm APK "Kho Sách" trước khi xuất.

Kiểm:
  1. APK mở được, CRC toàn bộ entry OK.
  2. Có `assets/module/deploy-version.txt` đúng marker mong đợi.
  3. Có `assets/module/koreader-deploy.7z` + `classes.dex`.
  4. Nếu có `7z` (hoặc 7za): test toàn bộ 7z, kiểm KHÔNG có file rác
     (.bak / .tmp / .wav / settings.lua / prompts_user.lua) và (tuỳ chọn)
     so khớp danh sách file với thư mục stage.
  5. In sha256 + kích thước APK.

Dùng:
  python3 deploy/tools/vpack.py --apk deploy/apk/X.apk --marker V1.3.27-syncbox-20261120
  python3 deploy/tools/vpack.py --apk ... --marker ... --stage koreader/platform/android/deploy-bundle

Trong docker (có 7z):
  docker run --rm -v "$PWD":/repo -w /repo python:3-alpine sh -c \
    'apk add --no-cache p7zip >/dev/null && python3 deploy/tools/vpack.py ...'
"""

import argparse
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

BAD_SUFFIXES = (".bak", ".tmp", ".wav")
BAD_NAMES = ("settings.lua", "prompts_user.lua")
BAD_PREFIXES = (
    "data/syncbox",
    "syncbox/pending",
)


def die(msg):
    print("V-PACK FAIL: " + msg)
    sys.exit(1)


def parse_7z_listing(out):
    """Lấy danh sách FILE (bỏ thư mục) từ `7z l -slt`."""
    entries = []
    cur = None
    for line in out.splitlines():
        if line.startswith("Path = "):
            if cur is not None:
                entries.append(cur)
            cur = {"path": line[len("Path = "):].strip(), "folder": False}
        elif cur is not None and line.startswith("Attributes = "):
            cur["folder"] = line[len("Attributes = "):].strip().startswith("D")
        elif cur is not None and line.startswith("Folder = "):
            cur["folder"] = line[len("Folder = "):].strip() == "+"
    if cur is not None:
        entries.append(cur)
    # block đầu tiên là chính file archive
    return [e["path"] for e in entries[1:] if not e["folder"]]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--apk", required=True)
    ap.add_argument("--marker", required=True)
    ap.add_argument("--stage", default=None)
    args = ap.parse_args()

    if not os.path.isfile(args.apk):
        die("không thấy APK: " + args.apk)

    apk_size = os.path.getsize(args.apk)
    sha = hashlib.sha256()
    with open(args.apk, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            sha.update(chunk)
    print("APK   : %s" % args.apk)
    print("size  : %d B (%.1f MB)" % (apk_size, apk_size / 1024 / 1024))
    print("sha256: %s" % sha.hexdigest())

    try:
        z = zipfile.ZipFile(args.apk)
    except Exception as e:
        die("zip hỏng: %s" % e)

    bad = z.testzip()
    if bad:
        die("CRC lỗi ở entry: " + bad)
    print("zip   : CRC OK (%d entry)" % len(z.namelist()))

    names = set(z.namelist())
    for need in ("assets/module/deploy-version.txt",
                 "assets/module/koreader-deploy.7z",
                 "classes.dex"):
        if need not in names:
            die("thiếu entry: " + need)

    marker = z.read("assets/module/deploy-version.txt").decode("utf-8").strip()
    if marker != args.marker:
        die("marker sai: got=%r expected=%r" % (marker, args.marker))
    print("marker: %s OK" % marker)

    sevenz = shutil.which("7z") or shutil.which("7za") or shutil.which("7zr")
    if not sevenz:
        print("7z    : KHÔNG có trong PATH — bỏ qua kiểm bundle bên trong")
        print("V-PACK OK (outer only)")
        return

    tmp = tempfile.mkdtemp(prefix="vpack-")
    try:
        inner = os.path.join(tmp, "koreader-deploy.7z")
        with open(inner, "wb") as f:
            f.write(z.read("assets/module/koreader-deploy.7z"))
        print("bundle: %.1f MB" % (os.path.getsize(inner) / 1024 / 1024))

        r = subprocess.run([sevenz, "t", inner], capture_output=True, text=True)
        if r.returncode != 0:
            die("7z test lỗi:\n" + (r.stdout or "") + (r.stderr or ""))
        print("7z    : test OK")

        r = subprocess.run([sevenz, "l", "-slt", inner], capture_output=True, text=True)
        if r.returncode != 0:
            die("7z list lỗi")
        files = [p for p in parse_7z_listing(r.stdout) if p and not p.endswith("/")]

        bad_files = []
        for p in files:
            low = p.lower()
            base = p.rsplit("/", 1)[-1]
            if low.endswith(BAD_SUFFIXES) or base in BAD_NAMES:
                bad_files.append(p)
                continue
            for pref in BAD_PREFIXES:
                if p.startswith(pref):
                    bad_files.append(p)
                    break
        if bad_files:
            die("có file rác trong bundle: " + ", ".join(bad_files[:10]))
        print("bundle: không có .bak/.tmp/.wav/user settings")

        # plugin syncbox phải đủ 7 file
        sync_files = sorted(p for p in files if p.startswith("plugins/syncbox.koplugin/"))
        if len(sync_files) != 7:
            die("plugins/syncbox.koplugin phải có 7 file, got=%d: %s"
                % (len(sync_files), sync_files))
        print("syncbox: 7 file OK")

        if args.stage:
            if not os.path.isdir(args.stage):
                die("không thấy stage: " + args.stage)
            stage_files = []
            for root, _dirs, fs in os.walk(args.stage):
                for fn in fs:
                    full = os.path.join(root, fn)
                    rel = os.path.relpath(full, args.stage)
                    stage_files.append(rel)
            set_stage = set(stage_files)
            set_apk = set(files)
            only_stage = sorted(set_stage - set_apk)
            only_apk = sorted(set_apk - set_stage)
            if only_stage or only_apk:
                die("bundle != stage: stage_only=%s apk_only=%s"
                    % (only_stage[:10], only_apk[:10]))
            print("bundle: khớp stage (%d file)" % len(stage_files))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)

    print("V-PACK OK")


if __name__ == "__main__":
    main()
