#!/usr/bin/env python3
"""Bước 2: so sim-base.jpg ↔ mockup.webp + đo pixel tự động theo bảng nghiệm thu."""
from __future__ import annotations
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

PREV = Path("/r/docs/reference/preview-ke-sach-20261129")
FONT = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"

def verify(img_path: Path) -> list[tuple[str, bool, str]]:
    g = Image.open(img_path).convert("L")
    M, PX, PY = 47, 452, 554
    xc = M + PX + 64 + 281 // 2
    yc = M + PY
    v = lambda d: g.getpixel((xc, yc + d))
    checks = [
        ("tường 73 (headroom)", abs(v(73) - 244) <= 6, str(v(73))),
        ("mặt trên 79 (0xEE)", abs(v(79) - 0xEE) <= 6, str(v(79))),
        ("bevel đỉnh 80 (0xF4)", abs(v(80) - 0xF4) <= 8, str(v(80))),
        ("bìa thấy 500 (khác kệ)", abs(v(500) - 228) > 20, str(v(500))),
        ("đáy 501 (bevel 0x22)", v(501) < 0x44, str(v(501))),
        ("contact 502-505 (0x33)", all(abs(v(d) - 0x33) <= 6 for d in (502, 503, 504, 505)),
         f"{v(502)},{v(503)},{v(504)},{v(505)}"),
        ("kệ 506-536 (0xE4)", all(abs(v(d) - 0xE4) <= 8 for d in (506, 536)), f"{v(506)},{v(536)}"),
        ("lip 537 (0xF4)", abs(v(537) - 0xF4) <= 8, str(v(537))),
        ("lip 543 (0x88)", abs(v(543) - 0x88) <= 8, str(v(543))),
        ("hàng dưới 618 clear", abs(v(618) - 244) <= 8, str(v(618))),
    ]
    return checks

def main():
    sim = PREV / "sim-base.jpg"
    mock = PREV / "mockup.webp"

    print("=== NGHIỆM THU PIXEL (sim-base) ===")
    ok = 0
    for name, passed, got in verify(sim):
        print(f"  {'PASS' if passed else 'FAIL'} {name}: {got}")
        ok += passed
    print(f"  → {ok}/{10} PASS\n")

    # Ghép 3 cột: mockup | sim | mockup zoom? — mockup + sim cùng cao
    mk = Image.open(mock).convert("RGB")
    sv = Image.open(sim).convert("RGB")
    H = 1872
    mk = mk.resize((int(mk.width * H / mk.height), H), Image.LANCZOS)
    pad, top = 24, 54
    W = mk.width + sv.width + pad * 3
    canvas = Image.new("RGB", (W, H + top + pad), (250, 250, 250))
    d = ImageDraw.Draw(canvas)
    try:
        f = ImageFont.truetype(FONT, 26)
    except Exception:
        f = None
    d.text((pad, top // 2), "MOCKUP", font=f, fill=(30, 30, 30), anchor="lm")
    d.text((pad * 2 + mk.width, top // 2), "SIM (pipeline blit thật B1)", font=f,
           fill=(30, 30, 30), anchor="lm")
    canvas.paste(mk, (pad, top))
    canvas.paste(sv, (pad * 2 + mk.width, top))
    out = PREV / "sim-vs-mockup.jpg"
    canvas.save(out, quality=88, optimize=True)
    print(f"SAVED {out} {canvas.size}")

if __name__ == "__main__":
    main()
