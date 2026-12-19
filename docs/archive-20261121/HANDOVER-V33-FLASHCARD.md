# HANDOVER — Phiên "Cửa sổ kết quả AI" + "Tính năng V2" + "Flashcard" (2026-11-13)

> ⛔ **LỖI THỜI (2026-11-13): tính năng flashcard ĐÃ GỠ khỏi Kho Sách.** Vấn đề mở §2
> ("Lưu flashcard không thấy file") đã đóng: file JSON được lưu đúng, chỉ bị FileManager ẩn vì
> `.json` không có provider — không phải lỗi lưu. Không cần debug tiếp; xem `STATE.md`.

> Phiên quá dài → bàn giao. Agent sau: đọc file này → `AGENTS.md` → `KEHOACH-AI-FLASHCARD.md`.
> Verify **luôn chạy với `set -o pipefail`** (xem `AGENTS.md` — bug gate cũ: `lua5.1 … | tail -1`
> nuốt exit code của test fail).

---

## 1. ĐÃ HOÀN THÀT (verify host `exit=0`)

### Verify
| Script | Cuối phiên | Baseline đầu phiên |
|---|---|---|
| `verify-my-ai.lua` | **560 passed, 0 failed** | 184 |
| `verify-tts.lua` | **156 passed, 0 failed** | 131 |
| `verify-vlcplayer` · `v1defaults` · `ambientsound` | OK | OK |
| Tổng (gate) | `V1_SYNTAX_OK` + 5 marker + **`*_VERIFY_EXIT=0`** | — |

### File đã sửa/thêm
> Repo **0 commit** → rollback bằng backup, KHÔNG `git checkout`.
> Backup: `/tmp/opencode/v32-panel-baseline/` (đợt cửa sổ AI) · `/tmp/opencode/flashcard-baseline-20261113/` (5 file đợt flashcard)

| File | Nội dung |
|---|---|
| `my_ai/flashcard.lua` **MỚI** | P1: parse/validate (JSON độc — không bao giờ `loadstring` · 0–5 thẻ · `evidence` phải là nguyên văn trong passage · cắt UTF-8) · lịch **1/3/7/14/30** ngày · **lưu transactional** (`tmp` cùng thư mục → kiểm write/close → `rename`; file hỏng → `corrupt_existing` KHÔNG đè; `book_id` theo **đường dẫn**) · `fit_passage` (cắt theo câu, `cannot_fit` → không gửi) · `load_deck` **fill default** cho deck cũ · prompt + **system riêng** cho JSON |
| `my_ai/ai_actions.lua` | + `shareText`/`canShare` (F19, ẩn nút khi generic=no) · `guess_lang` (Hán→zh, dấu VI→vi, stopword EN→en, **nil → UI hỏi giọng**) · `saveToNotebook` (tên file ổn định · trùng sau clean → hậu tố `-2` · mkdir→open→write→close báo lỗi từng bước, **không báo lưu khi ghi lỗi**) · `buildFollowUp` đổi contract = **chỉ câu hỏi** (chống gửi lặp kết quả) · `build_note_text(title, result, passage)` **kèm ĐOẠN GỐC** |
| `my_ai/ai_window.lua` **MỚI** | TitleBar + ScrollTextWidget + ButtonTable · nút `▶ Đọc ↔ ■ Dừng` · **`Hỏi tiếp`** · `✎ Ghi chú` · `Sao chép` · `Thêm…` · `Đóng` · dòng trạng thái · **KHÔNG MovableContainer** (tránh F8) · set-field `key_events` (giữ phím Home của `InputContainer:_init`) |
| `my_ai/main.lua` | callback `function(this, index)` → truyền xuyên suốt · `showAIWindow(title, text, index, passage)` · **Phase 0a-c**: sửa `doGenerate` **thiếu index** (bug từng bị source-check bỏ sót) + test xuyên luồng · **Phase A** Chia sẻ · **B** Đọc đoạn gốc (truyền `passage` + picker giọng khi không chắc) · **C** Sổ tay · **D** Hỏi tiếp (Quick Questions §1.1 + `_ai_session` chỉ set khi **ok** + `_ai_sending` chống gửi trùng + lỗi → giữ kết quả cũ) · `generateCards` (P2) · `createFlashcard`/`_fc_run`/`_fc_too_long`/`_fc_review`/`_fc_edit_card` (P3a) · `reviewFlashcards`/`_fc_show_card`/`_fc_mark_current` (P3b) · `addToMainMenu` + **`Ôn flashcard`** |
| `my_ai/ai.lua` | `utf8_trunc` (cắt không bẻ UTF-8) · `prepare_text` **được gọi thật** (0c) · `fit_history` (cắt byte, giữ lượt đầu+cuối, xen kẽ) · `build_body` nhận **`opts.history`** + budget chia sẻ (`MAX_INPUT_CHARS`/`MIN_LAST_TEXT`) + **enforce xen kẽ** · `_post` trả `truncated` · `generate` → cảnh báo `input_truncated` |
| `tts.koplugin/main.lua` | mode `"text"` · API `readText/stopReading/isReading` · `open_backend(lang_override)` · `sync_page` bỏ `"text"` (F18) · **F17: sửa 16 chỗ `UIManager:close()` NO-OP** (dùng widget thật; nhánh `end` dùng `UIManager` đã require — bug CŨ từ V3.1, verify cũ không check) |
| `verify/verify-my-ai.lua` | +~380 check · stubs mở rộng (device share, uimanager.forceRePaint, buttondialog/confirmbox **ghi nhận dialog**, datastorage, lfs `dir`/`mkdir`, util.replaceAllInvalidChars thật, ffi/util template **thay %1 thật**) · **bọc test trong function** vì Lua5.1 limit **200 local/function** |
| `verify/verify-tts.lua` | section **T10** (API đọc + F17/F18 contract) |
| `deploy/stage-apk.sh` · `push.sh` | **F10**: + `flashcard.lua` · marker stage = `V1.3.13-flashcardfix-20261113` |
| `AGENTS.md` | lệnh verify thêm **`set -o pipefail`** + cảnh báo (bug gate: `false | tail -1 && echo` vẫn chạy) |

### APK
```
deploy/apk/KhoSach-V3.3.4-flashcardfix-20261113.apk   (274.675.001 B)
sha256 3f947dd7f86932559870f82a1f4abc27f0bcd6eb7bc89ef089c0854f59d2de0d  (+ .sha256)
marker V1.3.13-flashcardfix-20261113 · bundle 443 file · ký CN=Kho Sach (2ac4328f…)
V-PACK: marker + 203.8MB + tts_worker_submit_ex + libsherpa → PASS
```
- ✅ **ĐÃ CÀI A54**: `install EXIT=0` · quyền `MANAGE_EXTERNAL_STORAGE: allow` · extract **`copied=443 skipped=0`** · md5 `flashcard.lua` khớp (có fix) · app sống · **0 lỗi** (`Patching failed=0`).
- ⚠️ **LỖI THỜI**: `KhoSach-V3.3.3-flashcardfix-20261113.apk` (marker `V1.3.12`) — build trước khi phát hiện bug `parse_cards` thiếu trường lịch. APK **V3.2.0 / V3.3.2** cũ hơn cũng lỗi thời.

### Bug đã tìm & fix trong phiên này (đọc lại để khỏi đào lại)
1. **`require("ui/manager")` sai tên** (đúng là `ui/uimanager`) ở nhánh `ev=="end"` → nằm trong `scheduleIn` **không pcall** → **crash khi đọc hết**. Mode `"text"` LUÔN đọc hết → luôn dính. *(Đã chứng minh bằng log thật: `package.loadlib … [ui/manager]` ngay sau `reading start mode=text`.)*
2. **Plugin trùng 2 chỗ** (file CWD `filesDir` đè datadir) → *"sửa /sdcard mà code vẫn cũ"*. Fix 3 lớp **do agent khác**: `patches/1-01-plugin-dedupe.lua` + `Assets.bootstrap()` bỏ `koreader-deploy.7z` + `extractDeploy()` dọn bản cũ. → md5 `/sdcard` khớp **KHÔNG** chứng minh code đang chạy.
3. **`doGenerate` không truyền `index`** → `showResult` luôn nhận nil (verify chỉ check chuỗi → lọt) → nay có **test xuyên luồng** (stub HTTP → assert nhận index thật).
4. **`parse_cards` dựng card thủ công** → file JSON thiếu `due_at`/`interval_index`/`id` → `due_cards` coi luôn "tới hạn". Fix: dùng `FC.new_card(...)` + `load_deck` **fill default** cho deck cũ (không mất thẻ, không cần xoá).
5. **Ghi chú/Sổ tay chỉ lưu kết quả, mất đầu vào** → `build_note_text(..., passage)` + truyền `passage` ở **cả 2 chỗ** (`on_note`, `save_notebook`). Test máy: **"đã đạt"**.

---

## 2. ⚠️ VẤN ĐỀ ĐANG MỞ — LÀM ĐẦU TIÊN PHIÊN SAU

### "Tạo flashcard → bấm **Lưu** → thư mục KHÔNG hiện file"
*(Chủ dự án báo sau khi cài lại V3.3.4 sạch; ĐÃ thấy thư mục, vấn đề còn lại = lưu đúng vào đó)*

**Bằng chứng đã có:**
- Lần test **TRƯỚC** (trước khi xoá máy): file **ĐƯỢC tạo** — `/sdcard/koreader/ai-flashcards/download_doyle-land-of-mist.epub.json` (1.209 B, 4 thẻ, evidence khớp nguyên văn).
- Lần test **NAY** (sau cài sạch V3.3.4): bấm Lưu → **không thấy file**.
- Log `flashcard:` (`logger.warn`) **trống** → chưa có bằng chứng fail ở bước nào.

**Nghi vấn cần xác minh (KHÔNG được đoán, phải đo):**

| # | Nghi vấn | Cách kiểm |
|---|---|---|
| 1 | `save_deck` fail ở `mkdir_p` / `open tmp` / `write` / `close` / `rename` → **có toast lỗi hiện không?** | Ảnh màn **ngay sau khi bấm Lưu** + `ACTION_ERRORS`: `mkdir_failed` / `open_failed` / `write_failed` / `rename_failed` / `corrupt_existing` / `deck_over_limit` / `bad_deck` |
| 2 | File tạo ở **đường dẫn khác** chỗ đang xem | `adb shell "find /sdcard/koreader -name '*.json' -path '*flashcard*' \| head"` · so với `DataStorage:getDataDir()` (= `/sdcard/koreader` trên Android) |
| 3 | `book_id` = nil → `_fc_review` báo `no_dir` → **KHÔNG mở được dialog xem trước** | Nếu dialog xem trước **không mở** → rơi vào đây (kiểm `ui.document.file` — chỉ có khi đọc SÁCH, không ở FileManager) |
| 4 | Người dùng bấm Lưu ở dialog **LỖI** (vd dialog "Chọn lại đoạn"/xem trước cũ) | Ảnh màn + log |

**Debug (port wireless đổi liên tục → `adb mdns services`):**
```bash
adb mdns services | grep -oE '[0-9.]+:[0-9]+'   # tìm port
adb connect <ip:port>
# lỗi ẩn của flashcard.lua (logger.warn)
adb logcat -d -s KOReader:V | grep -v adbd | grep -iE "flashcard|save_deck|rename|mkdir|my_ai"
# file ở đâu
adb shell "find /sdcard/koreader -path '*ai-flashcards*' 2>/dev/null"
# đường dẫn app nghĩ
adb shell "ls -la /sdcard/koreader/ai-flashcards/ 2>/dev/null || echo CHUA_TON_TAI"
```

**Sửa rồi thì:** verify gate (pipefail) → `push.sh` (2–4 file) → test máy → **build APK marker mới** → sign → V-PACK → cài.

> ⚠️ **Kinh nghiệm quý của phiên này:** test host PASS **không** đảm bảo chạy thật trên máy
> (bug `ui/manager`, bug plugin trùng, bug thiếu trường JSON — cả 3 đều lọt host test ban đầu).
> Luôn đối chiếu **log máy thật** + **file thật**.

---

## 3. CẦN CẬP NHẬT FILE (agent sau sửa — Plan mode cũ không cho)

- [ ] **`STATE.md`**
  - Header mới: flashcard P0–P3 hoàn tất · verify **560/560 + 156/156 exit=0** · APK `V3.3.4-flashcardfix` đã cài A54 · **vấn đề §2 còn mở**.
  - `Việc kế tiếp`: (a) xử lý §2 "Lưu không thấy file"; (b) nghiệm thu flashcard A–D còn dang dở; (c) test máy cũ còn open (R3 Samsung 18 mục · A5 release · chấm 5 rubric `koreader-v32-ai-study.md`); (d) backup SFTP APK V3.3.4.
  - Nhật ký 1 dòng cho phiên này.
- [ ] **`AGENTS.md`** → mục "Bàn giao APK": trỏ `KhoSach-V3.3.4-flashcardfix-20261113.apk` (hiện vẫn trỏ `V3.3.2-pluginfix`). Pitfall "Plugin trùng 2 nơi" + lệnh verify `pipefail` **đã có sẵn** ✓.
- [ ] **SFTP**: `docker cp deploy/apk/KhoSach-V3.3.4-*.* sftp:/home/admin/backup/koreader/` (+ `.sha256`). *(Đã backup trước: `KEHOACH-AI-FLASHCARD.md`, `flashcard-preview.html`.)*

---

## 4. Nguồn tham khảo
- Kế hoạch flashcard: **`KEHOACH-AI-FLASHCARD.md`** (P0–P5, 140 dòng) + mockup offline `flashcard-preview.html`
- Kế hoạch cửa sổ AI: `/home/ad/.opencode/plan/koreader-v32-ai-panel.md` · `koreader-v32-ai-study.md`
- `HANDOVER-V32.md` (dedupe 3 lớp, cách build) · `ADB-TEST.md` (tọa độ, **`grep -v adbd`**, không launch khi màn tắt)
- Rollback: `/tmp/opencode/flashcard-baseline-20261113/` · `/tmp/opencode/v32-panel-baseline/`

## 5. Test máy A54 — trạng thái cuối
- App = APK `V3.3.4` (marker `V1.3.13`), quyền file `allow`, `ai-notes` + `ai-flashcards` **chưa tồn tại** (xoá sạch trước khi cài → chỉ tạo khi dùng Sổ tay / Tạo flashcard).
- Wireless debugging đổi port mỗi lần → dùng `adb mdns services`.
- **Đã nghiệm thu PASS trên máy:** Sổ tay AI + ✎ Ghi chú **kèm ĐOẠN GỐC** ("đã đạt").
- **Chưa nghiệm thu:** Tạo flashcard (bị §2 chặn) · Ôn offline (P3b, host test PASS) · regression R3.
