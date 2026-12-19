# PLAN — Tiết kiệm token/tài nguyên cho dự án koreader (05/12/2026)

> **Trạng thái: ✅ ĐÃ LÀM XONG 05/12/2026** — A+B+C đủ, gate `verify --full` exit 0 sau mọi sửa đổi.
> (`STATE.md` 61,6→26,0 KB · root 5 HANDOVER/0 `.bak` · APK 44 file, 8,9 GB · SFTP apk-old-20261205 sha OK)
> Lý do cần plan: sửa >3 file (quy tắc phiên toàn cục).
> Số liệu đo thật ngày 05/12, không ước lượng.

## 0. Bối cảnh (3 dòng)

Dự án phình: `STATE.md` **61,6 KB** (§5 nhật ký 22 entry ≈ 35 KB, gấp đôi quy tắc "chỉ 2 entry"),
root có **12 HANDOVER + 7 file .bak**, `deploy/apk` **61 APK / 12 GB** (19 cái không registry ≈ 3,4 GB),
mỗi lần gate lại `apk add` trong docker. Chưa có `.opencode/` riêng cho dự án.

⚠️ **PHÁT HIỆN**: `STATE.md` bị ghi đổi lúc 14:20:40 giữa phiên này (thêm entry QSL15) —
**có nguồn ghi thứ 2 đang chạy**. Bước 4 (cắt §5) làm **cuối cùng**, đọc lại ngay trước khi sửa;
nếu mtime lại đổi → dừng hỏi user.

## 1. Phạm vi đã chốt (user chọn 3/5)

| # | Việc | File đụng |
|---|---|---|
| A | Cắt STATE.md §5 + dọn HANDOVER/.bak | STATE.md, ~10 file .md move, file mới `docs/NHAT-KY-202612.md` |
| B | Tạo `.opencode/` cho dự án | 4 file mới (commands/skills/agents) — **không đụng bundle** |
| C | Tối ưu verify + watcher + dọn APK | `deploy/verify.sh`, `~/.config/opencode/opencode.json`, move 17 APK |

**Không làm** (đã loại): git commit/worktree (chưa xác nhận), warming (tốn tiền), MCP mới.

## 2. Chi tiết từng bước

### A. Cắt STATE.md §5 + dọn root (token: −35 KB mỗi phiên)

1. `cp STATE.md STATE.md.bak-20261205` (backup kèm ngày theo quy tắc).
2. Tạo `docs/NHAT-KY-202612.md` — chuyển **20 entry cũ** của §5 (03→05/12) vào đó;
   giữ trong STATE **2 entry mới nhất** (QSL15, QSL14). Sửa header §5 ghi rõ 2 file lịch sử
   (`NHAT-KY-20261121-20261130.md` = tháng 11, `NHAT-KY-202612.md` = tháng 12).
   - ✅ `check-docs` không đụng: marker FULL/LITE/ELITE đều nằm §1 (dòng 39…), ref `NHAT-KY` tìm thấy file mới.
3. Move HANDOVER đã đóng → `docs/archive-20261205/` (check-docs tìm `maxdepth 4` nên ref vẫn pass):

   | Move | Bằng chứng |
   |---|---|
   | `HANDOVER-DELAY-NET-BUT.md` | "(CŨ) — đã bị thay thế 26/11" |
   | `HANDOVER-KE-SACH-20261129.md` | "ĐÃ ĐÓNG ĐỢT" |
   | `HANDOVER-KE-SACH-20261130.md` | "KỆ SÁCH — ĐÃ BỎ 01/12" |
   | `HANDOVER-PEN-FAST-REFRESH.md` | "ĐÃ PHÁT HÀNH" |
   | `HANDOVER-QSL-MENU-20261204.md` | "✅ PHIÊN 2 — ĐÃ GIẢI" |
   | `HANDOVER-QSL-LAYOUT-20261204.md` | QSL9c PASS, series đã đi tiếp QSL12–15 |
   | `HANDOVER-QSL12-LUOI-CHAM-20261205.md` | header "CHƯA CODE" nhưng §5: QSL12→15 đã code+test PASS |

   **GIỮ root**: `SYNCBOX-V2` (đang làm) · `TTS-BOOX` (chưa làm) · `V34-DICTVOCAB` (chưa code) ·
   `PLAY-RELEASE` (chuẩn bị) · ⚠️ `TTS-PREFETCH-20261204` — **hỏi user** (header "CHƯA test xong"
   nhưng §5 thấy đã làm tiếp TTS P1b).
4. Move 7 file `.bak` cũ (`STATE.md.bak-*` ×5, `AGENTS.md.bak-*` ×2) → `docs/archive-20261205/bak/`
   (bỏ khỏi root cho agent khỏi đọc nhầm, đúng quy tắc backup-mới-đè-cũ).
5. **Gate A**: `bash deploy/check-docs.sh` → `CHECK_DOCS_OK`.

### B. Tạo `.opencode/` cho dự án (mới, không đụng bundle — không bump marker)

| File | Nội dung |
|---|---|
| `.opencode/commands/gate.md` | Shell block `` !`bash deploy/verify.sh --full 2>&1 \| tail -40` `` → output thật + `VERIFY_FULL_EXIT=` vào prompt; agent dán kèm exit code, **không sửa file** (giống lệnh `/check` hiện có nhưng chạy thật ngay, không phải mô tả) |
| `.opencode/commands/build.md` | Template **không shell block** (build gradle vài phút, block có thể timeout) → hướng dẫn agent chạy `bash deploy/build-apk.sh $1` ở background rồi báo `BUILD_RESULT` |
| `.opencode/skills/adb-test/SKILL.md` | description: "dùng khi test máy Android thật (logcat, tọa độ, cài APK, dumpsys)"; body: chỉ dẫn đọc `ADB-TEST.md` 85 KB **theo mục** thay vì nạp trọn |
| `.opencode/agents/verify.md` | subagent read-only (`deny edit`), chạy gate báo output — chạy nền được khi phiên chính đang làm việc khác |

- **Gate B**: mở TUI gõ `/gate` thử (user), hoặc không — file không vào bundle nên không ảnh hưởng APK.

### C. Tối ưu verify + watcher + dọn APK

1. **Docker image cho gate** (bỏ `apk add` ~5–10 s mỗi lần chạy):
   - Tạo `deploy/verify/Dockerfile` (`FROM alpine:latest` + `lua5.1 lua5.1-lpeg lua-json4`).
   - Sửa `deploy/verify.sh`: nếu image `khosach-verify:1` chưa có → `docker build` một lần;
     fallback `alpine:latest` + `apk add` cũ nếu build fail (mất mạng vẫn chạy được).
   - ⚠️ `verify.sh` **không nằm trong bundle** (stage chỉ cp patch/plugin/… theo list tường minh)
     → không bump marker; nhưng vẫn chạy lại gate đầy đủ cho chắc.
2. **Watcher** — sửa `~/.config/opencode/opencode.json` (global, pattern generic, không đụng secret):
   thêm vào `watcher.ignore`: `deploy/apk/**`, `**/*.apk`, `**/*.aab`,
   `koreader/build/**`, `koreader/install/**` → ngừng theo dõi ~13 GB binary + thư mục build.
3. **Dọn 17 APK không registry, không tham chiếu văn bản** ≈ **2,9 GB**
   (19 cái không registry − 2 penfast phải giữ vì `AGENTS.md` + handover đang trỏ rollback):
   - **Giữ**: mọi APK trong `docs/apk-registry.md` (42) + `KhoSach-V3.3.51-penfast` +
     `KhoSachLite-V2.0.26-penfast`.
   - **Move** (list đầy đủ trong `/tmp/unreg.txt`): 12 APK Elite e6b→e6e/p1/qsl9d/qsl10→qsl11
     + 5 bản diag `qsl13diag*`.
   - Quy trình **không xóa khi chưa xác nhận**:
     1. `docker cp` + `.sha256` → `sftp:/home/admin/backup/koreader/apk-old-20261205/`;
     2. đếm file + đối chiếu sha256 bên SFTP;
     3. **hỏi user** → mới `rm` bản local;
     4. chạy lại `bash deploy/check-docs.sh` (registry 42 file phải còn nguyên).
4. **Gate C (bắt buộc, dán output thật)**:
   ```bash
   ELITE=1 bash deploy/stage-apk.sh        # nhánh đang stage = ELITE V3.0.46-qsl15 (đọc lại marker trước)
   bash deploy/verify.sh --full            # kỳ vọng VERIFY_FULL_EXIT=0 + CHECK_DOCS_OK
   ```

## 4. Thứ tự thực thi & rủi ro

```
A (docs, check-docs) → B (.opencode) → C1 verify.sh (gate --full) → C2 watcher → C3 APK (SFTP → hỏi → rm) → cập nhật STATE + 1 dòng nhật ký
```

| Rủi ro | Khắc phục |
|---|---|
| Nguồn ghi thứ 2 sửa STATE.md giữa chừng | Bước A2 làm cuối, đọc mtime ngay trước khi sửa; đổi bất thường → dừng hỏi |
| Move HANDOVER làm ref vỡ | `check-docs.sh` tìm maxdepth 4 → chạy gate A chứng minh |
| Sửa `verify.sh` hỏng gate | Image build fail → fallback code cũ; gate --full trước/sau |
| Mất APK rollback | 2 penfast + 42 registry được loại khỏi danh sách move bằng grep thật |
| Xóa nhầm APK đang cài máy | Chỉ move APK **không** nằm registry; SFTP xong mới hỏi xóa |

## 5. Definition of done

1. `bash deploy/verify.sh --full` → **exit 0**, dán output thật (đã gồm `CHECK_DOCS_OK`).
2. `STATE.md` ≤ ~28 KB, §5 đúng 2 entry; root còn ≤5 HANDOVER, 0 file `.bak`.
3. APK local = 44 file (42 registry + 2 penfast); bản đã move xác nhận sha trên SFTP.
4. Cập nhật `STATE.md` + 1 dòng nhật ký; nhắc user backup file xuất sang SFTP.
