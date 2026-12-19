#!/usr/bin/env python3
"""Trich bia that tu epub (stdlib) cho preview ke sach.
Chon N epub khac nhau, lay anh cover (OPF meta name=cover -> manifest -> href),
luu PNG/JPG + JSON metadata (title, creator).
"""
import json, os, re, sys, zipfile
from xml.etree import ElementTree as ET

ROOT = "/data/DavidNguyen/SachTongHop"
OUT = "/tmp/opencode/kesach-preview/covers"
os.makedirs(OUT, exist_ok=True)

def opf_path(z):
    try:
        c = z.read("META-INF/container.xml").decode("utf-8", "ignore")
        m = re.search(r'full-path="([^"]+)"', c)
        return m.group(1) if m else None
    except KeyError:
        return None

def parse(z, opf):
    root = ET.fromstring(z.read(opf))
    ns = {"o": "http://www.idpf.org/2007/opf", "dc": "http://purl.org/dc/elements/1.1/"}
    title = (root.findtext(".//dc:title", default="", namespaces=ns) or "").strip()
    author = (root.findtext(".//dc:creator", default="", namespaces=ns) or "").strip()
    cov_id = None
    for m in root.iter("{http://www.idpf.org/2007/opf}meta"):
        if (m.get("name") or "").lower() == "cover":
            cov_id = m.get("content")
    href = None
    base = os.path.dirname(opf)
    items = list(root.iter("{http://www.idpf.org/2007/opf}item"))
    if cov_id:
        for it in items:
            if it.get("id") == cov_id:
                href = it.get("href")
    if not href:
        for it in items:
            pr = (it.get("properties") or "")
            if "cover-image" in pr:
                href = it.get("href"); break
    if not href:
        for it in items:
            h = (it.get("href") or "").lower()
            if "cover" in h and h.endswith((".jpg", ".jpeg", ".png")):
                href = it.get("href"); break
    if not href:
        return title, author, None
    from urllib.parse import unquote
    p = os.path.normpath(os.path.join(base, unquote(href)))
    return title, author, p

def main(n):
    books = []
    for dp, dn, fn in os.walk(ROOT):
        for f in fn:
            if f.lower().endswith(".epub"):
                books.append(os.path.join(dp, f))
    books.sort()
    out = []
    step = max(1, len(books) // (n * 4))
    for bp in books[::step]:
        if len(out) >= n:
            break
        try:
            with zipfile.ZipFile(bp) as z:
                opf = opf_path(z)
                if not opf:
                    continue
                title, author, img = parse(z, opf)
                if not img:
                    continue
                data = z.read(img)
                if len(data) < 4000:
                    continue
                ext = os.path.splitext(img)[1].lower().lstrip(".") or "jpg"
                if ext == "jpeg":
                    ext = "jpg"
                name = "c%02d.%s" % (len(out) + 1, ext)
                with open(os.path.join(OUT, name), "wb") as fh:
                    fh.write(data)
                out.append({"file": name, "title": title, "author": author,
                            "src": os.path.basename(bp), "bytes": len(data)})
        except Exception as e:
            print("skip", os.path.basename(bp), e, file=sys.stderr)
    with open("/tmp/opencode/kesach-preview/covers.json", "w") as fh:
        json.dump(out, fh, ensure_ascii=False, indent=1)
    print("OK %d covers" % len(out))
    for o in out:
        print("  %s  %-52s | %s" % (o["file"], o["title"][:52], o["author"][:28]))

if __name__ == "__main__":
    main(int(sys.argv[1]) if len(sys.argv) > 1 else 24)
