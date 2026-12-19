#!/usr/bin/env python3
"""Asset 3D kệ sách — PHƯƠNG ÁN B (chủ dự án chốt 30/11).

Khác bản của chủ dự án (v3) đúng 5 điểm đã nêu ở KHAOSAT §8.6:
  1. Cửa sổ bìa = 281x422 tại (64,80)  → tổng mặt trước 316 (gáy 25 + bìa 281 + mép 10)
  2. Bỏ khung 3px; bevel 1px (trên/trái 0xF4, phải/dưới 0x22)
  3. Gáy 25px = 5 DẢI CỨNG (8x44 / 8x77 / 5xAA / 2x33 / 2xEE), không gradient, không dither
  4. Mép giấy: nền 0xC8 đặc + sọc ngang 2px 0xA0 cách 2px, mép ngoài 0x66
  5. Kệ: mặt 0xE4 + vân 0xD8 1px (dài 40-120px), lip 0x88 + 0xF4/0x44, bóng dưới 14 hàng ĐẶC
     chuyển mức; contact shadow chuyển vào book_overlay (per-book), không bake vào shelf_row
     và không dùng alpha 0 để giả dither.
"""
import os
import numpy as np
from PIL import Image, ImageDraw

PAL = [0x22, 0x33, 0x44, 0x66, 0x77, 0x88, 0xA0, 0xAA, 0xC8, 0xE4, 0xEE, 0xF4]
BAYER = np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]])

P = dict(
    W=405, H=507,
    FX0=39, FX1=344, FY0=80, FY1=501,      # mặt trước = 39..354 (gáy 25 + bìa 281 + mép 10 = 316)
    DX=10, DY=6,
    SPINE_BANDS=[(0x33, 12), (0x66, 7), (0xAA, 3), (0x22, 1), (0xF4, 1)],  # 24+1 bevel = 25
    SPINE_W=25,
    TOP=0xEE, TOP_LINE=0xF4,
    PAGE=0xC8, PAGE_STRIPE=0xA0, PAGE_EDGE=0x66,
    BEVEL_HI=0xF4, BEVEL_LO=0x22,
    CONTACT=0x33, CONTACT_H=4,
    FOLDER_BODY=0xE4, FOLDER_TAB=0xEE, FOLDER_LINE=0xC8,
    SH_TOP=0xC8, SH_BACK=0xF4, SH_GRAIN=0xAA, SH_GRAIN_Y=(7, 18, 29),
    LIP=0x77, LIP_HI=0xF4, LIP_LO=0x44,
    SHADOW_STEPS=[(0x77, 4), (0x88, 4), (0xA0, 3), (0xC8, 3)],            # 14 hàng, alpha 255
)

OUT = os.environ.get("OUT", ".")

def dens(x, y, d):
    return (BAYER[y % 4][x % 4] + 0.5) / 16.0 < d

class C:
    def __init__(s, w, h):
        s.w, s.h = w, h
        s.g = np.zeros((h, w), np.uint8)
        s.a = np.zeros((h, w), np.uint8)
    def put(s, m, v):
        s.g[m] = v; s.a[m] = 255
    def save(s, p):
        Image.fromarray(np.dstack([s.g, s.a]), "LA").save(p, optimize=True)

def rect(w, h, x0, y0, x1, y1):
    m = np.zeros((h, w), bool)
    m[max(0, y0):min(h, y1 + 1), max(0, x0):min(w, x1 + 1)] = True
    return m

def poly(w, h, pts):
    im = Image.new("L", (w, h), 0)
    ImageDraw.Draw(im).polygon(pts, fill=255)
    return np.array(im) > 0

def edge(m, side):
    if side == "top":   return m & ~np.roll(m, 1, axis=0)
    if side == "bot":   return m & ~np.roll(m, -1, axis=0)
    if side == "left":  return m & ~np.roll(m, 1, axis=1)
    return m & ~np.roll(m, -1, axis=1)

# ---------------------------------------------------------------- book
def book(path, folder=False):
    W, H = P["W"], P["H"]
    c = C(W, H)
    fx0, fx1, fy0, fy1, DX, DY = P["FX0"], P["FX1"], P["FY0"], P["FY1"], P["DX"], P["DY"]

    # mặt phải (mép giấy) — hình bình hành, sọc NGANG 2px cách 2px
    px0 = fx1 + 1                       # mép giấy bắt đầu ngay sau cột bìa cuối
    page = poly(W, H, [(px0, fy0), (px0 + DX, fy0 - DY), (px0 + DX, fy1 - DY), (px0, fy1)])
    c.put(page, P["PAGE"])
    rows = np.arange(H)[:, None]
    c.put(page & ((rows % 4) < 2), P["PAGE_STRIPE"])
    c.put(edge(page, "right") | edge(page, "bot"), P["PAGE_EDGE"])

    # mặt trên (bình hành +10/−6), phủ cả gáy + bìa + mép giấy
    top = poly(W, H, [(fx0, fy0), (fx0 + DX, fy0 - DY), (fx1 + 1 + DX, fy0 - DY), (fx1 + 1, fy0)])
    c.put(top, P["TOP"])
    c.put(edge(top, "top"), P["TOP_LINE"])

    # gáy: 5 dải cứng
    if not folder:
        x = fx0
        for lvl, wd in P["SPINE_BANDS"]:
            c.put(rect(W, H, x, fy0 + 1, x + wd - 1, fy1 - 1), lvl)
            x += wd

    # thân (trước) — bìa để trống alpha 0, thư mục tô đặc
    body = rect(W, H, fx0, fy0, fx1, fy1)
    if folder:
        c.put(body, P["FOLDER_BODY"])
        # tab nhô lên, vát 45° bên phải
        tab = poly(W, H, [(fx0, fy0), (fx0, fy0 - 14), (110, fy0 - 14), (124, fy0)])
        c.put(tab, P["FOLDER_TAB"])
        c.put(edge(tab, "top") | edge(tab, "left"), P["TOP_LINE"])
        c.put(edge(tab, "right"), P["BEVEL_LO"])
        # 2 đường kẻ gợi tờ giấy bên trong
        c.put(rect(W, H, fx0 + 14, fy0 + 40, fx1 - 14, fy0 + 40), P["FOLDER_LINE"])
        c.put(rect(W, H, fx0 + 14, fy0 + 46, fx1 - 24, fy0 + 46), P["FOLDER_LINE"])

    # bevel 1px
    c.put(rect(W, H, fx0, fy0, fx1, fy0), P["BEVEL_HI"])
    c.put(rect(W, H, fx0, fy0, fx0, fy1), P["BEVEL_HI"])
    c.put(rect(W, H, fx0, fy1, fx1, fy1), P["BEVEL_LO"])
    # KHÔNG vẽ bevel phải: cột fx1 phải nằm trong cửa sổ bìa (blit đè) — mép tối do page edge 0x66

    # bóng đổ phải-dưới (2 bước, nằm NGOÀI khối sách; canvas cắt phần dưới)
    if not folder:
        c.put(rect(W, H, fx1 + DX + 1, fy0 + DY, fx1 + DX + 6, H - 1), 0x77)
        c.put(rect(W, H, fx1 + DX + 7, fy0 + DY, fx1 + DX + 11, H - 1), 0xA0)
    # bóng tiếp xúc per-book: 4 hàng ngay dưới đáy, hẹp 96%
    if not folder:
        kw0 = fx0 + 6
        kw1 = fx1 - 6
        c.put(rect(W, H, kw0, fy1 + 1, kw1, fy1 + P["CONTACT_H"]), P["CONTACT"])

    c.save(path)

# ---------------------------------------------------------------- ribbon
def ribbon(path):
    w, h = 32, 66
    c = C(w, h)
    body = poly(w, h, [(0, 0), (25, 0), (25, 61), (13, 50), (0, 61)])
    c.put(body, 0x44)
    c.put(body & rect(w, h, 0, 0, 1, h - 1), 0x77)
    c.put(edge(body, "right") | edge(body, "bot"), 0x22)
    c.put(rect(w, h, 0, 0, w - 1, 0), 0x22)
    c.save(path)

# ---------------------------------------------------------------- shelf
def shelf_row(path, W=1404, Hh=70):
    c = C(W, Hh)
    c.put(rect(W, Hh, 0, 0, W - 1, 35), P["SH_TOP"])
    c.put(rect(W, Hh, 0, 0, W - 1, 0), P["SH_BACK"])
    for gy in P["SH_GRAIN_Y"]:                     # vân thưa, đoạn ngắn
        for x0 in range(0, W, 180):
            c.put(rect(W, Hh, x0 + 12, gy, x0 + 12 + 96, gy), P["SH_GRAIN"])
    c.put(rect(W, Hh, 0, 36, W - 1, 36), P["LIP_HI"])
    c.put(rect(W, Hh, 0, 37, W - 1, 54), P["LIP"])
    c.put(rect(W, Hh, 0, 55, W - 1, 55), P["LIP_LO"])
    y = 56
    for lvl, n in P["SHADOW_STEPS"]:               # 14 hàng ĐẶC, alpha 255
        c.put(rect(W, Hh, 0, y, W - 1, y + n - 1), lvl)
        y += n
    c.save(path)

if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    book(os.path.join(OUT, "book_overlay.png"))
    book(os.path.join(OUT, "folder_overlay.png"), folder=True)
    ribbon(os.path.join(OUT, "book_ribbon.png"))
    shelf_row(os.path.join(OUT, "shelf_row.png"))
    print("OK →", sorted(os.listdir(OUT)))
