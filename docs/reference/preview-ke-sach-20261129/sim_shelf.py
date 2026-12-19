#!/usr/bin/env python3
"""Mô phỏng pipeline blit kệ sách 3D B1 bằng Pillow (Tab8C 1404×1872).

Thứ tự giống hệt 2-04-bookshelf.lua (đã verify 17/17):
  per row: shelf_row TRƯỚC (x=0, y+501) → mỗi ô: bìa thật (64,80,281,422) → overlay PNG (x,y)
  → fade complete → ribbon dogear góc trên → pill % dưới phải → dock.

Chạy (host không có PIL):
  docker run --rm -v /data/reader:/r -v /tmp/opencode/kesach-preview:/covers:ro \
    debian:stable-slim bash -c 'apt-get update -qq && apt-get install -y -qq python3-pil \
    fonts-dejavu-core && python3 /r/docs/reference/preview-ke-sach-20261129/sim_shelf.py'
"""
from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path
from typing import Any
from PIL import Image, ImageDraw, ImageFont

REPO = Path("/r")
PREV = REPO / "docs/reference/preview-ke-sach-20261129"
SHELF3D = REPO / "deploy/shelf3d"
COVERS = Path("/covers/covers")  # mounted từ /tmp/opencode/kesach-preview/covers

DEFAULT_P: dict[str, Any] = {
    # Canvas Tab8C & lưới 3x3 — đo thật trên máy
    "canvas_w": 1404, "canvas_h": 1872,
    "bg_color": (244, 244, 244, 255),          # nền 0xF4 (khớp mockup)
    "cols": 3, "rows": 3,
    "margin_x": 47, "margin_y": 47,
    "col_pitch": 452, "row_pitch": 554,        # 405 + 47 gap
    "cell_w": 405, "cell_h": 507,

    # Bìa & khung sách (đã chốt — §8.2 KHAOSAT)
    "cover_x_in_cell": 64, "cover_y_in_cell": 80,
    "cover_w": 281, "cover_h": 422,            # đúng 2:3
    "slot_aspect": 0.75,

    # Kệ ngang full-width — neo tại ĐÁY sách (điểm reddot)
    "shelf_y_offset": 501,
    "shelf_w": 1404, "shelf_h": 70,            # mặt 36 / lip 20 / bóng 14
    "shelf_depth": 36,                          # sweep 30/36 ở Bước 2

    # Trạng thái sách
    "fade_amount": 0.5,                         # lightenRect FADE_AMOUNT
    "ribbon_style": "dogear",                   # dogear | bookmark (sweep)
    "ribbon_size": 44,
    "pill_bordered": False,                     # chốt: pill đen không viền
    "pill_bg": (0, 0, 0, 235), "pill_fg": (255, 255, 255, 255),

    # Dock dưới (6 icon + nhãn) — JSON spec, vẽ mô phỏng
    "dock_h": 148,
    "dock_bg": (20, 20, 22, 240),
    "dock_icons": ["Tìm", "Lịch sử", "Bộ sưu tập", "Gần đây", "Tiện ích", "Cài đặt"],

    # Đường dẫn asset
    "overlay_book": SHELF3D / "book_overlay.png",
    "overlay_folder": SHELF3D / "folder_overlay.png",
    "shelf_row": SHELF3D / "shelf_row.png",
    "covers_dir": COVERS,
    "font_dir": REPO / "deploy/fonts",
}


@dataclass
class BookItem:
    title: str
    cover_path: Path | None = None
    is_folder: bool = False
    progress: float | None = None   # 1.0 = complete; None = chưa mở


def _font(p: dict, name: str, size: int) -> ImageFont.FreeTypeFont:
    fp = p["font_dir"] / name
    if fp.exists():
        return ImageFont.truetype(str(fp), size)
    return ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", size)


def make_fake_cover(p: dict, w: int, h: int, title: str, idx: int) -> Image.Image:
    pal = [(52, 78, 121), (118, 62, 54), (46, 102, 86), (104, 76, 124), (122, 92, 48)]
    b = pal[idx % len(pal)]
    img = Image.new("RGBA", (w, h), (*b, 255))
    d = ImageDraw.Draw(img)
    d.rectangle([14, 14, w - 14, h - 14], outline=(245, 240, 225, 140), width=2)
    f = _font(p, "BeVietnamPro-SemiBold.ttf", 20)
    # canh giữa tiêu đề
    bb = d.textbbox((0, 0), title, font=f)
    d.text(((w - (bb[2] - bb[0])) // 2, h // 2), title, fill=(255, 255, 255, 240), font=f)
    return img


def load_cover(p: dict, item: BookItem, idx: int) -> Image.Image:
    w, h = p["cover_w"], p["cover_h"]
    if item.cover_path and item.cover_path.exists():
        with Image.open(item.cover_path) as raw:
            return raw.convert("RGBA").resize((w, h), Image.LANCZOS)
    return make_fake_cover(p, w, h, item.title, idx)


def build_items(p: dict) -> list[BookItem]:
    covers = sorted(p["covers_dir"].glob("*"))
    items = []
    for idx in range(p["cols"] * p["rows"]):
        cp = covers[idx] if idx < len(covers) else None
        # progress mẫu: idx2 complete, idx1/4/5 dở, còn lại chưa mở
        prog = 1.0 if idx == 2 else (0.45 if idx in (1, 4, 5) else None)
        items.append(BookItem(
            title=f"Sách {idx + 1}", cover_path=cp,
            is_folder=(idx == 7), progress=prog))
    return items


def paint_to(p: dict, items: list[BookItem]) -> Image.Image:
    canvas = Image.new("RGBA", (p["canvas_w"], p["canvas_h"]), p["bg_color"])

    # Nạp asset (giữ đúng kích thước — KHÔNG resize, blitFrom không scale)
    book_ov = Image.open(p["overlay_book"]).convert("RGBA")
    folder_ov = Image.open(p["overlay_folder"]).convert("RGBA")
    shelf = p.get("_custom_shelf") or Image.open(p["shelf_row"]).convert("RGBA")

    cw, ch = p["cover_w"], p["cover_h"]
    cdx, cdy = p["cover_x_in_cell"], p["cover_y_in_cell"]

    for r in range(p["rows"]):
        y0 = p["margin_y"] + r * p["row_pitch"]

        # 1) KỆ TRƯỚC — full-width, neo y0+501 (= đáy sách)
        canvas.alpha_composite(shelf, (0, y0 + p["shelf_y_offset"]))

        for c in range(p["cols"]):
            idx = r * p["cols"] + c
            if idx >= len(items):
                continue
            item = items[idx]
            x0 = p["margin_x"] + c * p["col_pitch"]
            bx0, by0 = x0 + cdx, y0 + cdy
            box = (bx0, by0, bx0 + cw, by0 + ch)

            if item.is_folder:
                # ô thư mục: ẩn widget, folder_overlay vẽ thay
                canvas.alpha_composite(folder_ov, (x0, y0))
                continue

            # 2) BÌA THẬT (hoặc placeholder) — trước overlay
            canvas.alpha_composite(load_cover(p, item, idx), (bx0, by0))
            # 3) OVERLAY — bevel/contact/gáy PNG đè mép bìa, alpha 0 trong cửa sổ
            canvas.alpha_composite(book_ov, (x0, y0))

            # 4) FADE sách complete (lightenRect — làm nhạt, không đục)
            if item.progress is not None and item.progress >= 1.0:
                overlay = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
                d = ImageDraw.Draw(overlay, "RGBA")
                # lighten: phủ trắng alpha = fade_amount
                d.rectangle(box, fill=(255, 255, 255, int(255 * p["fade_amount"])))
                canvas.alpha_composite(overlay)

            # 5) RIBBON dogear góc TRÊN phải (neo cửa sổ overlay)
            if item.progress is not None and 0.0 < item.progress < 1.0:
                _draw_ribbon(canvas, box, p)
                _draw_pill(canvas, box, item.progress, p)

    # 6) DOCK 6 icon + nhãn (mô phỏng JSON spec)
    _draw_dock(canvas, p)
    return canvas.convert("RGB")


def _draw_ribbon(canvas: Image.Image, box: tuple, p: dict) -> None:
    x0, y0, x1, _ = box
    ov = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(ov, "RGBA")
    s = p["ribbon_size"]
    if p["ribbon_style"] == "dogear":
        # tai gấp góc trên phải — giống icon dogear.reading
        d.polygon([(x1 - s, y0), (x1, y0), (x1, y0 + s)], fill=(40, 40, 40, 230))
        d.line([(x1 - s, y0), (x1, y0 + s)], fill=(200, 200, 200, 200), width=2)
    else:  # bookmark dọc giữa đỉnh
        d.rectangle([(x0 + x1) // 2 - 16, y0, (x0 + x1) // 2 + 16, y0 + 56],
                    fill=(20, 20, 20, 240))
    canvas.alpha_composite(ov)


def _draw_pill(canvas: Image.Image, box: tuple, progress: float, p: dict) -> None:
    _, _, x1, y1 = box
    pct = max(0, min(100, int(round(progress * 100))))
    label = f"{pct}%"
    font = _font(p, "BeVietnamPro-SemiBold.ttf", 22)
    ov = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(ov, "RGBA")
    bb = d.textbbox((0, 0), label, font=font)
    tw, th = bb[2] - bb[0], bb[3] - bb[1]
    pw, ph = tw + 20, th + 10
    px0, py0 = x1 - pw - 10, y1 - ph - 10
    outline = (255, 255, 255, 110) if p["pill_bordered"] else None
    d.rounded_rectangle([px0, py0, px0 + pw, py0 + ph], radius=ph // 2,
                        fill=p["pill_bg"], outline=outline, width=1 if outline else 0)
    d.text((px0 + 10, py0 + 4), label, fill=p["pill_fg"], font=font)
    canvas.alpha_composite(ov)


def _draw_dock(canvas: Image.Image, p: dict) -> None:
    w, h = canvas.size
    dock_h = p["dock_h"]
    y0 = h - dock_h
    ov = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(ov, "RGBA")
    d.rectangle([0, y0, w, h], fill=p["dock_bg"])
    font = _font(p, "BeVietnamPro-Regular.ttf", 20)
    n = len(p["dock_icons"])
    slot = w // n
    # 6 icon svg thật nếu có, không thì ô tròn mô phỏng
    icon_dir = REPO / "deploy/icons"
    for i, name in enumerate(p["dock_icons"]):
        cx = i * slot + slot // 2
        cy = y0 + 46
        # glyph mô phỏng (rasterize SVG cần librsvg — để Bước 2 nếu muốn icon thật)
        d.ellipse([cx - 22, cy - 22, cx + 22, cy + 22], outline=(235, 235, 238, 255), width=3)
        bb = d.textbbox((0, 0), name, font=font)
        d.text((cx - (bb[2] - bb[0]) // 2, cy + 30), name, fill=(235, 235, 238, 255), font=font)
    canvas.alpha_composite(ov)


def main() -> None:
    p = dict(DEFAULT_P)
    items = build_items(p)
    img = paint_to(p, items)
    out = PREV / "sim-base.jpg"
    img.save(out, quality=92, optimize=True)
    print(f"SAVED {out} {img.size}")

    # Sanity pixel — cột giữa hàng 1
    gray = img.convert("L")
    M, PX, PY = 47, 452, 554
    xc = M + PX + 64 + p["cover_w"] // 2
    yc = M + PY
    marks = {d: gray.getpixel((xc, yc + d)) for d in (73, 79, 80, 500, 501, 505, 506, 536, 537, 543, 544, 618)}
    print("ROW1-COL1 col-mid:", marks)


if __name__ == "__main__":
    main()
