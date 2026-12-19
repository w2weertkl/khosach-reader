# Logo review — Kho Sách (3 concept SVG) — 2026-12-13

Bộ 3 concept logo cho app đọc sách **Kho Sách** (KOReader Việt Nam), do team đồ họa
SVG dựng theo khuyến nghị của chuyên gia thiết kế. **Chỉ tạo file mới** — không đụng
`deploy/logo.png`, không build.

- Nguồn wordmark: `deploy/fonts/BeVietnamPro-Bold.ttf` → **convert sang path** (không có thẻ `<text>` trong bất kỳ file SVG nào).
- Mọi hình đều nằm trong **safe zone đường kính 338px** (bán kính 169px quanh tâm 256,256) để không bị Android cắt khi bo tròn/squircle/circle.
- Kiểu trúc: `viewBox` không kèm `width`/`height` tuyệt đối; stroke đã quy đổi thành **fill**; path cùng màu đã gộp; `fill-rule` mặc định `nonzero`.

## Bảng màu (palette)

| Vai trò | Hex | Dùng ở đâu |
|---|---|---|
| Primary — Slate Navy | `#0F172A` | Concept 1 & 2 (icon + wordmark) |
| Primary phụ — Deep Indigo | `#1E3A8A` | Concept 3 (icon + wordmark) |
| Accent AI — Electric Violet | `#6366F1` | đầu gradient "AI spark" |
| Accent AI — AI Purple | `#8B5CF6` | cuối gradient "AI spark" |
| Neutral sáng | `#FFFFFF` | nền splash e-ink, khoảng trống |
| Neutral nhạt | `#F8FAFC` | nền mềm (chưa dùng trong 3 concept này) |
| Biến thể 1 màu (e-ink) | `#000000` trên `#FFFFFF` | file `*-icon-mono.svg` + ảnh grayscale |

Gradient AI (`#6366F1 → #8B5CF6`, x1=0,y1=0 → x2=1,y2=1) **chỉ** dùng cho chi tiết
"AI spark" của từng concept: sao 4 cánh (C1), node lưới (C2), khe con trỏ `>` (C3).

## Ba concept

### Concept 1 — "K-Book AI Spark" *(khuyến nghị cao nhất)*
Chữ **K** cách điệu: nét dọc bo góc = **gáy sách**, hai nét xiên uốn nhẹ = **hai trang
sách mở**; tại giao điểm có **ngôi sao 4 cánh (AI spark) cắt chìm** — lỗ negative space
thật (trong bản màu hiển thị gradient AI, trong bản mono là lỗ trong suốt/đen trên nền
trắng). Nhận diện tốt ở 48px, hoạt động hoàn hảo 1 màu.

### Concept 2 — "Mạng Lưới Tri Th thức" *(đồng bộ + AI)*
Sách mở minimalist: trang trái đặc (viền trên/dưới uốn nhẹ cho cảm giác trang sách), trang
phải **tan dần thành các điểm nối tròn** — hai thanh xuất phát từ gáy gặp node viền trên
(A) và viền dưới (C), node **B** chuyển gradient = "nút AI", node hub D nối mạng lưới bên
trong. Không dùng nét mỏng: mọi connection là hình khối dày ≥16px.

### Concept 3 — "Dấu Sách Thuật Toán" *(adaptive icon)*
Dấu sách truyền thống: đầu bo tròn, đuôi **răng cưa V** cổ điển; giữa đuôi **khoét khe
dạng con trỏ lệnh `>`** (khe hở negative space, bản màu lót gradient AI). Tỉ lệ thẻ
160×272 — hợp làm foreground của adaptive icon dạng **thẻ nổi trên nền** (nền gợi ý:
`#0F172A` hoặc `#F8FAFC`).

## Cấu trúc file (mỗi concept N = 1..3)

| File | Nội dung |
|---|---|
| `conceptN-master.svg` | lockup ngang 800×200: icon 150px + wordmark "Kho Sách" (màu) |
| `conceptN-icon.svg` | icon 512×512, có màu (cho launcher/About) |
| `conceptN-icon-mono.svg` | icon 1 màu `#000000` trên nền trắng (cho splash e-ink) |
| `conceptN-master.png` | preview 800px |
| `conceptN-icon-512.png` | icon 512px |
| `conceptN-icon-grayscale.png` | mô phỏng e-ink (đen trắng, nền trắng) |

## Xuất lại PNG

```bash
cd /data/reader/elite/logo-review-20261213
# icon 512 + grayscale + master 800 (flatten nền trắng bằng PIL)
python3 - <<'PY'
import cairosvg
from PIL import Image
def flat(p):
    im = Image.open(p).convert('RGBA')
    bg = Image.new('RGBA', im.size, (255,255,255,255)); bg.alpha_composite(im)
    bg.convert('RGB').save(p)
for n in (1,2,3):
    cairosvg.svg2png(url=f'concept{n}-master.svg',   write_to=f'concept{n}-master.png',   output_width=800)
    cairosvg.svg2png(url=f'concept{n}-icon.svg',     write_to=f'concept{n}-icon-512.png', output_width=512, output_height=512)
    cairosvg.svg2png(url=f'concept{n}-icon-mono.svg',write_to=f'concept{n}-icon-grayscale.png', output_width=512, output_height=512)
    flat(f'concept{n}-master.png'); flat(f'concept{n}-icon-512.png')
    Image.open(f'concept{n}-icon-grayscale.png').convert('L').save(f'concept{n}-icon-grayscale.png')
PY
```

Lưu ý kỹ thuật khi sửa lại SVG:

- Concept 1: hai tay K **giao nhau** → nonzero cho winding +2 tại giao điểm, một ô sao
  (−1) không cắt được lỗ. Hai tay phải được **gộp thành 1 polygon union** trước khi cắt
  sao; gáy (spine) để path riêng vì không chạm vùng sao (x > 210).
- Concept 3: khe `>` là lỗ đảo chiều trong đúng một path đơn giản của thân dấu sách →
  không phát sinh lỗi winding.
- Không thêm thẻ `<text>` — mọi chữ đã là path (font Be Vietnam Pro Bold, precomposed
  U+01A1 "ơ" và U+00E1 "á").

## Verify đã chạy (2026-12-13)

1. `grep -c '<text' *.svg` → mọi file = 0.
2. `cairosvg` render đủ 9 file SVG không lỗi; 9 PNG đúng kích thước (800×200 / 512×512).
3. Đọc ảnh grayscale + icon 512 của cả 3 concept (dùng ASCII density map + pixel probe):
   C1 K + sao lỗ rõ · C2 trang sách + lưới node (node AI đã thành đen trong bản mono) ·
   C3 dấu sách + khe `>` trắng rõ. Dấu tiếng Việt "Kho Sách" đối chiếu với render PIL
   cùng TTF: IoU 0.929 (bản đúng) vs 0.820 (bản thiếu dấu) → dấu ơ/á đúng.
4. `grep -E 'width="[0-9]+(pt|px|cm)"' *.svg` → 0.
