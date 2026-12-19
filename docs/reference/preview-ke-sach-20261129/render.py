#!/usr/bin/env python3
"""Preview ke sach "Kho Sach" — host render mo phong cong thuc/mau trong
deploy/patches/2-04-bookshelf.lua, 2-percent-badge.lua, 2--rounded-covers.lua.
Khong phai anh chup may that: so do (px) tinh theo framebuffer.lua:scaleBySize.
"""
import json, math, os
from PIL import Image, ImageDraw, ImageFont

BASE = os.environ.get("BASE", "/data/reader")
PREV = os.environ.get("PREV", "/tmp/opencode/kesach-preview")
ICONS = os.path.join(PREV, "icons")
FONTS = os.path.join(BASE, "deploy/fonts")

# ---- hang so tu 2-04-bookshelf.lua ----------------------------------------
SHELF_COLS = 3
SHELF_MARGIN_L = 16
DOCK_L = 54 + 8
CELL_TARGET_RATIO = 1.55
SPINE_W_L = 7
RIBBON_SIZE_L = 22
FADE_AMOUNT = 0.5
PLANK_BEVEL = "#D8CFC4"
PLANK_FILL_A = "#C2B5A5"
PLANK_FILL_M = "#B5A99A"
PLANK_FILL_B = "#A89987"
PLANK_EDGE = "#7A6D5E"
SHADOW_NEAR = "#A6A6A6"
SHADOW_FAR = "#EFEFEF"
SHADOW_BANDS = 4
PLANK_TOTAL_L = 15
SHADOW_H_L = 4
BEVEL_H_L = 2
CONTACT_SHADOW = "#9C8F80"
PLACEHOLDER_BG = "#F1EFE9"
BADGE_BG = "#000000"
BADGE_FG = "#FFFFFF"
SPINE_STOPS = [(0.00, "#9A9897"), (0.45, "#E8E6E5"), (0.85, "#3A3837"), (1.00, "#141312")]
# ---- tu 2-percent-badge.lua ----------------------------------------------
BADGE_W_L, BADGE_H_L, INSET_L = 56, 32, 4
BADGE_TEXT_REL = 0.50

DEVICES = {
    "tab8c": dict(name="Tab8C 1404x1872", W=1404, H=1872, avail=1710),
    "a54":   dict(name="A54 1080x2340",   W=1080, H=2340, avail=2220),
}

def hx(c):
    c = c.lstrip("#")
    return tuple(int(c[i:i + 2], 16) for i in (0, 2, 4))

def lerp(c1, c2, t):
    a, b = hx(c1), hx(c2)
    return tuple(int(a[i] + (b[i] - a[i]) * t + 0.5) for i in range(3))

def spine_color(t):
    t = min(1.0, max(0.0, t))
    c1, c2 = SPINE_STOPS[0], SPINE_STOPS[-1]
    for i in range(len(SPINE_STOPS) - 1):
        if SPINE_STOPS[i][0] <= t <= SPINE_STOPS[i + 1][0]:
            c1, c2 = SPINE_STOPS[i], SPINE_STOPS[i + 1]
            break
    span = c2[0] - c1[0]
    f = (t - c1[0]) / span if span > 0 else 0
    return lerp(c1[1], c2[1], f)

class S:
    """Screen:scaleBySize = ceil(px * min(W,H)/600) khi khong co dpi_override"""
    def __init__(self, W, H):
        self.s = min(W, H) / 600.0
    def __call__(self, px):
        return math.ceil(px * self.s)

def geom(dev):
    S_ = S(dev["W"], dev["H"])
    margin = S_(SHELF_MARGIN_L)
    cell_w = (dev["W"] - (1 + SHELF_COLS) * margin) // SHELF_COLS
    target_h = int(cell_w * CELL_TARGET_RATIO)
    rows = int((dev["avail"] + margin) / (target_h + margin) + 0.5)
    rows = max(2, min(5, rows))
    item_h = (dev["avail"] - (1 + rows) * margin) // rows
    item_h = max(S_(80), item_h)
    return dict(S=S_, margin=margin, cell_w=cell_w, rows=rows, item_h=item_h,
                target_h=target_h, dock=S_(DOCK_L))

def make_cover(path, w, h, complete=False):
    im = Image.open(path).convert("RGB")
    r = min(w / im.width, h / im.height)
    ow, oh = max(1, int(im.width * r)), max(1, int(im.height * r))
    im = im.resize((ow, oh), Image.LANCZOS).convert("RGBA")
    if complete:
        fade = Image.new("RGBA", im.size, (255, 255, 255, 255))
        im = Image.blend(im, fade, FADE_AMOUNT)
    return im, ow, oh

def rounded_mask(w, h, rad):
    m = Image.new("L", (w, h), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, w - 1, h - 1], radius=rad, fill=255)
    return m

def draw_plank(d, x, y, w, S_):
    margin = S_(SHELF_MARGIN_L)
    scale_margin = margin - 2
    plank_total = min(S_(PLANK_TOTAL_L), max(scale_margin, 0) or margin - 2)
    shadow_h = S_(SHADOW_H_L)
    bevel_h = S_(BEVEL_H_L)
    body_h = max(2, plank_total - bevel_h - shadow_h)
    y0 = y
    d.rectangle([x, y0, x + w, y0 + bevel_h], fill=hx(PLANK_BEVEL)); y0 += bevel_h
    b1, b2 = body_h // 3, body_h * 2 // 3
    d.rectangle([x, y0, x + w, y0 + b1], fill=hx(PLANK_FILL_A))
    d.rectangle([x, y0 + b1, x + w, y0 + b2], fill=hx(PLANK_FILL_M))
    d.rectangle([x, y0 + b2, x + w, y0 + body_h], fill=hx(PLANK_FILL_B))
    edge_h = min(S_(1), body_h)
    d.rectangle([x, y0 + body_h - edge_h, x + w, y0 + body_h], fill=hx(PLANK_EDGE))
    y0 += body_h
    n = SHADOW_BANDS
    for i in range(n):
        top = shadow_h * i // n
        bot = shadow_h * (i + 1) // n
        if bot > top:
            d.rectangle([x, y0 + top, x + w, y0 + bot],
                        fill=lerp(SHADOW_NEAR, SHADOW_FAR, i / n))

def draw_badge(d, fx, fy, fw, fh, text, S_):
    BW, BH = S_(BADGE_W_L), S_(BADGE_H_L)
    inset = S_(INSET_L)
    bx, by = fx + fw - BW - inset, fy + fh - BH - inset
    d.rounded_rectangle([bx, by, bx + BW - 1, by + BH - 1], radius=BH // 2, fill=hx(BADGE_BG))
    fs = max(8, int(BH * BADGE_TEXT_REL))
    f = ImageFont.truetype(os.path.join(FONTS, "BeVietnamPro-SemiBold.ttf"), fs)
    tw = d.textlength(text, font=f)
    d.text((bx + (BW - tw) / 2, by + BH / 2), text, font=f, fill=hx(BADGE_FG), anchor="lm")

def placeholder(w, h, title, author, S_, border=1):
    im = Image.new("RGBA", (w, h), hx(PLACEHOLDER_BG) + (255,))
    d = ImageDraw.Draw(im)
    d.rectangle([0, 0, w - 1, h - 1], outline=(0, 0, 0, 255), width=max(1, border))
    text_w = (w - 2 * border) * 7 // 8
    pad = S_(6)
    ts, aus = S_(19), S_(12)
    ft = ImageFont.truetype(os.path.join(FONTS, "BeVietnamPro-SemiBold.ttf"), ts)
    fa = ImageFont.truetype(os.path.join(FONTS, "BeVietnamPro-Light.ttf"), aus)
    words, lines, cur = title.split(), [], ""
    for wd in words:
        t = (cur + " " + wd).strip()
        if d.textlength(t, font=ft) <= text_w:
            cur = t
        else:
            if cur:
                lines.append(cur)
            cur = wd
    if cur:
        lines.append(cur)
    lh_t, lh_a = int(ts * 1.35), int(aus * 1.35)
    total = 2 * pad + len(lines) * lh_t + (S_(3) + lh_a if author else 0)
    y, cx = max(pad, (h - total) // 2), w // 2
    for ln in lines:
        d.text((cx, y), ln, font=ft, fill=(0, 0, 0), anchor="ma")
        y += lh_t
    if author:
        y += S_(3)
        d.text((cx, y), author, font=fa, fill=(90, 90, 90), anchor="ma")
    return im

def draw_cell(img, d, S_, ix, iy, cw, ih, b, rad):
    margin = S_(SHELF_MARGIN_L)
    fx, fy, fw, fh = ix, iy, cw, ih
    if b.get("placeholder"):
        img.paste(placeholder(cw, ih, b["title"], b.get("author", ""), S_), (ix, iy))
    else:
        im, ow, oh = make_cover(b["path"], cw, ih, b.get("complete", False))
        fw, fh = ow, oh
        fx, fy = ix + (cw - ow) // 2, iy + (ih - oh)
        im.putalpha(rounded_mask(ow, oh, rad))
        img.paste(im, (fx, fy), im)
        d.rectangle([fx, fy, fx + fw - 1, fy + fh - 1], outline=(0, 0, 0), width=max(1, S_(1) // 2))
        sw = min(S_(SPINE_W_L), fw)
        for k in range(sw):
            d.line([fx + k, fy, fx + k, fy + fh - 1],
                   fill=spine_color(k / (sw - 1) if sw > 1 else 0))
    draw_plank(d, ix - margin, iy + ih, cw + 2 * margin, S_)
    d.rectangle([fx, iy + ih, fx + fw - 1, iy + ih + max(1, S_(1)) - 1], fill=hx(CONTACT_SHADOW))
    if b.get("status") and not b.get("placeholder"):
        isz = S_(RIBBON_SIZE_L)
        ic = Image.open(os.path.join(ICONS, "dogear.%s.png" % b["status"])).convert("RGBA")
        ic = ic.resize((isz, isz), Image.LANCZOS)
        img.paste(ic, (fx + fw - isz, fy), ic)
    if b.get("percent") is not None or b.get("complete"):
        txt = "100%" if b.get("complete") else "%d%%" % int(b["percent"] * 100)
        draw_badge(d, fx, fy, fw, fh, txt, S_)

def caption_band(W, lines, S_):
    fs = max(15, int(15 * S_.s * 0.8))
    f = ImageFont.truetype(os.path.join(FONTS, "BeVietnamPro-Regular.ttf"), fs)
    lh = int(fs * 1.55)
    strip = Image.new("RGB", (W, lh * len(lines) + 14), (255, 255, 255))
    d = ImageDraw.Draw(strip)
    for i, ln in enumerate(lines):
        d.text((S_(SHELF_MARGIN_L), 7 + i * lh + lh // 2), ln, font=f, fill=(70, 70, 70), anchor="lm")
    return strip

def compose(dev, books, out, captions):
    g = geom(dev); S_ = g["S"]
    W, H = dev["W"], dev["H"]
    img = Image.new("RGB", (W, H), (255, 255, 255))
    d = ImageDraw.Draw(img)
    margin, cw, ih, rows = g["margin"], g["cell_w"], g["item_h"], g["rows"]
    rad = S_(6)
    for j in range(rows):
        for i in range(SHELF_COLS):
            b = books[(j * SHELF_COLS + i) % len(books)]
            draw_cell(img, d, S_, margin + i * (cw + margin), margin + j * (ih + margin),
                      cw, ih, b, rad)
    caps = caption_band(W, captions, S_)
    out_img = Image.new("RGB", (W, H + caps.height), (255, 255, 255))
    out_img.paste(img, (0, 0)); out_img.paste(caps, (0, H))
    out_img.save(out, optimize=True)
    print("WROTE", out, out_img.size, "rows=%d cell=%dx%d margin=%d" % (rows, cw, ih, margin))

def strip(dev, books, out, row=0):
    """zoom 3x dai ke cua 1 hang: thay ro 4 dai bong + contact shadow + gay + pill %"""
    g = geom(dev); S_ = g["S"]
    margin, cw, ih = g["margin"], g["cell_w"], g["item_h"]
    tmp = Image.new("RGB", (dev["W"], dev["H"]), (255, 255, 255))
    d = ImageDraw.Draw(tmp)
    for i in range(SHELF_COLS):
        draw_cell(tmp, d, S_, margin + i * (cw + margin), margin + row * (ih + margin),
                  cw, ih, books[i], S_(6))
    y0 = margin + row * (ih + margin)
    box = (0, y0 + ih - S_(60), dev["W"], min(dev["H"], y0 + ih + S_(30)))
    crop = tmp.crop(box)
    crop = crop.resize((crop.width * 3 // 2, crop.height * 3 // 2), Image.LANCZOS)
    crop.save(out, optimize=True)
    print("WROTE", out, crop.size)

def compare(mock_path, render_path, out, t_left=None, t_right=None):
    mk = Image.open(mock_path).convert("RGB")
    rd = Image.open(render_path).convert("RGB")
    H = 1200
    mk = mk.resize((int(mk.width * H / mk.height), H), Image.LANCZOS)
    rd = rd.resize((int(rd.width * H / rd.height), H), Image.LANCZOS)
    pad, top = 24, 64
    W = mk.width + rd.width + pad * 3
    im = Image.new("RGB", (W, H + top + pad), (250, 250, 250))
    d = ImageDraw.Draw(im)
    f = ImageFont.truetype(os.path.join(FONTS, "BeVietnamPro-SemiBold.ttf"), 26)
    t_left = t_left or "MOCKUP (spec, 4 cot, ke go)"
    t_right = t_right or "CODE THAT (3 cot, ke #C2B5A5)"
    d.text((pad, top // 2), t_left, font=f, fill=(30, 30, 30), anchor="lm")
    d.text((pad * 2 + mk.width, top // 2), t_right, font=f, fill=(30, 30, 30), anchor="lm")
    im.paste(mk, (pad, top)); im.paste(rd, (pad * 2 + mk.width, top))
    d.rectangle([pad - 1, top - 1, pad + mk.width, top + H], outline=(200, 200, 200))
    d.rectangle([pad * 2 + mk.width - 1, top - 1, pad * 2 + mk.width + rd.width, top + H], outline=(200, 200, 200))
    im.save(out, optimize=True)
    print("WROTE", out, im.size)

def main():
    raw = json.load(open(os.path.join(PREV, "covers.json")))
    for b in raw:
        b["path"] = os.path.join(PREV, "covers", b["file"])
    B = lambda i, **kw: dict(raw[i - 1], **kw)   # #1.. la so trong contact-sheet
    m = Image.open(os.path.join(PREV, "mockup.webp"))
    m.close()

    tab = [
        B(1, percent=0.42, status="reading"),
        B(13, complete=True, status="complete"),
        B(3, percent=0.07, status="reading"),
        dict(placeholder=True, title="Ninh Hàng Nhất", author="(thiếu bìa) · placeholder"),
        B(7, status="abandoned"),
        B(22, percent=0.86, status="reading"),
        B(9),
        dict(placeholder=True, title="Luận ngữ Tân thư", author="Phạm Lưu Vũ"),
        B(4, complete=True, status="complete"),
    ]
    a54 = [
        B(2, percent=0.31, status="reading"),
        B(16, complete=True, status="complete"),
        B(18, percent=0.55, status="reading"),
        B(5),
        B(10, percent=0.12, status="reading"),
        dict(placeholder=True, title="Mật mã Tây Tạng", author="Hà Mã · thiếu bìa"),
        B(6, status="abandoned"),
        B(12, percent=0.93, status="reading"),
        B(24, status="reading", percent=0.02),
        B(8, complete=True, status="complete"),
        B(15),
        B(9, percent=0.68, status="reading"),
    ]
    compose(DEVICES["tab8c"], tab, os.path.join(PREV, "preview-tab8c.png"), [
        "Kho Sách — kệ sách 3 cột, host render mô phỏng code thật (KHÔNG phải ảnh chụp máy).",
        "Tab8C 1404×1872 · 3 hàng = 9 sách · bìa thật trích từ epub · placeholder Be Vietnam Pro · pill % đen.",
    ])
    compose(DEVICES["a54"], a54, os.path.join(PREV, "preview-a54.png"), [
        "Kho Sách — kệ sách A54: 3 cột × 4 hàng = 12 sách (đúng spec đã chốt).",
        "Chừa 62dp dock phía dưới (chưa vẽ icon) · đổ bóng fade 4 dải dưới kệ + contact shadow dưới bìa.",
    ])
    strip(DEVICES["tab8c"], tab[3:6], os.path.join(PREV, "preview-shelf-strip.png"), row=1)
    compare(os.path.join(PREV, "mockup.webp"), os.path.join(PREV, "preview-tab8c.png"),
            os.path.join(PREV, "preview-vs-mockup.png"))

if __name__ == "__main__":
    main()
