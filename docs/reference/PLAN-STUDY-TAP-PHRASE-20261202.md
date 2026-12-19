# Kế hoạch SƠ BỘ — Cách B: cụm ngoại ngữ gạch chân + chạm để đọc (inline trong kết quả Học Anh/Trung)

> Ngày: 2026-12-02 · Phiên khảo sát, chưa code. Scope: chỉ cửa sổ kết quả `AI: Học tiếng Anh/Trung`.
> Đọc cùng: `deploy/plugins/my_ai.koplugin/ai_prompts.lua` (prompt study) · `ai_window.lua` (ScrollTextWidget) · `ai_actions.lua` (readAloud/guess_lang) · `deploy/plugins/tts.koplugin/main.lua` (readText).

## 1. Mục tiêu

Trong kết quả Học Anh/Trung, mọi cụm ngoại ngữ ở mục 2 (và nếu được: cụm trích trong mục 1/3/4) hiện **gạch chân**; chạm vào cụm → đọc to **đúng cụm đó** bằng giọng `en`/`zh` (không đọc cả bài).

## 2. Hiện trạng (vì sao phải làm mới)

- Prompt study (`ai_prompts.lua:71-112`): text thuần, cấm Markdown → không có marker máy parse được.
- Hiển thị (`ai_window.lua:181-189`): `ScrollTextWidget` → `TextBoxWidget`, chỉ cuộn + tap-ngoài-đóng; TextBoxWidget chỉ có `TapImage`/`getCharPosAtXY`, **không có link/underline inline**.
- TTS sẵn: `AIActions.readAloud(ui,text,lang)` → `ui.tts.readText(text,{lang})` (`ai_actions.lua:258-275`); nút `▶ Đọc` hiện đọc cả bài (`main.lua:779-802`).
- `UnderlineContainer` chỉ dùng cho menu/focus, không dùng cho chữ inline.

## 3. Thiết kế cách B (inline)

1. **Prompt có marker máy đọc:** thêm quy ước không hiện cho người đọc, vd `⟦EN|hello⟧` / `⟦ZH|你好⟧`, hoặc `[[P:en]]...[[/P]]`. Parser tách → danh sách `{ text, lang, char_range }`. Text hiển thị = bản đã bỏ marker.
2. **Widget mới** (vd `PhraseTapTextWidget`, kế thừa/quấn `TextBoxWidget` trong `ai_window.lua`):
   - Sau layout, map mỗi phrase → danh sách rect dòng (dùng `getCharPos`/`getLineHeight` + đo lại khi scroll/resize).
   - Vẽ underline thủ công (1px đen, cách baseline 1-2px) trên `Blitbuffer`, refresh `partial`.
   - Bắt `tap`: `getCharPosAtXY(x,y)` → phrase chứa charpos → gọi `on_phrase_tap(phrase)`.
   - Miss tap (sai ±1 dòng do e-ink) → bỏ qua, không crash; tap ngoài phrase = cuộn như cũ.
3. **Đọc từng cụm:** `on_phrase_tap` → `AIActions.readAloud(ui, phrase.text, phrase.lang)`; đang đọc thì tap cụm khác = dừng + đọc cụm mới; hiện `InfoMessage` ngắn hoặc đổi dòng trạng thái "Đang đọc: …".
4. **Fallback:** parse fail / widget lỗi → quay về text thuần + nút `▶ Đọc` cũ (không trắng màn, không crash).

## 4. Bước làm (sơ bộ, chưa chốt thứ tự)

- P0: spike đo `TextBoxWidget:getCharPosAtXY` + vẽ đè underline trên 1 màn test (host verify stub + screenshot Tab8C).
- P1: đổi prompt study + parser marker (host test: 10 đoạn EN/ZH mẫu → parse đúng 100%).
- P2: widget underline + tap + giữ scroll ratio khi `reinit` (như `AIWindow:reinit` hiện tại).
- P3: nối TTS per-phrase + lang (`en`/`zh` từ marker, fallback `guess_lang`), kiểm model Piper en/zh có trên máy.
- P4: gate + device test (tap 20 cụm EN/ZH, đo miss-rate, logcat `Patching failed=0`).

## 5. Rủi ro lớn

- Map tọa độ ↔ chữ lệch khi cuộn/font đổi; tap e-ink khó trúng cụm ngắn (1-2 từ).
- AI không tuân marker → parse rớt → phải fallback + retry prompt.
- Model Piper `en`/`zh` thiếu trên máy → phải báo rõ + dùng system TTS.
- Sửa `ai_window.lua` là file trong bundle → phải bump marker cả 2 nhánh + update `verify-lite` (quy tắc 4 mục trong AGENTS.md).

## 6. Verify dự kiến

- Host: parser test + stub `readAloud` đúng lang + widget không crash khi text rỗng/marker sai.
- Máy: tap từng cụm đọc đúng giọng, tap ngoài không làm gì, cuộn + xoay không lệch gạch chân, regression `▶ Đọc` cả bài + Ghi chú vẫn chạy.

## 7. Câu hỏi để chốt trước khi code thật

1. Chỉ gạch chân mục 2, hay mọi cụm EN/ZH trong cả 4 mục + bản dịch?
2. Chạm thì đọc mỗi cụm, hay đọc "cụm + nghĩa Việt"?
3. Underline liền hay đứt nét / màu xám cho đỡ rối trên e-ink?
