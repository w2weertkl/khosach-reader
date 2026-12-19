#!/usr/bin/env python3
"""Bước 2 sweep: biến thể shelf_depth + ribbon → sim-variants.jpg (zoom dải kệ + full ô)."""
from __future__ import annotations
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont
import importlib.util

PREV = Path("/r/docs/reference/preview-ke-sach-20261129")
spec = importlib.util.spec_from_file_location("sim", PREV / "sim_shelf.py")
sim = importlib.util.module_from_spec(spec)
import sys
sys.modules["sim"] = sim
spec.loader.exec_module(sim)

FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"

variants = [
    ("depth=36 (B1 hiện tại)", {"shelf_depth": 36}),
    ("depth=30 (mặt kệ mỏng hơn)", {"shelf_depth": 30}),
    ("depth=42 (sâu hơn)", {"shelf_depth": 42}),
    ("ribbon=bookmark", {"ribbon_style": "bookmark"}),
]

# shelf_row.png B1 = 70px với dải cố định (mặt 36 / lip 20 / bóng 14).
# Khi sweep depth, cắt dải kệ theo depth rồi vẽ lại dải lip/bóng tương ứng
# (đơn giản: giữ 70px nhưng dịch chuyển ranh giới lip — mô phỏng bằng PIL thay PNG).
def make_shelf(depth: int) -> Image.Image:
    """Tạo shelf_row 1404×(depth+34) với face/lip/shadow theo depth."""
    w = 1404; lip = 20; shadow = 14; h = depth + lip + shadow
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img, "RGBA")
    d.rectangle([0, 0, w, depth - 1], fill=(0xE4, 0xE4, 0xE4, 255))     # mặt 0xE4
    d.line([(0, 0), (w, 0)], fill=(0xF4, 0xF4, 0xF4, 255))              # back 0xF4
    for gy in (7, 18, 29):
        if gy < depth:
            for x0 in range(0, w, 180):
                d.line([(x0 + 12, gy), (x0 + 108, gy)], fill=(0xD8, 0xD8, 0xD8, 255))
    d.line([(0, depth), (w, depth)], fill=(0xF4, 0xF4, 0xF4, 255))       # lip hi
    d.rectangle([0, depth + 1, w, depth + 18], fill=(0x88, 0x88, 0x88, 255))  # lip
    d.line([(0, depth + 19), (w, depth + 19)], fill=(0x44, 0x44, 0x44, 255))  # lo
    steps = [(0x77, 4), (0x88, 4), (0xA0, 3), (0xC8, 3)]
    y = depth + 20
    for lvl, n in steps:
        d.rectangle([0, y, w, y + n - 1], fill=(lvl, lvl, lvl, 255))
        y += n
    return img

def render(over: dict):
    p = dict(sim.DEFAULT_P); p.update(over)
    items = sim.build_items(p)
    # thay shelf PNG theo depth
    depth = p["shelf_depth"]
    p["_custom_shelf"] = make_shelf(depth)
    return sim.paint_to(p, items)

def main():
    tiles = []
    for name, over in variants:
        img = render(over)
        # crop toàn ô (0..507) + dải kệ tới 571 — ribbon góc trên (y+80) + shelf depth rõ
        M, PX, PY = 47, 452, 554
        x0, y0 = M + PX, M + PY
        zoom = img.crop((x0 + 40, y0 + 60, x0 + 365, y0 + 580))
        zoom = zoom.resize((int(zoom.width * 1.2), int(zoom.height * 1.2)), Image.LANCZOS)
        full = img.crop((x0, y0, x0 + 405, y0 + 507))
        tiles.append((name, zoom, full))

    # layout: 4 hàng × (nhãn | zoom | full)
    zw, zh = tiles[0][1].size
    fw, fh = tiles[0][2].size
    pad, top, rowgap, label_w = 20, 50, 16, 280
    W = pad * 2 + label_w + zw + pad + fw
    H = top + len(tiles) * (zh + rowgap) + pad
    canvas = Image.new("RGB", (W, H), (250, 250, 250))
    d = ImageDraw.Draw(canvas)
    f = ImageFont.truetype(FONT, 22)
    for i, (name, zoom, full) in enumerate(tiles):
        y = top + i * (zh + rowgap)
        d.text((pad, y + zh // 2), name, font=f, fill=(30, 30, 30), anchor="lm")
        canvas.paste(zoom, (pad + label_w, y))
        canvas.paste(full, (pad + label_w + zw + pad, y))
    out = PREV / "sim-variants.jpg"
    canvas.save(out, quality=90, optimize=True)
    print(f"SAVED {out} {canvas.size} ({len(variants)} biến thể)")

if __name__ == "__main__":
    main()
