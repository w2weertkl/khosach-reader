# NGHIEN-CUU — Skill OpenCode để tăng hiệu quả dự án koreader

> Ngày: **19/12/2026** (khảo sát 05/12, đo lại 19/12 sau 2 lần server restart).
> Nguồn: docs V2 (`/v2/docs/skills|commands|agents|policies`) + **đo thật trên máy**.
> **Trạng thái: CHỜ DUYỆT** — chưa tạo skill/script nào theo báo cáo này.
> Tiền đề đã làm xong 05/12: `.opencode/` (command `/gate` `/build`, skill `adb-test`, agent `verify`)
> + image gate `khosach-verify:1` + policy/watcher — xem `docs/PLAN-TIET-KIEM-TAI-NGUYEN-20261205.md`.

## 1. Mô hình skill hiệu quả (học từ 6 skill hyperframes đang chạy)

```
skill-id/
├── SKILL.md          ← mỏng: frontmatter (name + description) + workflow 5–10 bước
├── references/*.md   ← chi tiết, model ĐỌC KHI CẦN (không tự nạp)
└── scripts/*         ← lệnh lặp thành 1 lệnh
```

- **`description` trả tiền MỖI step** (nạp vào danh sách mọi model step); thân SKILL.md chỉ tốn token
  khi model gọi `skill` tool. → description chứa **động từ kích hoạt** ("Dùng khi…"), thân file mỏng.
- ID theo **thư mục** (`<source>/<id>/SKILL.md`), `name` trong frontmatter chỉ là nhãn.
- Nguồn discovery: `~/.config/opencode/skills` (global) → `.opencode/skills` (project, nạp theo cwd).
- `metadata.opencode/autoinvoke: false` = ẩn khỏi danh sách nhưng vẫn gọi tay được bằng ID.

## 2. Chi phí đo thật — đã tăng 4× trong 2 tuần

| Ngày | Số skill global | Description | Ghi chú |
|---|---|---|---|
| 05/12 | 6 (video hyperframes) | 1.672 B ≈ **418 token/step** | |
| 19/12 | **26 → 29** (đo lại cuối ngày, `pcb-assembly`/`pcb-gpol`/`pcb-scenarios` thêm buổi chiều) | 7.952 B ≈ **1.988 token/step** | pcb-* ×15 (dự án `/data/board`) · in-3D ×3 · ChatGPT ×4 · video ×6 · skill-nang-cap |

- Mức này **áp dụng mọi dự án**, kể cả koreader — nơi **24/29 skill vô quan hệ** (pcb ×15 + in-3D ×3 + video ×6).
- Rủi ro ngoài token: **load nhầm** — description `media-use` có "images, icons" có thể tự kích
  khi làm bìa sách; description `pcb-*` chứa chữ "gate" trùng khái niệm gate koreader.

## 3. Đề xuất cho koreader — xếp theo lợi nhuận (CHỜ DUYỆT)

### Ưu tiên 1 — ngăn lỗi + tăng tốc

| Việc | Thay cái gì | Bằng chứng |
|---|---|---|
| **`deploy/bump-marker.sh <tag>`** + skill **`bundle-bump`** | Quy tắc tay "bump marker" đang ghi **"CẢ 2 nhánh"** nhưng `stage-apk.sh` có **3 VERSION** (FULL/LITE/ELITE) → script tự +1 patch 3 dòng + tag + ngày; skill nhắc "đổi *nội dung* bundle → kiểm `verify-lite.lua` có cần case mới" + stage + check-docs | Bẫy build lại 3 lần (29/11); marker ×6 trong nhật ký 12/2026; wording lỗi thời vẫn còn (đo 19/12) |
| **`deploy/snapshot.sh`** + skill **`snapshot`** | Thay block **10 dòng chép tay** trong AGENTS.md: tar đúng list exclude, marker.txt, sha256, `docker cp` sang SFTP, hậu tố `-2` khi trùng ngày | snapshot ×5 trong 12/2026; sai tay = mất mốc rollback |
| **Policy deny ~24 skill vô quan hệ** ở `.opencode/opencode.json` của koreader | `policies: [{action:"skill.use", resource:"pcb-*", effect:"deny"}, …]` → **bớt ~1.700 token/step** + chặn load nhầm; skill vẫn chạy bình thường ở dự án của chúng | Đo ở §2.⚠️ Dùng `policies` chứ không `permissions` (mảng permissions có thể *thay thế* mảng global → mất rule `sudo deny`) |
| Skill **`release-apk`** (checklist, không script) | 7 bước: `build --sign` → `apksigner verify --print-certs` (CN=Kho Sach) → `.sha256` → `apk-registry.md` §1/§2 theo §5 → `check-docs` → backup SFTP → link web · **cấm lặp bảng ở AGENTS/STATE** | Quy tắc rải ở registry §5 + comments `sign-apk.sh` + AGENTS → dễ sót 1 bước |

### Ưu tiên 2 — nên làm

| Việc | Nội dung |
|---|---|
| Skill **`lua-patch`** | Bẫy sửa patch/plugin: `_`/`lfs.dir`/`sizemap`/pattern không có `\|` · Lua 5.1 giới hạn 200 local · bẫy `__eq` LuaJIT (`Color-cdata ~= nil`) · `X and pcall` cắt giá trị · plugin mới tự chứa 1 thư mục + `1-01-plugin-dedupe` + menu_order · V1 defaults đừng gỡ · `luac5.1 -p` → trỏ `docs/kinh-nghiem-lua-patch.md` |
| `adb-test` +1 dòng pointer | Thêm `docs/kinh-nghiem-thiet-bi.md` (cài lại/AV/Lenovo) vào SKILL.md đang có |

### Ưu tiên 3 — cần quyết riêng

- Sửa AGENTS **"CẢ 2 nhánh" → "CẢ 3 nhánh"** (1 dòng, đụng AGENTS → cần duyệt).
- `experimental.todo: true` (agent có `todowrite`) ở config global → cần duyệt.
- Skill `syncbox-deploy` (38 KB handover → checklist) / `elite-play` (36 KB kế hoạch → navigate E0–E6)
  — chỉ đáng làm khi bắt tay vào việc đó.
- **Chéo dự án**: dời `pcb-*` → `/data/board/.opencode/skills/`, dời in-3D → project của nó
  (thay vì deny từng dự án) — lợi ích mọi phiên, nhưng đụng dự án khác → duyệt riêng.

### Không đề xuất

- Skill verify/gate/build tay (đã có `/gate`, `/build`, agent `verify`) · skill cho kinh-nghiem
  4–9 KB (AGENTS đã trỏ, chi phí description > lợi ích) · warming · MCP mới · tăng `tool_output`.

## 4. Số liệu nền (đo 19/12)

- `stage-apk.sh`: **3** VERSION (`V1.3.x` / `V2.0.x` / `V3.0.x`) · AGENTS vẫn ghi "CẢ 2 nhánh".
- `deploy/apk`: **65 APK, 20 không registry** (~3,4 GB) — nguồn rác mọc lại sau đợt dọn 05/12.
- root: **9 HANDOVER** (4 mới QSL16–29 từ 05/12) · `STATE.md` 33 KB / §5 = 2 entry (kỷ luật giữ).
- A+B+C 05/12 còn nguyên: `.opencode/` · `verify.sh` dùng image · image `khosach-verify:1` · 0 `.bak`.

## 5. Khi nào làm gì (đề xuất thứ tự)

1. Policy deny (1 file, rủi ro 0, lời ngay ~1.700 token/step) → 2. `bump-marker.sh` + `snapshot.sh`
+ skill kèm (phòng bẫy) → 3. `release-apk` + `lua-patch` → 4. (riêng) dọn APK đợt 2 + archive HANDOVER.
Mỗi nhóm >3 file → viết plan trước, gate `verify.sh --full` exit 0 sau khi sửa bất kỳ gì trong `deploy/`.
