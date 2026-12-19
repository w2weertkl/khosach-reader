--[[--
main.lua — plugin TTS "Đọc văn bản" (V3), tab "Chức năng" (icon PLAY).

Nút: ▶ Đọc trang / ▶ Đọc đoạn chọn · ⏸ Tạm dừng · ▶ Tiếp tục · ■ Dừng
     Ngôn ngữ (vi/en/zh) · Âm lượng TTS (độc lập ambient) · Backend (auto/system/piper)

Kiến trúc (rev.2):
- tts_sm      — state machine chống đọc lặp/bỏ sót/kết quả cũ (verify 14/14)
- tts_text    — text trang (EPUB/PDF) + đoạn chọn + chunk theo câu
- tts_android — backend system (Android TTS qua JNI + TtsHelper — null listener
                crash Android16 đã chứng minh bằng spike)
- tts_piper   — backend nhúng sherpa-onnx + libttsworker (chạy KHÔNG cần engine
                máy — máy không GMS vẫn đọc được) — benchmark RTF 0.21–0.38
- jniplayer   — phát wav piper (tái dùng backend V2, setVolume độc lập)

Hợp đồng backend.play(): true = kick | "wait" = chưa xong (poll lại) | false = stale.
Đồng bộ trang (rev.4 — Phase 1c: GIÂY THẬT, không reset trang cũ):
- GIÂY THẬT: now_s() = fts/1e6 (bug cũ dùng fts nguyên → grace 3s = 3µs).
- grace 10s sau auto_goto: màn hình còn ĐUỢI trang cũ → bỏ qua + retry GotoPage
  mỗi 1.5s; hết cửa sổ mà màn hình kẹt trang cũ → tiếp tục đọc trang mới,
  KHÔNG BAO GIỜ user_goto(trang cũ) (= cơ chế "đọc lại đầu trang").
- user jump thật phải ổn định ≥2s (chống flap 39→40→39 → reset chunk oan).
- mode "selected" KHÔNG sync trang (đoạn chọn không gắn trang).
- log đầy đủ: page+/goto retry/timeout/pause/resume/stop + chunk.

Hooks: pluginshare PS.tts (vlcplayer dừng TTS) · UIManager.quit (đóng TTS khi
thoát) — CẢ HAI stack được với hook ambient V2, không đụng V1/V2.
]]

local Event = require("ui/event")
local ButtonDialog = require("ui/widget/buttondialog")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template

local TTS_SM = require("tts_sm")
local TTS_TEXT = require("tts_text")
local TTS_ANDROID = require("tts_android")
local TTS_PIPER = require("tts_piper")
-- Việc #3 (07/12/2026): foreground service giữ TTS đọc nền (chỉ elite active,
-- FULL/LITE no-op). pcall mọi nơi gọi — JNI/APK cũ không bao giờ crash đọc.
local TTS_FGS = require("tts_fgs")

--------------------------------------------------------------------------------
-- Nhận diện APK LITE (bản LÀM THÊM — full vẫn là bản chính)
--------------------------------------------------------------------------------
-- Marker bundle trong datadir do Assets.kt extractDeploy copy ra:
--   full → "V1.3.19-fullwrite-…"  ·  lite → "V1.4.0-lite-…"
-- Đọc MỘT LẦN lúc nạp plugin. Full KHÔNG có file này hoặc không khớp "-lite-"
-- → IS_LITE=false → mọi hành vi GIỮ NGUYÊN (bản chính không đổi gì).
-- Host verify không có datadir → io.open fail → false (an toàn).
local function bundle_version()
    local ok_ds, DataStorage = pcall(require, "datastorage")
    if not ok_ds or not DataStorage then return "" end
    local ok_dir, dir = pcall(function() return DataStorage:getDataDir() end)
    if not ok_dir or type(dir) ~= "string" then return "" end
    local f = io.open(dir .. "/deploy-version.txt", "rb")
    if not f then return "" end
    local v = f:read("*l") or ""
    f:close()
    return v
end
local IS_LITE = bundle_version():find("-lite-", 1, true) ~= nil

--------------------------------------------------------------------------------
-- Cấu hình (lưu G_reader_settings)
--------------------------------------------------------------------------------

local function cfg_get(key, default)
    local v = G_reader_settings:readSetting("tts_" .. key)
    if v == nil then return default end
    return v
end

local function cfg_set(key, value)
    G_reader_settings:saveSetting("tts_" .. key, value)
end

local LANG_LABELS = { vi = "Tiếng Việt", en = "English", zh = "中文" }
local BACKEND_LABELS = { auto = "Tự động", system = "Hệ thống máy", piper = "Nhúng (Piper)" }
-- 5 giọng của model vi csa (sid 0..4 — theo README CakeByVPBank/piper-v3):
-- CHỈ dùng khi lang=vi + model đa giọng có trên máy (xem tts_piper.model_paths).
-- GIẢM GIỌNG (chủ dự án duyệt 2026-11-17): chỉ OFFER 3 giọng Minh Anh/Quang Huy/
-- Thu Hà (sid 1/2/3). Model giữ nguyên 5 speaker (không đụng ONNX/metadata) —
-- thu hẹp ở tầng UI + chuẩn hóa setting cũ (voice_sid bên dưới). Label 0/4 giữ
-- lại làm tài liệu thứ tự speaker của model, KHÔNG hiện trong menu.
local VI_VOICE_LABELS = {
    [0] = "Ngọc Lan (nữ)",      -- không offer (duyệt bỏ 2026-11-17)
    [1] = "Minh Anh (nữ)",
    [2] = "Quang Huy (nam)",
    [3] = "Thu Hà (nữ)",
    [4] = "Yến Nhi (nữ)",       -- không offer (duyệt bỏ 2026-11-17)
}
local VI_VOICE_SIDS = { 1, 2, 3 }   -- thứ tự nút trong menu Giọng
local VI_VOICE_ALLOWED = { [1] = true, [2] = true, [3] = true }

-- APK LITE: chỉ offer 1 giọng Quang Huy (sid 2). Model csa GIỮ nguyên 1 file
-- 74MB (5 speaker nằm trong ONNX — không đụng model), thu hẹp ở tầng UI.
-- Reassign local → voice_sid() (closure đọc biến) tự chuẩn hóa setting cũ
-- sid 1/3 về 2. BẢN FULL KHÔNG ĐỤNG: IS_LITE=false → bảng giữ nguyên {1,2,3}.
-- (verify-tts T5e chạy host, không có file marker → luôn thấy {1,2,3} — đúng.)
if IS_LITE then
    VI_VOICE_SIDS = { 2 }
    VI_VOICE_ALLOWED = { [2] = true }
    logger.info("tts: LITE bundle → chỉ offer giọng sid=2 (Quang Huy)")
end

-- Đọc tts_voice đã CHUẨN HÓA: giá trị cũ ngoài tập giữ lại (vd máy đã lưu 0/4)
-- → mặc định 2 (Quang Huy) + ghi lại 1 lần để panel/menu không lệch. MỌI chỗ
-- dùng voice (panel, try_piper, fallback) PHẢI qua đây — không cfg_get thô.
local function voice_sid()
    local sid = cfg_get("voice", 2)
    if type(sid) == "number" and VI_VOICE_ALLOWED[sid] then return sid end
    cfg_set("voice", 2)
    logger.info("tts: voice setting cũ (" .. tostring(sid)
        .. ") ngoài tập giữ lại → chuẩn hóa sid=2")
    return 2
end

-- Đồng bộ trang (rev.4 — Phase 1c: GIÂY THẬT, không reset trang cũ)
local AUTO_WINDOW_S = 10     -- grace sau auto_goto: chờ render e-ink tối đa 10s
local GOTO_RETRY_S = 1.5     -- retry GotoPage mỗi 1.5s trong grace
local JUMP_STABLE_S = 2.0    -- user jump phải giữ nguyên chừng này mới chấp nhận
local CHUNK_CHARS = 440      -- chunk ≤440 ký tự (~16-30s audio/utterance — gap-fix
                             -- 2026-11-19: từ 220 → mỗi utterance system chứa 2-4 câu
                             -- → SỐ BOUNDARY giảm ½ → số lần "chờ gap" giảm ½ cả2
                             -- backend; pause giữa câu vẫn do engine tạo tự nhiên)

-- Tốc độ đọc (Phase 2): % so với mặc định — 100% = Piper ~205 tpm / system default.
-- Bậc ±: 5% từ 50→100; trên 100: 112 → 125 → 135 (max 135 — user chốt).
local SPEED_STEPS = { 50, 55, 60, 65, 70, 75, 80, 85, 90, 95, 100, 112, 125, 135 }
local SPEED_PRESETS = { 50, 75, 100, 112, 125, 135 }

--------------------------------------------------------------------------------
-- State (module-level — chia sẻ mọi instance như ambient V2)
--------------------------------------------------------------------------------

local reading = {
    sm = nil,
    backend = nil,
    backend_kind = nil,   -- "system" | "piper"
    backend_lang = nil,
    ui = nil,             -- ReaderUI người start
    mode = nil,           -- "page" | "selected"
    timer = nil,
    close_timer = nil,    -- P1 lazy-close: hẹn đóng engine sau khi đóng sách
    suspend_at = nil,     -- P1b: mốc now_s() lúc onSuspend (đo resume + hạn resume-warm)
    suspend_timer = nil,  -- P1b: hẹn đóng engine khi suspend quá N (giữ RAM nền)
    resumed = false,      -- P1b: vừa resume còn engine sống → lần ▶ sau là resume-warm
    engine_opened = false,-- P1b: process này đã từng mở engine (phân biệt cold)
    synth_t0 = nil,       -- P1b: mốc start SM (đo synth chunk đầu riêng)
    auto_goto = nil,      -- {page=, from=, t=, deadline=} — grace sau page+
    pending_goto = nil,   -- {page=, t=} — user jump chờ xác nhận ổn định ≥2s
}

--- GIÂY THẬT (float). UIManager:getElapsedTimeSinceBoot() trả fts (µs ×1e6)
-- → phải chia 1e6. Bug cũ: dùng thẳng fts làm giây → grace 3s = 3µs,
-- stability 2s = 2µs (log thật: "stable 300996.0s" = 0,301s).
local function now_s()
    return UIManager:getElapsedTimeSinceBoot() / 1e6
end

local function stop_timer()
    if reading.timer then
        UIManager:unschedule(reading.timer)
        reading.timer = nil
    end
end

-- P1 lazy-close (04/12): hẹn đóng engine 5' sau khi đóng sách (thay vì đóng
-- ngay — reopen Piper 77MB block main ~7s). Khai báo TRƯỚC close_backend vì
-- close_backend gọi hủy hẹn (timer mồ côi không tồn tại).
local function cancel_lazy_close()
    if reading.close_timer then
        UIManager:unschedule(reading.close_timer)
        reading.close_timer = nil
    end
end

-- P1b (04/12): GIỮ engine qua suspend (thay vì đóng ngay như P1 — đó là thủ
-- phạm 9-13s lặp lại mỗi lần rời app trên e-ink hay ngủ). Chỉ đóng khi:
-- quit thật / OS kill process (không chống được) / suspend quá N dưới đây.
-- N = 10' (SUSPEND_KEEP_S=600, gấp đôi lazy-close 5'): đủ cho "tắt màn hình
-- nghe tiếp / chuyển app tra cứu vài phút rồi quay lại bấm ▶"; quá 10' coi
-- như phiên nghe đã xong → đóng, giải phóng ~80MB RAM nền (giữ lâu tăng nguy
-- cơ bị LMK/OS kill cả tiến trình — mất nhiều hơn được).
-- Khai báo TRƯỚC close_backend (close_backend hủy cả hẹn này).
local SUSPEND_KEEP_S = 600

-- Hủy hẹn "đóng engine vì suspend quá N" (resume / dùng lại engine / đóng).
local function cancel_suspend_close()
    if reading.suspend_timer then
        UIManager:unschedule(reading.suspend_timer)
        reading.suspend_timer = nil
    end
end

-- Engine còn sống không? (resume sau suspend: fd/device ngủ có thể làm handle
-- native chết — probe rẻ trước khi reuse, fail → mở lại + log resume-recreate).
-- Piper: handle sherpa tts còn không (close() gán nil); system: JNI stateless,
-- object còn là dùng được.
local function backend_alive()
    local be, kind = reading.backend, reading.backend_kind
    if not be then return false end
    local ok, alive = pcall(function()
        if kind == "piper" then return be.tts ~= nil end
        return true
    end)
    return ok and alive == true
end

local function close_backend()
    cancel_lazy_close()  -- backend đã đóng → hẹn đóng vô nghĩa, hủy luôn
    cancel_suspend_close()
    -- Việc #3: mọi đường đóng backend thật đều thả foreground (bao phủ cả
    -- reader-đóng-giữa-chừng, trip, đổi backend — nơi không qua stop_reading).
    pcall(function() TTS_FGS.stop() end)
    reading.suspend_at = nil  -- engine mất → lần ▶ sau không còn là resume-warm
    reading.resumed = false
    if reading.backend then
        local ok, err = pcall(function() reading.backend:close() end)
        if not ok then logger.warn("tts: backend close", tostring(err)) end
    end
    reading.backend = nil
    reading.backend_kind = nil
    reading.backend_lang = nil
end

-- P1 lazy-close (04/12): đóng sách KHÔNG đóng engine ngay (reopen Piper 77MB
-- block main ~7s → lần ▶ đầu sách sau chậm). Giữ engine 5 phút; mở sách mới
-- trong 5' → open_backend tái dùng (khớp backend_lang); hết 5' mới close thật.
-- Timer mồ côi không tồn tại: close_backend() luôn hủy hẹn trước.
local LAZY_CLOSE_S = 300

local function schedule_lazy_close()
    cancel_lazy_close()
    local function lazy_close()
        reading.close_timer = nil
        if reading.sm then return end  -- đang đọc sách mới → giữ engine
        close_backend()
        logger.info("tts: lazy-close backend sau 5' không dùng")
    end
    reading.close_timer = lazy_close
    UIManager:scheduleIn(LAZY_CLOSE_S, lazy_close)
end

--- % tốc độ hiện tại (settings tts_speed, mặc định 100).
local function speed_pct()
    return cfg_get("speed", 100)
end

--- Điều chỉnh ±1 bậc trong SPEED_STEPS (clamp 2 đầu). Trả về % mới.
-- Kèm áp cho backend đang mở (submit kế tiếp áp speed mới — Piper;
-- system áp cho lần speak kế tiếp).
local function speed_step(delta)
    local cur = cfg_get("speed", 100)
    local idx = 1
    for i, v in ipairs(SPEED_STEPS) do
        if v <= cur then idx = i end
    end
    idx = idx + delta
    if idx < 1 then idx = 1 end
    if idx > #SPEED_STEPS then idx = #SPEED_STEPS end
    local pct = SPEED_STEPS[idx]
    cfg_set("speed", pct)
    if reading.backend then
        local ok, err = pcall(reading.backend.set_speed, reading.backend, pct / 100)
        if not ok then logger.warn("tts: set_speed fail", tostring(err)) end
    end
    logger.info("tts: speed → " .. pct .. "%")
    return pct
end

--------------------------------------------------------------------------------
-- TTS hệ thống "im lặng" → tự chuyển Piper (Tab8C 2026-11-14)
--------------------------------------------------------------------------------

-- Google TTS trên máy thiếu dữ liệu giọng (chỉ có voice server, không có Play
-- Store): speak() trả SUCCESS nhưng engine báo lỗi synth (-5), queue rỗng ngay
-- → không có tiếng. Nhận biết KHÔNG dùng timeout mù: câu ≥12 ký tự mà
-- play→done < 0.5s là không thể đọc xong thật; 2 câu liền nhau như vậy → engine
-- chết → chuyển Piper, đọc tiếp đúng vị trí. Chính sách 2026-11-19: áp cho MỌI
-- lựa chọn backend (kể cả "Hệ thống máy") — system hỏng thì tự chuyển.
local SILENT_MIN_S = 0.5
local SILENT_MIN_CHARS = 12
local SILENT_STREAK_MAX = 2

-- Engine "TREO" (Tab8C 2026-11-15 — đo trên máy thật): speak() vẫn trả
-- SUCCESS nhưng KHÔNG phát giây nào. Google TTS trên máy thiếu Play Store →
-- synth lỗi -5 sau ~60s, isSpeaking() vẫn true trong lúc chờ → state machine
-- đợi "done" mãi → "Đang chuẩn bị giọng đọc…" rồi im lặng (rule done tức thì
-- bên dưới KHÔNG bắn: thời lượng play→done là 60-120s chứ không <0.5s).
-- Nên bắt bằng THỜI GIAN ĐANG PHÁT: chunk ≤220 ký tự mà chạy quá ngưỡng
-- dưới đây = engine chết → chuyển Piper ngay, không đợi done.
local STUCK_MIN_S = 25        -- sàn: engine lạnh + synth câu đầu vài giây
local STUCK_FACTOR = 3        -- cho phép chậm gấp 3 thời lượng nominal
local CHARS_PER_S = 17        -- ~205 tpm × ~6 ký tự/từ (CHẬM hơn thật → ngưỡng rộng)
local PLAY_FAIL_S = 10        -- speak() bị từ chối liên tục chừng này → coi như chết

--- Ngưỡng "đang phát quá lâu" cho 1 chunk (giây).
local function stuck_limit(len, speed)
    if type(speed) ~= "number" or speed <= 0 then speed = 1 end
    local nominal = (tonumber(len) or 0) / CHARS_PER_S / speed
    return math.max(STUCK_MIN_S, nominal * STUCK_FACTOR)
end

-- Chỉ trong phiên chạy (KHÔNG ghi settings): đã phát hiện system hỏng → các
-- lần "Đọc" sau mở Piper trước, đỡ chờ ~1s mỗi lần.
local prefer_piper = false

--- Bọc backend system để đo thời gian play→done (không đổi hành vi backend).
local function watch_system_backend(be)
    if be._silent_watch then return be end
    local w = { streak = 0, play_t = nil, play_len = 0, job = nil }
    be._silent_watch = w
    local orig_play = be.play
    function be:play(job, gen, cur)
        local ok = orig_play(self, job, gen, cur)
        if ok == true then
            -- Gap-fix #4: đo khoảng im từ lúc câu TRƯỚC báo done đến lúc kick
            -- câu này (giới hạn ≥0.5s — dưới ngưỡng = pause tự nhiên, hợp lý).
            -- Log ≥0.5s = tick/render trễ hoặc engine chậm → bằng chứng máy.
            if w.done_t then
                local gap = now_s() - w.done_t
                if gap >= 0.3 then   -- ngưỡng hạ từ 0.5 (2026-11-19) — đo mọi boundary
                    logger.info(string.format("tts_android: gap=%.1fs job=%d",
                        gap, job))
                end
                w.done_t = nil
            end
            local txt = self.jobs and self.jobs[job] and self.jobs[job].text
            w.play_t = now_s()
            w.play_len = type(txt) == "string" and #txt or 0
            w.job = job
            w.stuck = false
            w.fail_t = nil
        elseif ok == false then
            -- speak() bị từ chối lặp lại (engine hỏng nhận diện ngay) → cũng
            -- là "không phát được": tính dồn, quá PLAY_FAIL_S liên tục → chết.
            local t = now_s()
            if not w.fail_t then
                w.fail_t = t
            elseif t - w.fail_t > PLAY_FAIL_S and not w.stuck then
                w.stuck = true
                logger.warn(string.format(
                    "tts: system speak() fail liên tục %.1fs → coi như chết",
                    t - w.fail_t))
            end
        end
        return ok
    end
    local orig_status = be.status
    function be:status(job)
        local st = orig_status(self, job)
        if w.job == job and w.play_t then
            local dur = now_s() - w.play_t
            if st == "done" then
                local len = w.play_len
                w.play_t, w.job = nil, nil
                w.done_t = now_s()   -- mốc đo gap → play kế (Gap-fix #4)
                if len >= SILENT_MIN_CHARS and dur < SILENT_MIN_S then
                    w.streak = w.streak + 1
                    logger.info(string.format(
                        "tts: system silent done %.2fs len=%d streak=%d",
                        dur, len, w.streak))
                else
                    w.streak = 0
                end
            elseif st == "running" then
                -- ĐANG phát mà vượt ngưỡng (engine treo, không ra tiếng)
                local lim = stuck_limit(w.play_len, cfg_get("speed", 100) / 100)
                if dur > lim and not w.stuck then
                    w.stuck = true
                    logger.warn(string.format(
                        "tts: system stuck %.1fs > limit %.1fs len=%d (không có tiếng)",
                        dur, lim, w.play_len))
                end
            end
        end
        return st
    end
    return be
end

--- Có nên chuyển Piper? (system + [2 câu "done" tức thì HOẶC engine treo]).
-- Chính sách 2026-11-19 (chủ dự án chốt): TỰ CHUYỂN kể cả khi người dùng
-- chọn "Hệ thống máy" tường minh — miễn là system không phát được. Chỉ dừng
-- khi Piper cũng không mở/phát được (xử lý ở tick).
local function should_fallback(r)
    if not (r and r.sm and r.sm.state == "reading") then return false end
    if r.backend_kind ~= "system" then return false end
    local w = r.backend and r.backend._silent_watch
    if not w then return false end
    if not w.stuck and w.streak < SILENT_STREAK_MAX then return false end
    return true
end

--- Đổi backend ĐANG ĐỌC sang Piper, giữ nguyên trang/câu (r = reading).
-- Trả true nếu chuyển được; false, err nếu Piper cũng không mở được.
local function fallback_to_piper(r)
    if not (r and r.sm and r.backend_kind == "system") then
        return false, "not_system"
    end
    local lang = r.backend_lang or cfg_get("lang", "vi")
    logger.warn("tts: system TTS không phát được — tự chuyển Piper (lang="
        .. tostring(lang) .. " page=" .. tostring(r.sm.page)
        .. " chunk=" .. tostring(r.sm.chunk) .. ")")
    UIManager:show(InfoMessage:new{
        text = _("TTS hệ thống không phát được — đang chuyển sang giọng nhúng…"),
        timeout = 3,
    })
    if r.backend then pcall(function() r.backend:close() end) end
    r.backend = nil
    local be, err = TTS_PIPER.open{
        lang = lang,
        volume = cfg_get("volume", 0.8),
        speed = cfg_get("speed", 100) / 100,
        sid = (lang == "vi") and voice_sid() or nil,
    }
    if not be then
        r.backend_kind = nil
        r.backend_lang = nil
        logger.warn("tts: chuyển Piper thất bại: " .. tostring(err))
        return false, tostring(err)
    end
    prefer_piper = true
    r.backend = be
    r.backend_kind = "piper"
    r.backend_lang = lang
    r.sm.backend = be
    r.sm:_invalidate()   -- resubmit trang/câu hiện tại trên Piper (giữ vị trí)
    logger.info("tts: fallback → piper lang=" .. tostring(lang)
        .. " page=" .. tostring(r.sm.page) .. " chunk=" .. tostring(r.sm.chunk))
    return true
end

--------------------------------------------------------------------------------
-- Backend selection
--------------------------------------------------------------------------------

-- lang_override: ép giọng CHO LẦN ĐỌC NÀY (vd đọc kết quả AI bằng giọng en),
-- KHÔNG ghi đè setting tts_lang của sách.
local function open_backend(lang_override)
    cancel_lazy_close()  -- P1: mở/reuse engine → hủy hẹn đóng (tái dùng trong 5')
    cancel_suspend_close()  -- P1b: đang dùng lại → không tự đóng vì suspend quá N
    local t0 = now_s()   -- P1b: đo float (os.time() cũ chỉ chính xác từng giây)
    local lang = lang_override or cfg_get("lang", "vi")
    local vol = cfg_get("volume", 0.8)
    local spd = cfg_get("speed", 100) / 100
    local want = cfg_get("backend", "auto")
    local probe_resumed = false  -- P1b: probe fail ngay trước đó, giữ qua close

    if reading.backend and reading.backend_lang == lang
        and not (prefer_piper and reading.backend_kind == "system") then
        -- P1b: probe trước khi reuse — engine có thể chết trong lúc suspend
        -- (fd/device ngủ). Fail → mở lại (cold-recreate), log rõ để đo sau.
        if not backend_alive() then
            -- giữ lại cờ resumed QUA close_backend (nó xóa flag) để log
            -- create bên dưới ghi đúng reason=resume-recreate.
            probe_resumed = reading.resumed
            logger.warn("tts: backend reuse probe fail → mở lại"
                .. (probe_resumed and " (resume-recreate)" or ""))
            close_backend()
        else
            -- pcall: backend có thể đã close/dead (audit N8) — không giết tick.
            pcall(function() reading.backend:set_volume(vol) end)
            pcall(function() reading.backend:set_speed(spd) end)
            local path = "lazy-reuse"
            if reading.resumed then
                path = "resume-warm"  -- P1b: reuse engine giữ qua suspend ≈ 0s
                reading.resumed = false
            end
            logger.info(string.format(
                "tts: backend reuse path=%s in %.2fs kind=%s lang=%s",
                path, now_s() - t0, tostring(reading.backend_kind), lang))
            return reading.backend
        end
    end
    local was_resumed = reading.resumed or probe_resumed
    close_backend()

    local function try_system()
        -- TTS_ANDROID.open đã từ chối ngôn ngữ thiếu data/không hỗ trợ với
        -- mã lỗi cụ thể (lang_missing_data / lang_unsupported) — không nhận
        -- backend "mở được nhưng không có giọng".
        local be, err = TTS_ANDROID.open{ lang = lang, volume = vol, speed = spd }
        if not be then return nil, err end
        return be, "system"
    end

    local function try_piper()
        local be, err = TTS_PIPER.open{ lang = lang, volume = vol, speed = spd,
            sid = (lang == "vi") and voice_sid() or nil }
        if not be then return nil, err end
        return be, "piper"
    end

    local be, kind, err
    if want == "system" then
        if prefer_piper then
            -- Phiên này system đã chết → chính sách 2026-11-19: vẫn ưu tiên
            -- Piper (người dùng chọn lại backend sẽ reset prefer_piper).
            be, kind = try_piper()
            if not be then
                logger.info("tts: piper unavailable (" .. tostring(kind)
                    .. ") → thử system")
                be, kind = try_system()
            end
            err = kind
        else
            be, kind = try_system()
            err = kind
        end
    elseif want == "piper" then
        be, kind = try_piper()
        err = kind
    elseif prefer_piper then
        -- Phiên này đã phát hiện TTS hệ thống không phát được → ưu tiên Piper
        -- (mặc định người dùng vẫn là "Tự động": hệ thống trước, thiếu → nhúng).
        be, kind = try_piper()
        if not be then
            logger.info("tts: piper unavailable (" .. tostring(kind) .. ") → thử system")
            be, kind = try_system()
            err = kind
        end
    else -- auto: hệ thống trước, thiếu → nhúng
        be, kind = try_system()
        if not be then
            logger.info("tts: system backend unavailable (" .. tostring(kind) .. ") → piper")
            be, kind = try_piper()
            err = kind
        end
    end

    if not be then
        return nil, tostring(err or "unknown")
    end
    if kind == "system" then watch_system_backend(be) end
    reading.backend = be
    reading.backend_kind = kind
    reading.backend_lang = lang
    -- P1b: 3 đường mở engine (đo sau kết luận được ngay):
    --   cold         = tạo mới trong process này (bootstrap / lazy hết hạn /
    --                  suspend quá N / đổi backend-ngôn ngữ). PID đổi + cold
    --                  = OS kill process (Boox) — ngoài tầm giữ engine.
    --   lazy-reuse   = tái dùng engine còn mở (0s, không qua suspend).
    --   resume-warm  = tái dùng engine GIỮ QUA suspend (≈0s, đường mới P1b).
    -- Tạo mới ngay sau resume (probe fail) → cold + reason=resume-recreate.
    local path = "cold"
    if was_resumed then path = "cold reason=resume-recreate" end
    reading.engine_opened = true
    logger.info(string.format(
        "tts: backend create path=%s in %.2fs kind=%s lang=%s",
        path, now_s() - t0, kind, lang))
    return be
end

--------------------------------------------------------------------------------
-- Text source
--------------------------------------------------------------------------------

-- extra.text: nội dung đọc cho trước (mode "text" = đọc kết quả AI).
-- mode "text" KHÔNG cần document, KHÔNG sync trang (F18).
local function make_source(ui, mode, start_page, text)
    if mode == "text" then
        if type(text) ~= "string" or text == "" then
            return nil, "empty_text"
        end
        local chunks = TTS_TEXT.chunk(text, CHUNK_CHARS)
        if #chunks == 0 then return nil, "empty_text" end
        return {
            text_of = function(page, chunk) return chunks[chunk] end,
            has_next = function() return false end,
            start_page = 1,
            desc = #chunks .. " đoạn",
        }
    end

    local doc = ui.document
    if not doc then return nil, "no_document" end

    if mode == "selected" then
        local text = TTS_TEXT.selected_text(ui)
        if not text then return nil, "no_selection" end
        local chunks = TTS_TEXT.chunk(text, CHUNK_CHARS)
        if #chunks == 0 then return nil, "empty_selection" end
        return {
            text_of = function(page, chunk) return chunks[chunk] end,
            has_next = function() return false end,
            start_page = 1,
            desc = #chunks .. " đoạn",
        }
    end

    -- mode page: cache chunk per page
    local pages = {}
    local function load_page(p)
        if pages[p] then return pages[p] end
        local text, err = TTS_TEXT.page_text(doc, p)
        if not text then
            logger.warn("tts: page_text fail p=" .. p .. " " .. tostring(err))
            pages[p] = {}
            return {}
        end
        local chunks = TTS_TEXT.chunk(text, CHUNK_CHARS)
        pages[p] = chunks
        return chunks
    end
    local page_count = nil
    local ok_pc, pc = pcall(function() return doc:getPageCount() end)
    if ok_pc then page_count = pc end

    return {
        text_of = function(page, chunk)
            local c = load_page(page)
            return c[chunk]
        end,
        has_next = function(page)
            if page_count and page < page_count then return true end
            -- không biết total → thử load thử trang kế
            if not page_count then
                local t = TTS_TEXT.page_text(doc, page + 1)
                return t ~= nil
            end
            return false
        end,
        start_page = start_page,
        desc = "trang " .. tostring(start_page),
    }
end

--------------------------------------------------------------------------------
-- Tick loop
--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- Đồng bộ trang — tách riêng để verify test được với clock giả (Phase 1c)
--------------------------------------------------------------------------------
-- r: state {sm=, auto_goto=, pending_goto=, mode=} — sửa tại chỗ.
-- doc_page: trang màn hình đang hiển thị (nil → bỏ qua).
-- now: GIÂY (now_s()).
-- goto_page(page): bắn GotoPage — trong tick là pcall handleEvent; test ghi nhận.
--
-- Quy tắc:
--  1. doc == sm.page → đã theo kịp: hủy pending + auto.
--  2. doc == auto.page → sync OK: đóng auto.
--  3. doc < auto.page (màn hình ĐUỢI sau đích) && trong cửa sổ 10s →
--     GRACE: bỏ qua mọi lệch + retry GotoPage mỗi 1.5s. KHÔNG user_goto.
--  4. hết cửa sổ mà doc == auto.from (màn hình kẹt trang cũ) → tiếp tục đọc
--     trang mới, KHÔNG đồng bộ màn hình, warn 1 lần, giữ auto.
--  5. còn lại (user jump thật) → chỉ user_goto khi doc ổn định ≥2s.
local function sync_page(r, doc_page, now, goto_page)
    -- đoạn chọn / text kết quả AI không gắn trang (F18)
    if r.mode == "selected" or r.mode == "text" then return end
    local sm = r.sm
    -- doc_page nil = chưa đọc được trang (render/scan) → KHÔNG coi là "cùng
    -- trang" rồi xoá auto/pending (audit: có thể đọc lại trang cũ).
    if not doc_page then return end
    if doc_page == sm.page then
        r.pending_goto = nil
        r.auto_goto = nil
        return
    end

    local auto = r.auto_goto
    local elapsed = auto and (now - auto.t) or -1
    -- log chi tiết MỌI lần lệch — chẩn đoán lỗi "đọc lại đầu trang"
    logger.info("tts: page poll mismatch doc=" .. tostring(doc_page)
        .. " sm=" .. tostring(sm.page)
        .. " chunk=" .. tostring(sm.chunk)
        .. " auto=" .. tostring(auto and auto.page or "-")
        .. string.format(" elapsed=%.1f", elapsed)
        .. " mode=" .. tostring(r.mode))

    if auto and doc_page == auto.page then
        r.auto_goto = nil
        r.pending_goto = nil
        return
    end

    local behind = auto and doc_page < auto.page
    if auto and behind and now < auto.deadline then
        -- (3) grace — màn hình còn ở trang cũ (render e-ink chậm / lùi nhiều trang)
        r.pending_goto = nil
        local lr = auto.last_retry or auto.t
        if now - lr >= GOTO_RETRY_S then
            auto.last_retry = now
            auto.retries = (auto.retries or 0) + 1
            logger.info("tts: goto retry #" .. auto.retries
                .. " page=" .. tostring(auto.page))
            goto_page(auto.page)
        end
        return
    end

    if auto and behind and doc_page == auto.from then
        -- (4) hết cửa sổ mà màn hình vẫn trang cũ → CHỐT (b): KHÔNG BAO GIỜ
        -- user_goto(trang cũ) (đó chính là "đọc lại đầu trang"); warn 1 lần
        if not auto.warned then
            auto.warned = true
            logger.warn("tts: goto timeout page=" .. tostring(auto.page)
                .. " doc=" .. tostring(doc_page)
                .. " — tiếp tục đọc, bỏ đồng bộ màn hình")
        end
        r.pending_goto = nil
        return
    end

    -- (5) user jump thật — xác nhận sau JUMP_STABLE_S ổn định
    local pend = r.pending_goto
    if pend and pend.page == doc_page and (now - pend.t) >= JUMP_STABLE_S then
        logger.info("tts: user page jump " .. sm.page .. "→" .. doc_page
            .. " (stable " .. string.format("%.1f", now - pend.t) .. "s)")
        sm:user_goto(doc_page)
        r.auto_goto = nil
        r.pending_goto = nil
    elseif not (pend and pend.page == doc_page) then
        r.pending_goto = { page = doc_page, t = now }
    end
end

local function schedule_tick()
    stop_timer()
    local function tick_body()
        local r = reading
        if not r.sm or r.sm.state ~= "reading" then return end
        local ui = r.ui
        if not ui or not ui.document then
            -- reader đóng giữa chừng → dừng sạch
            pcall(function() r.sm:stop() end)
            stop_timer()
            close_backend()
            return
        end

        -- đồng bộ trang (Phase 1c: giây thật + không reset trang cũ)
        local doc_page
        local ok_p, p = pcall(function()
            if ui.paging and ui.paging.current_page then return ui.paging.current_page end
            return ui.document:getCurrentPage()
        end)
        if ok_p then doc_page = p end

        sync_page(r, doc_page, now_s(), function(pg)
            pcall(function()
                r.ui:handleEvent(Event:new("GotoPage", pg))
            end)
        end)

        local prev_page = r.sm.page
        local ev = r.sm:tick()

        -- P1b: mốc synth chunk đầu RIÊNG (tách khỏi engine create đã log ở
        -- open_backend). sm.playing set khi kick phát thành công lần đầu.
        if r.synth_t0 and r.sm and r.sm.playing then
            logger.info(string.format("tts: first-kick after %.2fs (synth chunk đầu)",
                now_s() - r.synth_t0))
            r.synth_t0 = nil
        end

        -- A — system "chuẩn bị" rồi im / engine treo / speak fail / SM trip
        -- (lỗi liên tiếp — audit H1/H2). Chính sách 2026-11-19: TỰ CHUYỂN
        -- Piper kể cả khi người dùng chọn "Hệ thống máy", đọc tiếp đúng vị trí.
        -- Piper cũng hỏng → dừng sạch + báo rõ.
        local tripped = (ev == "trip") or (r.sm.tripped == true)
        if tripped or should_fallback(r) then
            local w = r.backend and r.backend._silent_watch
            if w then w.streak = 0; w.stuck = false end
            if r.backend_kind == "system" then
                local ok_fb = fallback_to_piper(r)
                if ok_fb then
                    if r.sm.reset_fail then r.sm:reset_fail() end
                    if ev == "trip" then ev = nil end   -- giữ event page+ nếu có
                else
                    pcall(function() r.sm:stop() end)
                    stop_timer()
                    close_backend()
                    UIManager:show(InfoMessage:new{
                        text = _("TTS hệ thống không phát được và giọng nhúng (Piper) "
                            .. "cũng không mở được. Kiểm tra giọng trong Cài đặt Android "
                            .. "hoặc model Piper."),
                        timeout = 6,
                    })
                    return
                end
            else
                -- Piper cũng lỗi liên tiếp → dừng + báo (không còn backend dự phòng)
                logger.warn("tts: piper lỗi liên tiếp — dừng đọc")
                pcall(function() r.sm:stop() end)
                stop_timer()
                close_backend()
                UIManager:show(InfoMessage:new{
                    text = _("Không phát được giọng đọc nhúng (Piper). "
                        .. "Kiểm tra model TTS trong thư mục koreader/data/tts."),
                    timeout = 6,
                })
                return
            end
        end

        if ev == "end" then
            stop_timer()
            -- Việc #3: đọc xong → thả foreground (không đọc nữa).
            pcall(function() TTS_FGS.stop() end)
            -- ANTI-ANR (V3.11): giữ backend sau khi đọc xong — reopen model
            -- 77MB = block ~6s. Đóng backend do tick tự lo khi reader đóng.
            logger.info("tts: reading end — giữ backend, báo Đọc xong")
            -- Dùng UIManager đã require ở đầu file. (BUG CŨ từ V3.1: trước đây
            -- là require module "ui/manager" — tên SAI, module KHÔNG tồn tại →
            -- "module not found" ngay khi ĐỌC HẾT, chạy trong scheduleIn không
            -- pcall → crash. Mode "text" (đọc kết quả AI) luôn về "end" → luôn crash.)
            UIManager:show(InfoMessage:new{ text = _("Đọc xong."), timeout = 2 })
        elseif ev and ev:match("^page%+") then
            local np = tonumber(ev:match("^page%+(%d+)"))
            if np and r.ui and r.ui.document then
                local t0 = now_s()
                r.auto_goto = { page = np, from = prev_page, t = t0,
                                deadline = t0 + AUTO_WINDOW_S,
                                retries = 0, warned = false }
                logger.info("tts: page+ " .. tostring(prev_page) .. "→" .. np
                    .. " (goto sync)")
                pcall(function()
                    r.ui:handleEvent(Event:new("GotoPage", np))
                end)
            end
        end
        if r.sm and r.sm.state == "reading" then
            schedule_tick()
        end
    end

    -- UIManager chạy callback scheduleIn KHÔNG bọc pcall → một lỗi bất ngờ trong
    -- tick sẽ giết app (đúng kiểu bug require ui/manager cũ). Bọc xpcall để
    -- log traceback thật (file:dòng) + dừng TTS sạch thay vì crash.
    local function tick()
        reading.timer = nil
        local ok, err = xpcall(tick_body, function(e)
            return tostring(e) .. "\n" .. debug.traceback("", 2)
        end)
        if ok then return end
        logger.warn("tts: tick exception — dừng đọc: " .. tostring(err))
        pcall(function() if reading.sm then reading.sm:stop() end end)
        pcall(close_backend)
        stop_timer()
        pcall(function()
            UIManager:show(InfoMessage:new{ text = _("Đọc lỗi — đã dừng."), timeout = 3 })
        end)
    end

    reading.timer = tick
    -- Tick 0.1s (hạ từ 0.3 — gap-fix 2026-11-19): trễ detect "done" của player
    -- là thành phần LỚN còn lại của delay giữa câu (0–0.3s → 0–0.1s). CPU thêm
    -- không đáng kể (10 poll JNI/s × ~0.1ms). Chỉ chạy khi state=="reading".
    UIManager:scheduleIn(0.1, tick)
end

--------------------------------------------------------------------------------
-- Điều khiển đọc
--------------------------------------------------------------------------------

local function stop_reading(silent)
    if reading.sm then
        logger.info("tts: stop page=" .. tostring(reading.sm.page)
            .. " chunk=" .. tostring(reading.sm.chunk)
            .. " state=" .. reading.sm.state)
        pcall(function() reading.sm:stop() end)
    end
    reading.sm = nil
    reading.ui = nil
    reading.mode = nil
    reading.auto_goto = nil
    reading.pending_goto = nil
    reading.synth_t0 = nil  -- P1b: hết phiên đọc → không đo first-kick nữa
    stop_timer()
    -- Việc #3: dừng đọc → thả foreground (giữ lock khi suspend-đọc-nền do
    -- onSuspend mới quyết, không phải ở đây).
    pcall(function() TTS_FGS.stop() end)
    -- ANTI-ANR (V3.11): KHÔNG close backend ở đây — model piper 77MB reopen
    -- = block main ~6s → tap trong lúc chờ = ANR (đo được 2026-11-17).
    -- Backend giữ sống → lần Đọc sau reuse (open_backend check backend_lang).
    -- Đóng ở: hết hẹn lazy-close 5' sau đóng sách, suspend quá 10' (P1b),
    -- đổi ngôn ngữ/backend (menu), lỗi, reader đóng giữa chừng (tick),
    -- thoát app. Suspend thường (P1b) và đóng sách (P1) GIỮ engine.
    if not silent then
        UIManager:show(InfoMessage:new{ text = _("Đã dừng đọc."), timeout = 1.5 })
    end
end

-- Mã lỗi backend → thông báo tiếng Việt cụ thể (nhất là TTS hệ thống:
-- engine thiếu dữ liệu giọng / không hỗ trợ / init fail). Không tự cài
-- voice hay đổi engine — chỉ hướng dẫn người dùng chọn đúng.
local function backend_error_text(err)
    local s = tostring(err or "")
    if s:find("lang_missing_data", 1, true) then
        return _("TTS hệ thống không có dữ liệu giọng cho ngôn ngữ này. "
            .. "Hãy cài giọng trong Cài đặt Android (Text-to-speech), "
            .. "hoặc chọn Piper.")
    elseif s:find("lang_unsupported", 1, true) then
        return _("TTS hệ thống không hỗ trợ ngôn ngữ này. Chọn Piper "
            .. "hoặc đổi giọng trong Cài đặt Android.")
    elseif s:find("init_failed", 1, true) then
        return _("TTS hệ thống không khởi động được (engine lỗi hoặc chưa cài). "
            .. "Kiểm tra Text-to-speech trong Cài đặt Android, hoặc chọn Piper.")
    end
    return nil
end

-- extra (tùy chọn): { text=, lang=} — mode "text" đọc nội dung cho trước,
-- lang ép giọng 1 lần (open_backend override).
local function start_reading(ui, mode, extra)
    stop_reading(true)
    extra = extra or {}

    local start_page = 1
    if mode == "page" then
        local ok_p, p = pcall(function()
            if ui.paging and ui.paging.current_page then return ui.paging.current_page end
            return ui.document:getCurrentPage()
        end)
        if ok_p and p then start_page = p end
    end

    local src, err = make_source(ui, mode, start_page, extra.text)
    if not src then
        UIManager:show(InfoMessage:new{
            text = T(_("Không lấy được văn bản: %1"), tostring(err)), timeout = 3 })
        return false
    end

    -- Prefetch NGAY trang/đoạn đầu: nếu rỗng → báo lỗi rõ + KHÔNG start SM
    -- (bug cũ: SM start với text nil → treo im lặng "không phản hồi")
    local first_text = src.text_of(src.start_page, 1)
    if not first_text then
        logger.warn("tts: first page empty p=" .. tostring(src.start_page))
        UIManager:show(InfoMessage:new{
            text = _("Trang này không có văn bản để đọc (bản scan ảnh?)."),
            timeout = 5 })
        return false
    end

    local be, berr = open_backend(extra.lang)
    if not be then
        local hint = backend_error_text(berr)
        UIManager:show(InfoMessage:new{
            text = hint or T(_("Không mở được TTS: %1"), tostring(berr)),
            timeout = hint and 8 or 4,
        })
        return false
    end
    -- P1b: mốc đo synth chunk đầu RIÊNG (engine create đã log trong
    -- open_backend: create/reuse + path + in Xs). first-kick log ở tick.

    local sm = TTS_SM.new{
        backend = be,
        text_of = src.text_of,
        has_next = src.has_next,
        prefetch = 5,   -- 5 câu: biên hấp thụ RTF≈1 trên máy yếu (A5 đo
                        -- synth chậm bằng thời lượng phát — Phase 2.6)
    }
    sm.page = src.start_page
    sm.chunk = 1
    sm:start()

    reading.sm = sm
    reading.ui = ui
    reading.mode = mode
    reading.auto_goto = nil
    reading.synth_t0 = now_s()  -- P1b: mốc đo synth chunk đầu (first-kick ở tick)
    schedule_tick()
    -- Việc #3: bắt đầu đọc → giữ foreground (đọc nền khi tắt màn hình).
    -- pcall: JNI/APK cũ fail vẫn đọc foreground như cũ.
    pcall(function() TTS_FGS.start() end)
    logger.info("tts: reading start mode=" .. mode .. " page=" .. sm.page
        .. " backend=" .. tostring(reading.backend_kind))
    return true
end

local function pause_reading()
    if reading.sm and reading.sm.state == "reading" then
        logger.info("tts: pause page=" .. tostring(reading.sm.page)
            .. " chunk=" .. tostring(reading.sm.chunk))
        reading.sm:pause()
        stop_timer()
        -- không InfoMessage: panel tự reopen thể hiện trạng thái
    end
end

local function resume_reading()
    if reading.sm and reading.sm.state == "paused" then
        logger.info("tts: resume page=" .. tostring(reading.sm.page)
            .. " chunk=" .. tostring(reading.sm.chunk))
        reading.sm:resume()
        schedule_tick()
    end
end

--------------------------------------------------------------------------------
-- UI
--------------------------------------------------------------------------------

local TtsPlugin = WidgetContainer:extend{ name = "tts" }

local function status_text(ui)
    local lang = cfg_get("lang", "vi")
    local vol = math.floor(cfg_get("volume", 0.8) * 100 + 0.5)
    local st = "?"
    if reading.sm then st = reading.sm.state end
    -- concat thay template: ffi/util template không escape "%%" → từng hiện "80%%"
    local backend = (reading.backend_kind and BACKEND_LABELS[reading.backend_kind])
        or BACKEND_LABELS[cfg_get("backend", "auto")]
    return "Trạng thái: " .. st
        .. " · Ngôn ngữ: " .. (LANG_LABELS[lang] or lang)
        .. " · Âm lượng: " .. vol .. "%"
        .. " · Backend: " .. backend
end

--- Đọc một đoạn text cho trước (kết quả AI) — API công khai để my_ai gọi
--- qua self.ui.tts (F3). KHÔNG showPanel(): giữ cửa sổ kết quả AI mở.
-- opts = { lang = "vi"|"en"|"zh" } — nil → ngôn ngữ setting của sách.
-- @treturn boolean ok
-- @treturn string|nil "empty_text" | "no_ui"
function TtsPlugin:readText(text, opts)
    if type(text) ~= "string" or text == "" then
        return false, "empty_text"
    end
    local ui = self.ui
    if not ui then
        return false, "no_ui"
    end
    opts = opts or {}
    local was_reading = reading.sm ~= nil

    -- Hiện InfoMessage NGAY rồi chạy deferred 0.1s (mở Piper ~1-3s —
    -- cùng pattern _startWithFeedback để không treo UI).
    local wait = InfoMessage:new{
        text = _("Đang chuẩn bị giọng đọc…"),
        timeout = 15,
    }
    UIManager:show(wait)
    UIManager:forceRePaint()
    UIManager:scheduleIn(0.1, function()
        local ok, err = pcall(start_reading, ui, "text",
            { text = text, lang = opts.lang })
        if wait then pcall(function() UIManager:close(wait) end) end
        if not ok then
            logger.warn("tts: readText exception", tostring(err))
            UIManager:show(InfoMessage:new{
                text = T("Lỗi TTS: %1", tostring(err)), timeout = 5 })
            return
        end
        if not reading.sm then
            -- start_reading đã hiện InfoMessage lỗi → giữ nguyên
            return
        end
        if was_reading then
            -- Đang đọc trang sách → dừng rồi đọc kết quả AI (hành vi đúng),
            -- báo nhẹ cho người dùng biết đã chuyển.
            UIManager:show(InfoMessage:new{
                text = _("Đã chuyển sang đọc kết quả AI."), timeout = 2 })
        end
    end)
    return true
end

--- Dừng đọc. silent=true → không hiện InfoMessage.
function TtsPlugin:stopReading(silent)
    stop_reading(silent == true)
    return true
end

--- Đang đọc không? (UI dùng để đổi nhãn nút ▶ Đọc ↔ ■ Dừng)
function TtsPlugin:isReading()
    return reading.sm ~= nil and reading.sm.state == "reading"
end

--- Làm ấm engine cho một ngôn ngữ (FIX-03tune 19/12): mở/thay backend như
--- readText nhưng KHÔNG phát tiếng — hút chi phí cold-open Piper (~1-6s)
--- về lúc cửa sổ Học mở, để lần chạm cụm đầu tiên là lazy-reuse gần như tức thì.
--- Gọi lặp với ngôn ngữ đang mở = reuse (gần 0s). Thất bại → false, không ném.
-- @treturn boolean ok (true nếu engine sẵn sàng cho lang)
function TtsPlugin:warmup(lang)
    if type(lang) ~= "string" or lang == "" then return false end
    local ok, be = pcall(open_backend, lang)
    if ok and be then return true end
    logger.warn("tts: warmup fail lang=" .. tostring(lang)
        .. " err=" .. tostring(be))
    return false
end

--- Bấm "▶ Đọc": hiện InfoMessage chờ NGAY (render trước lần block mở backend
--- ~1-3s với Piper), chạy start deferred0.1s, rồi reopen panel với nút ⏸/■.
--- Start fail → InfoMessage lỗi bên trong start_reading tự hiện, KHÔNG reopen.
-- panel: ButtonDialog đang mở (F17: UIManager:close(...) không truyền widget
-- thật là NO-OP → phải truyền widget thật).
function TtsPlugin:_startWithFeedback(ui, mode, panel)
    if panel then UIManager:close(panel) end
    local wait = InfoMessage:new{
        text = _("Đang chuẩn bị giọng đọc…"),
        timeout = 15,
    }
    UIManager:show(wait)
    UIManager:forceRePaint()  -- P1: hiện "Đang chuẩn bị…" NGAY trước block mở backend
    UIManager:scheduleIn(0.1, function()
        local ok, err = pcall(start_reading, ui, mode)
        if wait then pcall(function() UIManager:close(wait) end) end
        if not ok then
            logger.warn("tts: start exception", tostring(err))
            UIManager:show(InfoMessage:new{
                text = T("Lỗi TTS: %1", tostring(err)), timeout = 5 })
            return
        end
        if reading.sm then
            pcall(function() self:showPanel() end)
        end
        -- reading.sm == nil → start_reading đã hiện InfoMessage lỗi → giữ nguyên
    end)
end

function TtsPlugin:showPanel()
    logger.info("tts: showPanel enter")
    local ui = self.ui
    if not ui or not ui.document then
        logger.info("tts: showPanel guard — no document")
        UIManager:show(InfoMessage:new{
            text = _("Mở một cuốn sách để dùng TTS."), timeout = 3 })
        return
    end

    local has_sel = TTS_TEXT.selected_text(ui) ~= nil
    local state = reading.sm and reading.sm.state or "stopped"

    -- F17: khai báo TRƯỚC để mọi callback closure thấy và close ĐÚNG widget
    -- (UIManager:close(...) không có widget là NO-OP).
    local dialog

    local buttons = {
        {
            text = _("▶ Đọc trang hiện tại"),
            callback = function()
                self:_startWithFeedback(ui, "page", dialog)
            end,
        },
    }
    if has_sel then
        buttons[#buttons + 1] = {
            text = _("▶ Đọc đoạn đã chọn"),
            callback = function()
                self:_startWithFeedback(ui, "selected", dialog)
            end,
        }
    end
    if state == "reading" then
        buttons[#buttons + 1] = {
            text = _("⏸ Tạm dừng"),
            callback = function()
                UIManager:close(dialog)
                pause_reading()
                pcall(function() self:showPanel() end)
            end,
        }
    elseif state == "paused" then
        buttons[#buttons + 1] = {
            text = _("▶ Tiếp tục đọc"),
            callback = function()
                UIManager:close(dialog)
                resume_reading()
                pcall(function() self:showPanel() end)
            end,
        }
    end
    if state ~= "stopped" then
        buttons[#buttons + 1] = {
            text = _("■ Dừng"),
            callback = function()
                UIManager:close(dialog)
                stop_reading(true)
                pcall(function() self:showPanel() end)
            end,
        }
    end

    -- Dựng rows của ButtonDialog: row "Giọng" CHỈ chèn khi lang=vi (tránh row rỗng).
    local rows = { buttons, {
        {
            text = _("Ngôn ngữ: ") .. (LANG_LABELS[cfg_get("lang", "vi")]),
            callback = function() UIManager:close(dialog); self:showLangMenu() end,
        },
        {
            text = _("Âm lượng: ") .. math.floor(cfg_get("volume", 0.8) * 100) .. "%",
            callback = function() UIManager:close(dialog); self:showVolumeMenu() end,
        },
    } }
    if cfg_get("lang", "vi") == "vi" then
        local sid = voice_sid()
        local label = VI_VOICE_LABELS[sid] or VI_VOICE_LABELS[2]
        rows[#rows + 1] = { {
            text = _("Giọng: ") .. label,
            callback = function()
                UIManager:close(dialog); self:showVoiceMenu()
            end,
        } }
    end
    rows[#rows + 1] = {
        -- Tốc độ (Phase 2): ±1 bậc ngay trên panel; bấm ô % → preset nhảy nhanh
        {
            text = _("Tốc độ: ") .. speed_pct() .. "%",
            callback = function() UIManager:close(dialog); self:showSpeedMenu() end,
        },
        {
            text = _("−"),
            callback = function()
                UIManager:close(dialog)
                speed_step(-1)
                pcall(function() self:showPanel() end)
            end,
        },
        {
            text = _("+"),
            callback = function()
                UIManager:close(dialog)
                speed_step(1)
                pcall(function() self:showPanel() end)
            end,
        },
    }
    rows[#rows + 1] = {
        {
            text = _("Backend: ") .. BACKEND_LABELS[cfg_get("backend", "auto")],
            callback = function() UIManager:close(dialog); self:showBackendMenu() end,
        },
        {
            text = _("Đóng"),
            callback = function() UIManager:close(dialog) end,
        },
    }

    dialog = ButtonDialog:new{
        title = status_text(ui),
        buttons = rows,
    }
    UIManager:show(dialog)
end

function TtsPlugin:showLangMenu()
    local dialog -- F17: khai báo trước để callback close đúng widget
    local buttons = {}
    for _, lang in ipairs({ "vi", "en", "zh" }) do
        buttons[#buttons + 1] = {
            text = (cfg_get("lang", "vi") == lang and "✓ " or "") .. LANG_LABELS[lang],
            callback = function()
                UIManager:close(dialog)
                cfg_set("lang", lang)
                if reading.sm then stop_reading(true) end
                close_backend()  -- mở lại backend với ngôn ngữ mới khi đọc
                self:showPanel()
            end,
        }
    end
    dialog = ButtonDialog:new{
        title = _("Ngôn ngữ đọc"),
        buttons = { buttons },
    }
    UIManager:show(dialog)
end

--- Chọn giọng đọc cho Tiếng Việt — 3 giọng giữ lại (duyệt 2026-11-17):
--- Minh Anh (sid 1) · Quang Huy (sid 2, mặc định) · Thu Hà (sid 3).
--- ANTI-ANR (V3.11): nếu Piper đã mở → CHỈ cập nhật backend.sid (sid per-job
--- qua submit_ex) — KHÔNG close/reopen model (reopen block main ~6s → ANR 5s).
--- Backend chưa mở / không phải Piper đa giọng → chỉ lưu setting (dùng khi mở).
function TtsPlugin:showVoiceMenu()
    local dialog -- F17: khai báo trước để callback close đúng widget
    local buttons = {}
    local cur = voice_sid()
    for _, sid in ipairs(VI_VOICE_SIDS) do
        buttons[#buttons + 1] = {
            text = (cur == sid and "✓ " or "") .. (VI_VOICE_LABELS[sid] or ("#" .. sid)),
            callback = function()
                UIManager:close(dialog)
                cfg_set("voice", sid)
                cancel_lazy_close()  -- P1: vừa đổi giọng → giữ engine, hủy hẹn đóng
                local be = reading.backend
                if be and be.speakers then
                    -- Piper đa giọng đang mở: đổi sid LIVE (câu kế tiếp dùng giọng mới)
                    be.sid = sid
                    logger.info("tts: voice → sid=" .. sid .. " (live, không reload)")
                else
                    -- Chưa mở backend / model đơn giọng: áp dụng khi mở lần sau
                    logger.info("tts: voice → sid=" .. sid .. " (setting, áp khi mở backend)")
                end
                self:showPanel()
            end,
        }
    end
    dialog = ButtonDialog:new{
        title = _("Giọng đọc Tiếng Việt (model Piper nhúng)"),
        buttons = { buttons },
    }
    UIManager:show(dialog)
end

function TtsPlugin:showVolumeMenu()
    local dialog -- F17
    local buttons = {}
    local vol = cfg_get("volume", 0.8)
    for _, pct in ipairs({ 20, 40, 60, 80, 100 }) do
        local v = pct / 100
        buttons[#buttons + 1] = {
            text = (math.abs(vol - v) < 0.01 and "✓ " or "") .. pct .. "%",
            callback = function()
                UIManager:close(dialog)
                cfg_set("volume", v)
                if reading.backend then reading.backend:set_volume(v) end
                self:showPanel()
            end,
        }
    end
    dialog = ButtonDialog:new{
        title = _("Âm lượng TTS (độc lập âm thanh nền)"),
        buttons = { buttons },
    }
    UIManager:show(dialog)
end

function TtsPlugin:showSpeedMenu()
    local dialog -- F17
    local buttons = {}
    local cur = speed_pct()
    for _, pct in ipairs(SPEED_PRESETS) do
        buttons[#buttons + 1] = {
            text = (cur == pct and "✓ " or "") .. pct .. "%",
            callback = function()
                UIManager:close(dialog)
                cfg_set("speed", pct)
                if reading.backend then
                    local ok, err = pcall(reading.backend.set_speed,
                        reading.backend, pct / 100)
                    if not ok then logger.warn("tts: set_speed fail", tostring(err)) end
                end
                logger.info("tts: speed preset → " .. pct .. "%")
                self:showPanel()
            end,
        }
    end
    dialog = ButtonDialog:new{
        title = _("Tốc độ đọc (100% ≈ 205 tpm)"),
        buttons = { buttons },
    }
    UIManager:show(dialog)
end

function TtsPlugin:showBackendMenu()
    local dialog -- F17
    local buttons = {}
    for _, kind in ipairs({ "auto", "system", "piper" }) do
        buttons[#buttons + 1] = {
            text = (cfg_get("backend", "auto") == kind and "✓ " or "") .. BACKEND_LABELS[kind],
            callback = function()
                UIManager:close(dialog)
                -- Người dùng chủ động chọn backend → thử lại từ đầu (bỏ ưu
                -- tiên Piper của phiên trước — chính sách 2026-11-19).
                prefer_piper = false
                cfg_set("backend", kind)
                if reading.sm then stop_reading(true) end
                close_backend()
                self:showPanel()
            end,
        }
    end
    dialog = ButtonDialog:new{
        title = _("Backend TTS"),
        buttons = { buttons, { {
            text = _("Tự động: hệ thống máy nếu có voice, không có → nhúng Piper"),
            callback = function() UIManager:close(dialog) end,
        } } },
    }
    UIManager:show(dialog)
end

--------------------------------------------------------------------------------
-- Hooks (pluginshare + quit) — stack được với hook ambient V2
--------------------------------------------------------------------------------

local quit_patched = false
local function install_hooks()
    local ok_ps, PS = pcall(require, "pluginshare")
    if ok_ps and type(PS) == "table" then
        PS.tts = {
            stop = function() stop_reading(true) end,
            isPlaying = function()
                return reading.sm ~= nil and reading.sm.state == "reading"
            end,
        }
    end
    if not quit_patched and type(UIManager.quit) == "function" then
        quit_patched = true
        local orig_quit = UIManager.quit
        UIManager.quit = function(self, exit_code, implicit)
            local ok, err = pcall(stop_reading, true)
            if not ok then logger.warn("tts: stop on quit failed", tostring(err)) end
            pcall(close_backend)  -- P1: thoát app → hủy hẹn lazy-close + đóng engine
            return orig_quit(self, exit_code, implicit)
        end
    end
end

function TtsPlugin:init()
    install_hooks()
    if self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
        logger.info("tts: registered to main menu")
    end
end

--- P1 lazy-close (04/12): ĐÓNG SÁCH chỉ dừng đọc + hẹn đóng engine sau 5'
--- (schedule_lazy_close) thay vì close ngay — mở sách mới trong 5' bấm ▶
--- reuse engine (open_backend khớp backend_lang → ready ≈ 0s). Hủy hẹn khi:
--- mở/reuse engine (open_backend), đổi backend/ngôn ngữ (close_backend),
--- đổi giọng (voice menu), suspend, thoát app. Không timer mồ côi: close
--- luôn hủy hẹn trước; callback hẹn kiểm tra reading.sm.
function TtsPlugin:onCloseDocument()
    if reading.sm then stop_reading(true) end
    schedule_lazy_close()
    logger.info("tts: CloseDocument — giữ backend 5' (lazy-close)")
    return false -- không consume event (widget khác vẫn nhận)
end

--- P1b (04/12): SUSPEND GIỮ engine (P1 đóng ngay → 9-13s cold lặp lại mỗi
--- lần rời app). Dừng đọc (im lặng) nhưng KHÔNG close backend; hẹn đóng sau
--- SUSPEND_KEEP_S=10' nếu không resume (giữ RAM nền). Hủy hẹn lazy-close sách
--- (suspend thay thế: giữ theo N suspend). Resume trong N → cancel hẹn, probe
--- engine ở onResume, lần ▶ sau reuse ≈ 0s (log resume-warm). Quit thật vẫn
--- đóng (quit hook). OS kill process thì engine mất theo — lần ▶ sau cold,
--- nhận diện bằng PID đổi + path=cold (ngoài tầm giữ).
function TtsPlugin:onSuspend()
    -- Việc #3: đang đọc + suspend (tắt màn hình/chuyển app) → GIỮ ĐỌC NỀN:
    -- không stop SM, đảm bảo FGS giữ process + wake lock. Không reading →
    -- giữ nguyên hành vi cũ (stop + hẹn đóng engine).
    if reading.sm and reading.sm.state == "reading" then
        pcall(function() TTS_FGS.start() end)
        logger.info("tts: suspend khi đang đọc — đọc nền tiếp (FGS giữ)")
        return false
    end
    if reading.sm then stop_reading(true) end
    reading.suspend_at = now_s()
    reading.resumed = false
    cancel_lazy_close()
    cancel_suspend_close()
    if reading.backend then
        local function suspend_close()
            reading.suspend_timer = nil
            -- Việc #3: đang đọc nền (FGS giữ) thì engine đang dùng → KHÔNG đóng.
            if reading.sm and reading.sm.state == "reading" then
                logger.info("tts: suspend 10' nhưng vẫn đang đọc nền → giữ engine (FGS)")
                return
            end
            close_backend()
            logger.info("tts: suspend quá 10' không resume → đóng engine (giữ RAM)")
        end
        reading.suspend_timer = suspend_close
        UIManager:scheduleIn(SUSPEND_KEEP_S, suspend_close)
        logger.info("tts: suspend — giữ engine 10' (resume-warm khi quay lại)")
    else
        logger.info("tts: suspend — chưa có engine (lần ▶ sau cold)")
    end
    return false -- không consume event (widget khác vẫn nhận)
end

--- P1b: resume → hủy hẹn đóng, probe engine giữ qua suspend. Sống → gắn cờ
--- resumed để open_backend log resume-warm (≈0s). Chết (fd/device ngủ) →
--- đóng ngay; lần ▶ sau mở lại (cold reason=resume-recreate) — caller
--- (_startWithFeedback/readText) đã hiện "Đang chuẩn bị giọng đọc…" +
--- forceRePaint nên không ANR im lặng.
function TtsPlugin:onResume()
    local dt = (reading.suspend_at and (now_s() - reading.suspend_at)) or nil
    local ago = dt and string.format("sau %.0fs", dt) or "(không qua suspend)"
    cancel_suspend_close()
    if reading.backend then
        if backend_alive() then
            reading.resumed = (dt ~= nil)
            logger.info("tts: resume " .. ago
                .. " — engine còn sống (resume-warm sẵn sàng)")
        else
            logger.warn("tts: resume " .. ago .. " — engine chết, đóng (▶ sau mở lại)")
            close_backend()
        end
    else
        logger.info("tts: resume " .. ago .. " — không có engine (▶ sau cold)")
    end
    return false -- không consume event
end

-- Nằm trong tab "Chức năng" (icon PLAY) — cần settings/*_menu_order.lua liệt kê
function TtsPlugin:addToMainMenu(menu_items)
    -- APK LITE: plugin VLC đã bị cắt → KHÔNG ai đăng ký tab "Chức năng" (icon ▶,
    -- góc trên phải) nữa → TTS + âm thanh nền sẽ mất chỗ bấm. Tự đăng ký lại y hệt
    -- (cùng id "vlcplayer" mà file menu order đang liệt kê → 0 sửa file order).
    -- BẢN FULL: IS_LITE=false → KHÔNG đăng ký (vlcplayer sở hữu tab này) → không đổi gì.
    -- Guard nil: menu_items là bảng DÙNG CHUNG cho mọi plugin (readermenu.lua:341).
    if IS_LITE and menu_items.vlcplayer == nil then
        menu_items.vlcplayer = {
            text = _("Chức năng"),
            icon = "play",
        }
    end
    menu_items.tts_main = {
        text = _("Đọc văn bản (TTS)"),
        sorting_hint = "tools",
        callback = function()
            logger.info("tts: menu callback fired")
            local ok, err = pcall(function() self:showPanel() end)
            if not ok then
                logger.warn("tts: showPanel ERROR", tostring(err))
                UIManager:show(InfoMessage:new{
                    text = T("Lỗi TTS: %1", tostring(err)), timeout = 6 })
            end
        end,
    }
end

-- export cho verify (T8: test sync_page với clock giả; T9: test speed ladder)
TtsPlugin._sync_page = sync_page
TtsPlugin._speed_step = speed_step
TtsPlugin._SPEED_STEPS = SPEED_STEPS
TtsPlugin._silent_watch = watch_system_backend
TtsPlugin._should_fallback = should_fallback
TtsPlugin._fallback_to_piper = fallback_to_piper
TtsPlugin._stuck_limit = stuck_limit
TtsPlugin._prefer_piper = function() return prefer_piper end
TtsPlugin._voice_sid = voice_sid          -- T5e: chuẩn hóa voice ngoài tập giữ lại
TtsPlugin._VI_VOICE_SIDS = VI_VOICE_SIDS
TtsPlugin._IS_LITE = IS_LITE              -- verify-lite: 2 nhánh full/lite

return TtsPlugin
