# HANDOVER — Đợt "Lưu từ đã tra" (Anh–Việt · Trung–Việt) — 2026-11-13

> **Trạng thái phiên trước (V3.3.5) — ĐÃ NGHIỆM THU TỐT** theo chủ dự án:
> *"phiên bản này đã test ok không lỗi, không crash, TTS, AI, dịch, ghi chú hoàn thành đúng yêu cầu"*
> → **Mọi thứ trong handover này PHẢI giữ nguyên.** Gate 6 verify phải luôn `exit=0`.
>
> **Mục tiêu đợt này (lời chủ dự án):** *"phần dịch cơ bản từ bộ từ điển Anh–Việt, Trung–Việt
> hiện tại khi tra từ xong **chỉ cho đọc và không lưu từ đã tra** — tôi muốn phát triển thêm tính
> năng này. Các chức năng khác giữ vững."*
>
> Agent sau: đọc file này → `AGENTS.md` (Verify/build/kinh nghiệm) → `STATE.md` → `ADB-TEST.md`
> (nếu test máy). **Không tự sửa hướng/không phá chức năng AI·TTS·Ghi chú đang chạy tốt.**

---

## 1. SỰ THẬT KỸ THUẬT (đã điều tra 2026-11-13 — đọc lại trước khi kết luận gì)

### 1.1. KOReader **đã có sẵn** toàn bộ xương cho "lưu từ đã tra" (không phải xây từ đầu)

| Thành phần | Đường dẫn | Dòng quan trọng |
|---|---|---|
| Ghi **lịch sử mọi lần tra** (mặc định **BẬT**) | `koreader/frontend/apps/reader/modules/readerdictionary.lua` | `stardictLookup()` **1433–1439**: `handleEvent(Event:new("WordLookedUp", word, book_title))` + `lookup_history:addTableItem(...)` → file `/sdcard/koreader/settings/lookup_history.lua` |
| Menu xem lịch sử | same | **262–296**: `dictionary_lookup_history` (KeyValuePage, bấm1 dòng = tra lại); tắt bằng setting `disable_lookup_history` |
| **Plugin "Vocabulary builder"** (SRS ôn tập) | `koreader/plugins/vocabbuilder.koplugin/main.lua` (2158 dòng) + `db.lua` (527 dòng) | `VocabBuilder:init()` **1957**: đăng menu + `registerDictButtons()` + Dispatcher |
| **Tự động lưu** khi tra | same | `VocabBuilder:onWordLookedUp(word, title, is_manual)` **2106**: `if not settings.enabled and not is_manual then return end` → `DB:insertOrUpdate{word, book_title, time, prev_context, next_context, highlight}` |
| Nút **thủ công** trong popup từ điển | same | `registerDictButtons()` **1970–2036**: id `"vocabulary"`, chữ **"Add to vocabulary builder"**, `insert_first = true`; `show_func` **trả false khi `settings.enabled = true`** (đã auto thì khỏi bấm) |
| Nút ôn tập trong popup | same | **2037–2070**: `"Forgot"` / `"Got it"` (conditional — chỉ hiện khi từ **tới hạn**) |
| Ngữ cảnh ±15 ký tự + tên sách | same | `onWordLookedUp` **2110–2118** (`settings.with_context` + `ui.highlight:getSelectedWordContext(15)`) |
| DB sqlite | `vocabbuilder.koplugin/db.lua` | **7**: `DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"` → **`/sdcard/koreader/settings/vocabulary_builder.sqlite3`** |
| Lịch SRS (5'30'12h→1d→2d→4d→7d→15d→30d→×2ⁿ) | `db.lua` | **222–242** (`due_time`, `streak_count`) |
| Menu chính + shortcut | `main.lua` | `addToMainMenu` **1965** ("Vocabulary builder") · Dispatcher **2073**: `show_vocab_builder`, `sync_vocab_builder` |
| Nút popup khác (Highlight/Translate/Copy/Wikipedia/Search/…) | `readerdictionary.lua` | `_genCustomizeButtonsMenu` **505+**; layout người dùng lưu ở setting **`dict_button_config`** |

**Cấu hình hiện hành (QUAN TRỌNG):**

```lua
-- vocabbuilder/main.lua:64
local settings = G_reader_settings:readSetting(VocabBuilder.settings_key, {enabled = false, with_context = true})
-- settings_key = "vocabulary_builder"  →  file settings.reader.lua
```

- **`enabled = false` (mặc định) → auto-save TẮT.** Tra từ chỉ hiện nút bấm tay
  `"Add to vocabulary builder"`; nếu người dùng không bấm (hoặc **nút không hiện**) →
  **đúng triệu chứng chủ dự án mô tả: "tra xong chỉ cho đọc, không lưu".**
- `enabled = true` → **mọi lần tra tự vào DB** kèm ngữ cảnh + tên sách, không cần bấm gì.
- Plugin **KHÔNG bị disable mặc định**: `pluginloader.lua:26` `BUILTIN_PLUGINS` **có**
  `["vocabbuilder"] = true` (dòng 62). Danh sách `plugins_disabled` chỉ là setting người dùng
  (`pluginloader.lua:175/212`). Patch `1-00-v1-defaults.lua` đang ép `plugins_disable_external = false`
  → plugin luôn đủ điều kiện load.

### 1.2. Bộ từ điển đang đóng gói — `deploy/data/dict/` (8 file)

```
en_vi.ifo / en_vi.idx / en_vi.dict.dz                 (stardict, 2009)
star_vietanh.ifo / .idx / .dict.dz
star_vietanh.dict.bgl.headword.index / .resource.index (BGL→stardict, 2025)
```
- KOReader tự quét mọi `.ifo` trong `data/dict` (`readerdictionary.lua:240-252`, bỏ qua `dicts_disabled`).
- ⚠️ **`star_vietanh` — TÊN GỌI "Trung–Việt" CHƯA ĐƯỢC XÁC MINH.** Tên file dịch ngược
  ("Việt–Anh"). **Bước 3 ở dưới = kiểm thật trên máy**; nếu không phải Trung–Việt → báo chủ dự án
  xin file `.ifo/.idx/.dict(.dz)` đúng, bỏ vào `deploy/data/dict/` là KOReader tự nhận.

### 1.3. Điểm cần KIỂM TRA trên máy trước khi code (mình **chưa** xác nhận được)

- Lúc điều tra: **`adb` trả "no devices/emulators found"** (máy đã ngắt wireless debugging) →
  **mở lại kết nối trước** (xem `ADB-TEST.md` §1).
- Chưa từng thấy nút `"Add to vocabulary builder"` **trên A54 thật**. Có 3 ứng viên:
  1. nút đang hiện mà chủ dự án không để ý (vậy việc cần làm = **bật auto** cho khỏi bấm),
  2. nút bị ẩn do setting **`dict_button_config`** (layout nút popup lưu trong settings — nếu
     config cũ không chứa id `vocabulary` → nút biến mất, `readerdictionary.lua:529/541`),
  3. plugin load lỗi → xem logcat (`registered to main menu` của `vocabulary_builder`).

---

## 2. KẾ HOẠCH ĐỀ XUẤT (thứ tự ưu tiên)

### Bước 0 — Chẩn đoán máy thật (~15')
1. Kết nối A54; `adb logcat -c` → mở sách → **bôi đen1 từ** → screenshot popup.
2. Ghi lại: có nút `vocabulary`? nút nào? Chụp **đủ trang** popup (popup cuộn/đổi trang — xem `ADB-TEST.md` §2).
3. Đối chiếu `grep -n dict_button_config /sdcard/koreader/settings.reader.lua` và
   `grep -n vocabulary_builder /sdcard/koreader/settings.reader.lua`.
4. Kết quả bước này quyết định nhánh: **thiếu nút → sửa config/layout**; **có nút → chỉ cần bật auto**.

### Bước 1 — Bật **auto-save mặc định** (nhánh khuyến nghị — khớp tiêu chí V1.1 "máy mới cài là chạy")
- **Máy MỚI:** bổ sung key vào `deploy/settings.reader.lua` (template, **chỉ ghi khi chưa có file**):
  ```lua
  vocabulary_builder = { enabled = true, with_context = true },
  ```
- **Máy ĐANG chạy (A54):** `settings.reader.lua` là của người dùng → **KHÔNG push đè**;
  either (a) mở app → `Menu > Vocabulary builder` → bật switch "Enable" (bấm tay1 lần, an toàn),
  or (b) **merge tay** key vào file trên máy (backup `settings.reader.lua.bak-<ngày>` trước).
- **Ép mỗi boot (giống3 key V1):** mở rộng `deploy/patches/1-00-v1-defaults.lua` — hàm `ensure_key`
  hiện **chỉ ép string/boolean** → thêm nhánh table (idempotent, ghi dạng
  `["vocabulary_builder"] = { enabled = true, with_context = true },`). ⚠️ Patch này bị ép **mỗi
  boot** → nếu chủ dự án muốn user tự tắt được thì **KHÔNG dùng patch**, chỉ template + menu.
  → **Hỏi chủ dự án chọn (a) ép cứng hay (b) chỉ mặc định cho máy mới.**

### Bước 2 — Giao diện tiếng Việt cho nút/menu
- Kiểm tra nhãn đã dịch: `"Add to vocabulary builder"` / `"Vocabulary builder"` / `"Got it"` /
  `"Forgot"` → KOReader có bản dịch `vi` (đã ép `language=vi`); nếu thiếu → **đừng sửa core KOReader**
  (sẽ conflict khi nâng version) — ghi nhận & báo chủ dự án.
- Nếu muốn nhãn riêng "Lưu từ" → dùng nút `my_ai`-style hoặc đổi qua config, **tránh patch core**.

### Bước 3 — Bộ từ điển Trung–Việt (xem §1.2)
- Tra thật1 từ Trung (`一`, `你好`…) trên máy → ra nghĩa Việt không?
- Sai → báo chủ dự án cung cấp bộ `.ifo/.idx/.dict.dz`; thêm vào `deploy/data/dict/` + chạy
  `stage-apk.sh` (SAFETY check sẽ kiểm `dict`) + build APK mới.

### Bước 4 — (TUỲ CHỌN, CHỈ KHI ĐƯỢC DUYỆT) Nối "từ đã tra" với Sổ tay AI
- Ý tưởng: nút `"Lưu vào Sổ tay"` ngay trong popup → `AIActions.saveToNotebook{...}` (đã có thật,
  `deploy/plugins/my_ai.koplugin/ai_actions.lua:386`).
- ⚠️ **Không làm mặc định** — đụng plugin AI đang nghiệm thu tốt. Phải hỏi trước.

### Bước 5 — Verify → build → test → bàn giao
1. **Verify host** (bắt buộc, gate `AGENTS.md` — **`set -o pipefail`**):
   - Viết `deploy/verify/verify-vocab.lua` kiểm: (i) nguồn `vocabbuilder` còn `onWordLookedUp`
     + `registerDictButtons`; (ii) setting mặc định theo cam kết; (iii) patch/template chứa key
     (nếu làm Bước 1); (iv) file `deploy/data/dict/*.ifo` đủ; (v) `main.lua` của plugin không bị
     đụng. Style stub theo `verify-my-ai.lua` (stub `sqlite`/`lfs` — **container không có deps Python/Lua
     của KOReader**).
   - Thêm `verify-vocab` vào chuỗi gate trong `AGENTS.md` → chạy đủ **6 verify, `exit=0`**.
2. **Regression (các chức năng khác giữ vững):** `MY_AI` (tóm tắt/giải thích/hỏi tiếp/Học AN-ZH +
   ✎ Ghi chú/Sổ tay) · `TTS` ▶ Đọc · `VLC` live · `ambient` · `V1DEFAULTS` → **toàn bộ OK**.
3. **Device:** `stage-apk.sh` (VERSION mới, ví dụ `V1.3.15-vocab-<yyyymmdd>`) → build →
   `bash deploy/sign-apk.sh` (**bắt buộc `CN=Kho Sach`**) → V-PACK → cài A54 → kiểm:
   - tra1 từ EN–VI +1 từ Trung–Việt → mở `Menu > Vocabulary builder` thấy thẻ **kèm ngữ cảnh + tên sách**;
   - tra **không bấm nút** mà vẫn vào DB (auto) hoặc nút bấm tay hoạt động (theo nhánh Bước 1);
   - popup hiện `Got it`/`Forgot` khi tới hạn → ôn1 thẻ → `due_time` đổi (đọc sqlite hoặc UI);
   - `lookup_history.lua` có bản ghi mới;
   - `logcat`: 0 `Patching failed`, 0 `FATAL EXCEPTION`, plugin `vocabulary_builder` registered **1 lần**;
   - regression tay: TTS ▶ · AI tóm tắt + hỏi tiếp · ✎ Ghi chú · dịch (Translate) — **không đổi hành vi**.
4. **Bàn giao:** APK + `.sha256` → `deploy/apk/` + `docker cp … sftp:/home/admin/backup/koreader/`
   (đối chiếu `sha256sum`); cập nhật `STATE.md` (header + nhật ký) + `AGENTS.md` mục "Bàn giao APK"
   + thêm mục `## [V3.4]` vào `ADB-TEST.md` nếu đúc kết mới.

---

## 3. DỮ LIỆU NGƯỜI DÙNG — NGUY CƠ LỖI TIỀN

- **`/sdcard/koreader/settings/vocabulary_builder.sqlite3` + `lookup_history.lua` là DỮ LIỆU thật.**
  - `push.sh` / `extractDeploy` **không được** push/đè file này (hiện `stage-apk.sh` chỉ copy
    `settings/cloudstorage.lua` + 2 menu order — **không đưa `.sqlite3` vào bundle**, đừng thêm).
  - `settings.reader.lua`: **chỉ merge key, không bao giờ ghi đè** (template tự nói rõ).
  - Gỡ app KHÔNG mất data (`/sdcard/koreader` giữ nguyên) — nhưng **nhắc chủ dự án backup**
    sqlite trước khi thử cấu hình lạ.
- Trước khi sửa file nào trong `deploy/` → backup có ngày: `xxx.bak-20261113`
  (repo **0 commit**, rollback chỉ bằng backup — baseline phiên trước:
  `/tmp/opencode/noflashcard-baseline-20261113/`).

## 4. BẪY ĐÃ GẶP (đọc `AGENTS.md` mục "Kinh nghiệm" — TÓM TẮT, đừng bỏ qua)

1. Gate **phải có `set -o pipefail`** — thiếu thì test FAIL vẫn ra `exit=0`.
2. `_` (gettext) **không tồn tại global** → `local _ = require("gettext")`; **`for _, x in …` cùng
   scope có `_()` = crash** → dùng `_i`.
3. Lua patterns **KHÔNG có `|`**; patch `ensure_key` từng phải tách nhánh vì lý do này.
4. `lfs.dir` trả **(iterator, dir_obj)** — generic for cần cả 2.
5. **md5 file khớp ≠ code đang chạy** (plugin trùng 2 nơi — đã có patch `1-01-plugin-dedupe.lua`).
6. Verify host **không thay được máy thật** (3 bug V3.3 đều lọt host) → luôn có logcat nền +
   ảnh màn; **đừng tin correlation A/B khi chưa có log/ảnh**.
7. Menu KOReader **lưu trang/tab cuối**, vuốt = **đóng menu** → xem `ADB-TEST.md` mục `[V3.3.5]`.
8. Không launch khi màn hình tắt; `crashReport()` tự `logcat -c` → mất log (chạy nền trước).
9. **Đổi model giọng / voice bank / tham số TTS / prompt AI = cấm khi chưa duyệt.**

## 5. Definition of Done

1. Verify host: **6 verify `*_VERIFY_OK`, `exit=0`** (dán output thật + exit code vào `STATE.md`).
2. Máy A54: tra từ → **lưu được** (auto hoặc nút) → xem được trong Vocabulary builder → ôn được;
   **0 lỗi logcat**; regression AI/TTS/Ghi chú/dịch **vẫn PASS**.
3. APK ký `CN=Kho Sach` + sha256 + up SFTP; `STATE.md` + `AGENTS.md` cập nhật; `ADB-TEST.md`
   có mục `## [V3.4]` nếu có đúc kết.
4. Nếu làm Bước 1 ép patch → ghi rõ trong `STATE.md` là **"ép mỗi boot"** và đã hỏi chủ dự án.
