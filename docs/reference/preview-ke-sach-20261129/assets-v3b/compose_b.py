#!/usr/bin/env python3
"""Ghép preview phương án B: kệ TRƯỚC → bìa thật → overlay SAU.
Thứ tự blit = thứ tự tích hợp thật (HANDOVER-KE-SACH-20261130 §2):
kệ blit trước tại cell_top+501 (= đáy bìa, điểm đỏ reddot 30/11), rồi bìa (64,80,281,422) + overlay sau
(bevel 1px đè lên mép bìa, bóng tiếp xúc 502-505 nằm trên mặt kệ).
Khối sách 422 px (đúng 2:3), đầu sách cách kệ trên 70 px — sách đặt TRÊN kệ, không kẹp.
"""
import os
from PIL import Image, ImageDraw, ImageChops

SRC = os.environ.get("SRC", "/tmp/opencode/kesach-assets")
OUT = os.environ.get("OUT", "/tmp/opencode/kesach-assets")
SHOT = os.path.join(SRC, "src/device-tab8c-shelf-07.jpg")
MOCK = os.path.join(SRC, "src/mockup.webp")

M, CW, CH, PX, PY = 47, 405, 507, 452, 554
MP, MD = 24, 15          # vignette
COVER = (64, 80, 281, 422)   # x, y, w, h trong ô (đúng 2:3)

def load_asset(name):
    return Image.open(os.path.join(SRC, "out_b", name)).convert("LA")

def la_to_rgba(im):
    g, a = im.split()
    return Image.merge("RGBA", (g, g, g, a))

def load_covers_json():
    import json
    P = os.environ.get("COVERS", "/oc/kesach-preview")
    data = json.load(open(os.path.join(P, "covers.json")))
    return [os.path.join(P, "covers", d["file"]) for d in data]

def crop_covers():
    im = Image.open(SHOT).convert("RGB")
    out = []
    for r in range(3):
        for c in range(3):
            x0, y0 = M + c * PX, M + r * PY
            sub = im.crop((x0, y0, x0 + CW, y0 + CH))
            diff = ImageChops.difference(sub, Image.new("RGB", sub.size, (255, 255, 255)))
            bb = diff.convert("L").point(lambda v: 255 if v > 28 else 0).getbbox()
            if bb:
                sub = sub.crop(bb)
            if sub.width > 16 and sub.height > 16:
                sub = sub.crop((9, 9, sub.width - 9, sub.height - 9))
            out.append(sub)
    return out

def main():
    # dùng bìa thật đã trích từ epub (sạch, không lẫn vạch kệ như crop ảnh máy)
    paths = load_covers_json()
    pick = [paths[i] for i in (0, 10, 2, 6, 21, 8, 3, 12)]
    covers = [Image.open(p).convert("RGB") for p in pick]
    covers = [Image.new("RGB", (1, 1), (255, 255, 255))] + covers   # index 0 = ô thư mục
    book = la_to_rgba(load_asset("book_overlay.png"))
    folder = la_to_rgba(load_asset("folder_overlay.png"))
    shelf = la_to_rgba(load_asset("shelf_row.png"))

    W, H = 1404, 1872
    bg = Image.new("RGBA", (W, H), (0xF4, 0xF4, 0xF4, 255))
    d = ImageDraw.Draw(bg)
    for x in range(MD):
        v = int(0xF4 - (0xF4 - 0xE8) * (1 - x / MD) ** 2)
        d.line([(x, 0), (x, H)], fill=(v, v, v, 255))
        d.line([(W - 1 - x, 0), (W - 1 - x, H)], fill=(v, v, v, 255))

    for r in range(3):
        y = M + r * PY
        # kệ TRƯỚC, neo tại đáy sách (HANDOVER-KE-SACH-20261130 §2 + điểm đỏ reddot 30/11):
        # mép trên kệ = cell+501 = đúng hàng đáy bìa → sách đứng Ở MÉP SAU mặt kệ,
        # toàn bộ 36 px mặt kệ lộ phía trước, không chôn chân sách.
        # neo kệ tại đáy sách: mép trên kệ = y+501 (điểm đỏ reddot 30/11)
        bg.alpha_composite(shelf, (0, y + 501))
        for c in range(3):
            idx = r * 3 + c
            x = M + c * PX
            if idx == 0:
                bg.alpha_composite(folder, (x, y))
            else:
                cv = covers[idx].resize((COVER[2], COVER[3]), Image.LANCZOS).convert("RGBA")
                bg.alpha_composite(cv, (x + COVER[0], y + COVER[1]))
                bg.alpha_composite(book, (x, y))

    out = os.path.join(OUT, "preview-3d-04.jpg")
    bg.convert("RGB").save(out, quality=90, optimize=True)
    print("WROTE", out, bg.size)

    z = bg.crop((M - 6, M + PY + 300, M + CW + PX + 12, M + PY + CH + 80))
    z = z.resize((z.width * 2, z.height * 2), Image.LANCZOS)
    z.convert("RGB").save(os.path.join(OUT, "preview-3d-04-zoom.jpg"), quality=92, optimize=True)
    print("WROTE zoom", z.size)

    mk = Image.open(MOCK).convert("RGB")
    rr = bg.convert("RGB")
    Hh = 1872
    mk = mk.resize((int(mk.width * Hh / mk.height), Hh), Image.LANCZOS)
    pad, top = 24, 54
    Wc = mk.width + rr.width + pad * 3
    cm = Image.new("RGB", (Wc, Hh + top + pad), (250, 250, 250))
    cd = ImageDraw.Draw(cm)
    try:
        from PIL import ImageFont
        f = ImageFont.truetype("/data/reader/deploy/fonts/BeVietnamPro-SemiBold.ttf", 26)
    except Exception:
        f = None
    cd.text((pad, top // 2), "MOCKUP", font=f, fill=(30, 30, 30), anchor="lm")
    cd.text((pad * 2 + mk.width, top // 2), "PHƯƠNG ÁN B (asset + blit thật thứ tự)", font=f,
            fill=(30, 30, 30), anchor="lm")
    cm.paste(mk, (pad, top))
    cm.paste(rr, (pad * 2 + mk.width, top))
    cm.save(os.path.join(OUT, "preview-3d-04-vs-mockup.jpg"), quality=88, optimize=True)
    print("WROTE vs-mockup", cm.size)

if __name__ == "__main__":
    main()
