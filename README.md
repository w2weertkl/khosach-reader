# Kho Sách — nguồn phía dự án (KOReader custom)

Thương hiệu + tinh chỉnh KOReader thành APK **"Kho Sách"**: tiếng Việt mặc định,
màn hình Quản lý sách (QSL), AI học ngôn ngữ (my_ai), đọc sách bằng giọng nói
offline (Piper TTS), nhập giọng nói, viết trên trang, đồng bộ đa máy (syncbox).

Repo này chứa **phần nguồn của dự án**:

- `deploy/` — bundle đóng vào APK: `patches/` (user patches cho KOReader),
  `plugins/` (my_ai, tts, writenote, viettrang qua proto, voiceinput, syncbox,
  ambientsound, vlcplayer), `settings/` (menu order + mặc định V1), `panels/`
  (mô-đun QSL), `fonts/`, `icons/`, `native/` (nguồn C cho ttsworker) và các
  script `stage-apk.sh` / `build-apk.sh` / `build-aab.sh` / `verify.sh`.
- `proto-viettrang/` — plugin "Viết trên trang" + bộ verify của nó.
- `docs/`, `elite/` — tài liệu dự án, kế hoạch bản ELITE (Google Play).
- Gốc repo: `AGENTS.md` (quy tắc làm việc/verify), `STATE.md` (trạng thái),
  `ADB-TEST.md` (test máy thật), các `HANDOVER-*.md`.

**Chưa gồm trong repo** (nặng/binary, đưa qua GitHub Releases hoặc tải riêng):

- Source KOReader: nằm ở **submodule `koreader/`** trỏ về fork
  [`w2weertkl/koreader`](https://github.com/w2weertkl/koreader) nhánh `khosach`
  (gốc upstream `koreader/koreader` + các sửa cục bộ của dự án; hai submodule
  con `base` và `luajit-launcher` cũng trỏ về fork `w2weertkl/*` tương ứng).
  Clone đủ cây build: `git clone --recurse-submodules <repo này>`.
- Dữ liệu đóng gói `deploy/data/` (model Piper/ASR, từ điển, âm thanh) — nặng,
  tải qua các script fetch trong `deploy/tools/` khi đóng bundle đầy đủ.
- File APK và keystore ký — **không bao giờ nằm trong repo** (`.gitignore` đã chặn).

Mốc hiện tại: bundle `V3.0.78-elite-fix20261219b` / `V1.3.143-fix20261219b` /
`V2.0.118-lite-fix20261219b` (19/12/2026) — gate `verify.sh --full` xanh 3 nhánh
FULL/LITE/ELITE.
