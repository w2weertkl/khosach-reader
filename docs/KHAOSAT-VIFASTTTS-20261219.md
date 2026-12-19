# KHAOSAT ViFastTts — Ứng viên thay Piper (mức thử nghiệm, KHÔNG tích hợp)

> 2026-12-19 · Mục tiêu (Admin): "đánh giá xem có đủ tốt để thay Piper — chỉ ở giai đoạn khảo sát thử nghiệm".
> Nguồn: github.com/vifast-oss/ViFastTts (clone `/tmp/opencode/vifast`, KHÔNG đụng repo dự án) ·
> model HF `dvchd/vifasttts-ngochuyen-small` · README đọc đầy đủ (825 dòng).

## 1. Hiện trạng Piper trong app (từ code thật)

| Hạng mục | Giá trị | Nguồn |
|---|---|---|
| Engine | **sherpa-onnx v1.13.8 nhúng** + `libttsworker.so` (thread riêng) | `tts_piper.lua`, `build-ttsworker.sh` |
| Model vi | `vi_VN-csa-voice-piper-v3-medium.onnx` — **5 giọng** (Cake by VPBank), **74MB** | `main.lua:84-101`, `CREDITS.md` |
| **License model** | **MIT** (kế thừa rhasspy/piper-voices) → **OK cho Play** | `CREDITS.md` |
| Tốc độ | ~205 tpm, backend auto/system/piper, mở lại ~7s (77MB block main — có ghi chú) | `main.lua:132,174` |

## 2. ViFastTts — dữ kiện (README + clone thật)

- **Pipeline**: text → frontend âm tiết tiếng Việt (mỗi âm tiết = **7 ID**: âm đầu/đệm/chính/cơ/ngoại + thanh điệu + dấu câu) → acoustic **NAR6.1M** (mel+duration+f0) → vocoder **Vocos13.5M** → **WAV24kHz**.
- **Code license**: **MIT OR Apache-2.0** ✓ · **Model Ngọc Huyền**: dataset `pnnbao-ump/ngochuyen_voice` = **CC BY-NC 4.0 → chỉ nghiên cứu/phi thương mại** ⚠️ (README nói thẳng: "không dùng … production thương mại").
- Số đo tác giả: parser49.104 tổ hợp =0 lỗi · **RTF0.045** (VPS, ONNX CPU) · A/B tai **24/24** chọn model mới so P2 zero-shot · mel free-run16.57dB.
- **ONNX**: fp32/fp16/int8, **2 graph rời** (acoustic + vocoder, **chưa fuse**) + bước iSTFT bằng numpy.
- **Android**: repo có APK tham chiếu (`mobile/android`) + **Rust port** đang tiến độ (desktop/mobile) — nghĩa là tác giả đã chứng minh chạy được trên Android, nhưng là **app riêng**, không phải library tích hợp sẵn.
- Giới hạn (README §9): một checkpoint =1 giọng/1 phương ngữ (không speaker_id) · OOV fallback · muốn nhiều giọng phải train thêm (cần ~15–20h dữ liệu sạch/licensed).

## 3. Thí nghiệm thật trên máy này (19/12)

**Môi trường**: Python3.14 venv · onnxruntime **1.32.0** · numpy2.5.5 · scipy (phải cài thêm — thiếu là fail) · `pip install -e ".[onnx]"`.

**Model** (sha256 khớp script fetch): `acoustic.onnx` **30.2MB** + `vocoder.onnx` **51.6MB** = **81.8MB** (so Piper74MB — tương đương; int8 sẽ giảm nữa).

**Kết quả sinh giọng** (CPU, không redirect — output thật):

| Câu | Nội dung | Audio | Wall | RTF | File |
|---|---|---|---|---|---|
| c1 | "Chào bạn, đây là giọng đọc thử của ứng dụng Kho Sách." |3.05s |2.92s |0.957 (cold) |143KB |
| c2 | Câu có số/ngày (test normalizer): "Ngày mười lăm tháng mười hai…" |4.34s |3.26s |0.752 (cold) |203KB |
| c3 | Đoạn văn3 câu (trang sách…) |13.38s |5.23s |0.391 (cold) |627KB |
| c3 warm ×2 | (chạy lại, cache nóng) |8.04s |2.89s | **≈0.36 steady** | — |

- **RTF ≈0.36** (steady, gồm ~1–1.5s khởi động process Python mỗi lần chạy) = **nhanh hơn realtime ~2.8×** trên CPU máy này. (Lời claim0.045 của tác giả = VPS optimized, khác điều kiện — mình không nhân bản.)
- WAV **24kHz/16bit** đúng như quảng cáo.
- **File nghe**: `sftp:/home/admin/backup/koreader/vifast-khaosat-20261219/{c1,c2,c3}.wav` · sẽ push `/sdcard/Download/vifast-thu/` khi Tab8C/Lenovo online (hiện cả2 đã ngắt adb).

## 4. Đánh giá: "ĐỦ TỐT ĐỂ THAY PIPER?"

| Tiêu chí | Piper (hiện tại) | ViFastTts | Chấm |
|---|---|---|---|
| Chất lượng giọng vi |5 giọng, đã test thật nhiều phiên |1 giọng, **chờ bạn nghe** c1/c2/c3 (A/B24/24 của tác giả so **P2 zero-shot**, KHÔNG phải so Piper) | ⏳ |
| Tốc độ CPU | C++ embedded, ~205 tpm | RTF≈0.36 Python host (Rust port đang làm) | Đủ dùng |
| Dung lượng model |74MB |81.8MB (int8 ≈30–40MB dự kiến) | Tương đương |
| **License model** | **MIT → OK Play** | **CC BY-NC 4.0 → CẤM thương mại** | ❌ **BLOCKER production** |
| Tích hợp vào app | Đã xong (sherpa-onnx) | **Lớn**: frontend âm tiết Python → phải port Lua (normalizer Bắc/Trung/Nam,7-ID, chunking) ·2 graph + iSTFT numpy → **KHÔNG chạy qua sherpa-onnx** (khác kiến trúc Piper/VITS) → cần onnxruntime mới hoặc Rust port của họ | ❌ Rủi ro lớn |
| Đa giọng |5 speaker sẵn |1 checkpoint/1 giọng (train thêm cần data15–20h + license rõ) | ❌ |
| Offline | ✓ | ✓ (ONNX CPU) | ✓ |

### Kết luận (mức khảo sát)
1. **Chất lượng**: kỹ thuật tốt (parser0 lỗi, RTF0.36 thật,24kHz) — **kết quả cuối phụ thuộc TAI BẠN**: nghe3 file ở SFTP rồi phán.
2. **Thay Piper NGAY cho bản Play: KHÔNG** —2 blocker cứng: **license model NC** (Piper hiện tại MIT) + **cổ tích hợp lớn** (frontend Python +2 graph không qua sherpa).
3. **Đáng theo dõi nếu bạn thích giọng**: (a) hỏi tác giả về **bản thương mại/voice licensed** hoặc train giọng riêng (repo hỗ trợ sẵn); (b) theo dõi **Rust port / Android lib** — khi đó tích hợp rẻ hơn nhiều; (c) int8 để gọn dung lượng.
4. **Không làm gì trong bản này** — giữ nguyên Piper (đã ổn, MIT,5 giọng).

## 5. Bổ sung 19/12 — đối chiếu bài viết tham khảo (Đỗ Văn Cường) + Releases

- **Khớp**: mọi con số trong bài (6.1M ·24kHz · ONNX CPU · ~22× realtime = RTF0.045 · công cụ train/export · demo online) **đúng với README + thí nghiệm của mình**; bài cũng ghi **CC BY-NC4.0** như kết luận khảo sát.
- **License bị tác giả NHẮC LẠI ở MỌI release** (v0.3.0→v0.3.5): *"Model/dataset CC-BY-NC; chưa dùng thương mại"* → blocker production **chắc chắn**.
- Tag `n0-ngochuyen-prod-v1` ("prod candidate nội bộ" trong bài) — **404 ở cả2 org** (`vifast-oss`, `dvchd`) → **không công khai**, chưa đánh giá được.
- **Dữ kiện mới quan trọng cho đường tích hợp**: mobile app của họ (Android `versionCode13`, iOS) chạy **Rust core + FFI** (vd `vifasttts_wav_from_pcm16`, `model_urls_json` — `cargo test/clippy` pass mỗi release) → **đường "dùng Rust lib" là THẬT**, không phải suy đoán — giảm đáng kể rủi ro tích hợp nếu đi tiếp sau này.
- Model bundle dạng app: `n0-ngochuyen.vfa` **27.7MB** + `.vfts` **75.8MB** (v0.3.5, kèm SHA256) — packaging nhỏ hơn ONNX thô (81.8MB) ở dạng bundle.
- Tính năng đáng chú ý: **Resolve OOV** (đánh vần acronym `VNG`→"vê en giê"), stream, karaoke/SRT — mức độ sản phẩm đã trưởng thành (v0.3.5,30/10/2026).

## 6. Còn lại / việc cần Admin
- [ ] Nghe `c1/c2/c3.wav` (SFTP) → chấm chất lượng so với Piper trong app.
- [ ] (Khi devices online) push WAV + so sánh tai ngay trên máy.
- [ ] Nếu muốn đi tiếp: mình hỏi chuyên gia về phương án tích hợp (port frontend Lua vs onnxruntime-mobile vs Rust lib) TRƯỚC khi build — đúng quy trình.
