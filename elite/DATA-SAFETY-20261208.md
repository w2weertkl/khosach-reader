# DATA SAFETY — câu trả lời form Play Console cho ELITE (08/12/2026)

> Nguồn: đo thật từ APK `KhoSachElite-V3.0.73-elite-novlc-fops` (aapt2 manifest) + đọc code
> (không suy đoán). Admin dùng bảng này điền form Data safety trên Console (E6).
> Privacy policy: https://koreader.mdsboox.shop/privacy.html

## 1. Bảng quyền ELITE (aapt2 dump badging — đã verify ở việc #3)

| Quyền | Loại | Dùng để làm gì (bằng chứng code) |
|---|---|---|
| INTERNET | normal | Sync sách/ghi chú lên server riêng · AI Gemini · thời tiết Open-Meteo |
| ACCESS_NETWORK_STATE | normal | Kiểm tra mạng trước khi sync/AI (`NetworkMgr`) |
| READ/WRITE_EXTERNAL_STORAGE (maxSdkVersion 29) | legacy, chỉ Android ≤10 | Đọc sách máy cũ (Android 11+ dùng SAF tree, không cần) |
| WRITE_SETTINGS | special | Giữ sáng màn hình / chỉnh độ sáng khi đọc (`Timeout.kt`, device lights) |
| RECORD_AUDIO | runtime | Nhập liệu giọng nói — STT **offline on-device** (sherpa-onnx, `asr.lua`), âm thanh KHÔNG rời máy |
| FOREGROUND_SERVICE + _MEDIA_PLAYBACK | normal (API 34) | Giữ TTS đọc nền khi tắt màn hình (`TtsService`, type mediaPlayback) |
| WAKE_LOCK | normal | Giữ CPU khi đọc nền (thả khi dừng — đã test) |

**KHÔNG có:** `MANAGE_EXTERNAL_STORAGE` · `QUERY_ALL_PACKAGES` · `REQUEST_INSTALL_PACKAGES` ·
location · contacts · camera · SMS · quảng cáo · analytics · crash-upload tự động.

## 2. Dữ liệu thu thập — trả lời form

| Loại dữ liệu (Play) | Có thu thập? | Chi tiết |
|---|---|---|
| Tệp và tài liệu (sách, ghi chú, highlight, vị trí đọc) | **CÓ — do user chủ động** | Sync lên server riêng `synccbox.*.workers.dev` khi user bấm Sync (Tab8C↔Lenovo đã test). Mục đích: App functionality. Không chia sẻ bên thứ 3. User xoá được (xoá file/ghi chú trên máy + server theo group) |
| API key Gemini | **CÓ — do user nhập** | Mặc định rỗng (`ai_config.lua`), user tự nhập key của mình trong app → gửi thẳng tới `generativelanguage.googleapis.com` khi user gọi AI. Dev không thấy key |
| Giọng nói / âm thanh mic | **XỬ LÝ ON-DEVICE** | STT sherpa-onnx trong APK, không upload. Form Play: khai "Audio — processed on device, not collected" |
| Vị trí | KHÔNG | Thời tiết dùng thành phố user chọn trong menu (mặc định Hà Nội), gọi `api.open-meteo.com` không kèm GPS |
| Thông tin cá nhân / tài chính / sức khoẻ / danh bạ / tin nhắn | KHÔNG | — |
| Crash log | KHÔNG tự động gửi | `crash.log` chỉ ghi file local khi crash, không upload |
| Mã định danh (device ID, advertising ID) | KHÔNG | Sync dùng `device_token` ngẫu nhiên do app sinh (64 hex), không phải ID phần cứng |

## 3. Câu trả lời nhanh cho form

- Thu thập dữ liệu? **Có** (files/docs + API key do user cung cấp/chủ động sync).
- Chia sẻ với bên thứ 3? **Có, giới hạn**: Google (Gemini API, khi user gọi AI) — user tự mang key.
- Mã hoá khi truyền? **Có** (https toàn bộ; `usesCleartextTraffic=false` ở elite).
- Cho phép yêu cầu xoá dữ liệu? **Có** (xoá trên máy + server group; liên hệ `w2weertkl@gmail.com`).
- Gia đình/trẻ em? App đọc sách chung, không nhắm trẻ em; không có content rating hạn chế đặc biệt (rating do Console quyết).
