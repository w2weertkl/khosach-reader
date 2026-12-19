#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Tải bản thu thật CC0/CC-BY/PD từ Wikimedia Commons → data/ambient-src/ + CREDITS-src.md.

Chỉ chọn licence cho phép tái phân phối (CC0 / CC-BY / Public domain) — loại SA/NC/ND.
Mỗi file đọc extmetadata (Artist, LicenseShortName, URL trang nguồn) → ghi CREDITS-src.md.

Chạy từ deploy/:  python3 tools/fetch-ambient.py
Yêu cầu: mạng. urllib stdlib — không cần thư viện ngoài.
"""
import json
import os
import re
import time
import urllib.parse
import urllib.request

UA = "KhoSach-KOReader-V2/1.0 (ambient sourcing; contact: local dev)"
API = "https://commons.wikimedia.org/w/api.php?"
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.normpath(os.path.join(HERE, "..", "data", "ambient-src"))

# (nhóm, tiêu đề chính xác HOẶC tiền tố tìm kiếm, ghi chú chọn)
TARGETS = [
    ("rain",   "Rain on leaves (Gravity Sound).wav", None),
    ("rain",   "Rain against the window.ogg", None),
    ("rain",   "Rain (1).ogg", None),
    ("sea",    "Oceanwavescrushing.ogg", None),
    ("sea",    "On a pebble beach.ogg", None),
    ("forest", "Royal Natal National Park dawn chorus", "dawn chorus"),
    ("forest", "RainforestDawnChorus Selaliparai DM.ogg", None),
    ("stream", "433589 jackthemurray stream-river-water-up-close", "stream-river-water-up-close"),
    ("stream", "Water flowing pouring trickling.ogg", None),
    ("fire",   "WWS Bonfireburning.ogg", None),
    ("fire",   "Bones breaking wood fire ice crackling.ogg", None),
]


def api(params, tries=4):
    url = API + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    for i in range(tries):
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            if e.code == 429:
                time.sleep(5 * (i + 1))
                continue
            raise
    return {}


def lic_ok(lic):
    lic = lic or ""
    good = re.search(r"CC0|CC[ -]BY[ -]?[234]|Public domain|PD-|no restrictions", lic, re.I)
    bad = re.search(r"SA\b|NC\b|ND\b|NonCommercial|ShareAlike", lic, re.I)
    return bool(good) and not bad


def strip_html(s):
    return re.sub(r"\s+", " ", re.sub("<[^>]+>", "", s or "")).strip()


def find_file(title, prefix):
    """Tra thông tin file: exact title nếu có, không thì tìm theo prefix."""
    pages = []
    if prefix is None:
        data = api(dict(action="query", titles="File:" + title, prop="imageinfo",
                        iiprop="url|size|extmetadata|mime", format="json", formatversion=2))
        pages = (data.get("query") or {}).get("pages") or []
        if pages and pages[0].get("missing"):
            pages = []
    if not pages:
        data = api(dict(action="query", generator="search",
                        gsrsearch='filetype:audio "' + (prefix or title) + '"',
                        gsrnamespace=6, gsrlimit=5, prop="imageinfo",
                        iiprop="url|size|extmetadata|mime", format="json", formatversion=2))
        pages = (data.get("query") or {}).get("pages") or []
        needle = (prefix or title).lower()
        pages = [p for p in pages if needle in p.get("title", "").lower()]
    time.sleep(1.5)
    return pages[0] if pages else None


def main():
    os.makedirs(OUT, exist_ok=True)
    credits = ["# Nguồn âm thanh thật — Wikimedia Commons",
               "",
               "Tải bởi tools/fetch-ambient.py — chỉ file CC0 / CC-BY / Public domain.",
               ""]
    ok_count = 0
    for cat, title, prefix in TARGETS:
        pg = find_file(title, prefix)
        if not pg:
            print("[SKIP] không tìm thấy:", title)
            continue
        ii = (pg.get("imageinfo") or [{}])[0]
        em = ii.get("extmetadata") or {}
        lic = strip_html((em.get("LicenseShortName") or {}).get("value", "?"))
        if not lic_ok(lic):
            print("[BỎ] licence không đạt:", pg["title"], "→", lic)
            continue
        url = ii.get("url")
        if not url:
            print("[SKIP] thiếu url:", pg["title"])
            continue
        fname = os.path.basename(urllib.parse.urlparse(url).path)
        dest = os.path.join(OUT, fname)
        if not os.path.exists(dest):
            req = urllib.request.Request(url, headers={"User-Agent": UA})
            try:
                with urllib.request.urlopen(req, timeout=120) as r, open(dest, "wb") as f:
                    f.write(r.read())
            except Exception as e:
                print("[LỖI] tải", fname, "→", e)
                continue
            time.sleep(1.5)
        size = os.path.getsize(dest)
        artist = strip_html((em.get("Artist") or {}).get("value", ""))[:80] or "?"
        dur = ii.get("duration")
        print("[OK] %-11s %-60s %s  %s" % (cat, fname[:60],
                                            ("%6.1fs" % dur) if dur else "     ?", lic))
        credits.append("- **%s** — `%s` · %.1fs · %s · %s\n  Nguồn: https://commons.wikimedia.org/wiki/%s" % (
            cat, fname, dur or 0, lic, artist,
            urllib.parse.quote(pg["title"].replace(" ", "_"))))
        ok_count += 1
    with open(os.path.join(OUT, "CREDITS-src.md"), "w") as f:
        f.write("\n".join(credits) + "\n")
    print("DONE: %d file → %s" % (ok_count, OUT))


if __name__ == "__main__":
    main()
