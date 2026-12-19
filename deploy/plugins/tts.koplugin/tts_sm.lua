--[[--
tts_sm.lua — State machine đọc TTS (thuần logic, KHÔNG JNI/UI).
CHỐNG: (a) đọc LẶP chunk · (b) BỎ sót chunk · (c) phát kết quả TỔNG HỢP CŨ
khi dừng / pause / chuyển trang giữa chừng. (Xác minh bởi
verify-tts-sm-spike: I1–I6 PASS 14/14.)

Mô hình:
- `chunk` = chunk SẼ/ĐANG phát; advance (chunk++) CHỈ khi job DONE
  → pause giữ chunk → resume kick lại chunk đó (phát lại, không bỏ — I3).
  Exception: backend `supports_pause` (Piper) → pause giữ player + vị trí
  phát thật, resume TIẾP TỤC tại chỗ (I3b — không replay).
- 1 job tại 1 thời điểm; prefetch = submit trước chunk kế; còn 2 câu cuối
  trang → submit sẵn cửa sổ trang kế np,1..prefetch (A — 2026-12-04).
- Mỗi submit mang `gen`; `gen++` (stop/pause/user_goto) → backend:cancel_all()
  + mọi job cũ bị drop khi đụng (I1) — không bao giờ play kết quả cũ.
- backend:play(job, job_gen, cur_gen): verify gen — sai gen → false.

Hooks backend: submit(text)->id|nil · cancel_all() · status(id) →
  "queued"|"running"|"done"|"failed"|"skipped" ·
  play(job, job_gen, cur_gen) -> true | "wait" | "error" | false

Circuit breaker (gap-fix 2026-11-19 — audit H1/H2): lỗi THẬT (status
failed/skipped hoặc play "error") → invalidate cả queue (chống phát lệch thứ
tự do câu đã pre-queue) + đếm fail_streak. Đủ fail_limit → tick trả "trip"
(main chuyển Piper / dừng + báo). Stale (false) chỉ drop như cũ.
]]

local SM = {}
SM.__index = SM

-- Gap-fix 2026-11-19 (máy-agnostic): mỗi lần backend trả "wait" (synth chậm
-- hơn playback) → nới biên prefetch (cap PREFETCH_MAX) cho tới khi hết wait.
-- Máy nhanh giữ prefetch base (5) — không tốn thêm bộ nhớ/wav.
local PREFETCH_MAX = 10

-- Circuit breaker (audit H1/H2): số lỗi THẬT liên tiếp trước khi "trip".
-- 5 lần × tick 0.1s ≈ 0.5s — đủ để phân biệt lỗi thoáng qua vs engine chết.
local FAIL_LIMIT = 5

local ok_logger, logger = pcall(require, "logger")
logger = ok_logger and logger or nil
local function log_info(msg)
    if logger then logger.info(msg) end
end

local function pkey(page, chunk) return page .. ":" .. chunk end

function SM.new(o)
    local self = setmetatable({}, SM)
    o = o or {}
    self.backend = o.backend
    self.text_of = o.text_of          -- fn(page, chunk) -> text | nil (hết trang)
    self.has_next = o.has_next        -- fn(page) -> bool
    self.chunks_per_page = o.chunks_per_page or 5
    self.prefetch = o.prefetch or 1
    self.prefetch_max = o.prefetch_max or PREFETCH_MAX
    self.gen = 1
    self.state = "stopped"            -- stopped | reading | paused
    self.page = 1
    self.chunk = 1
    self.submitted = {}               -- key -> {job=, gen=}
    self.warmed = {}                  -- page -> true (B: đã warm cache text)
    self.playing = nil                -- {key=, job=, gen=}
    self.played = {}                  -- key -> số lần play thật
    self.stats = { pages_turned = 0, stale_dropped = 0, stale_blocked = 0 }
    -- Circuit breaker (audit H1/H2)
    self.fail_streak = 0
    self.fail_limit = o.fail_limit or FAIL_LIMIT
    self.tripped = false
    return self
end

function SM:_invalidate()
    self.gen = self.gen + 1
    -- Backend có thể đã close (reader đóng giữa chừng) → không để lỗi cancel
    -- giết tick (audit N5: backend chết làm SM treo).
    pcall(self.backend.cancel_all, self.backend)
    self.submitted = {}
    self.playing = nil
end

--- Ghi nhận 1 lỗi THẬT liên tiếp. Trả true khi vừa chạm ngưỡng trip.
function SM:_note_fail()
    self.fail_streak = self.fail_streak + 1
    if self.fail_streak >= self.fail_limit and not self.tripped then
        self.tripped = true
        log_info("tts_sm: " .. self.fail_streak
            .. " lỗi liên tiếp → trip (main chuyển Piper/dừng)")
        return true
    end
    return false
end

--- Xoá trạng thái breaker (main gọi sau fallback Piper thành công / user chủ
-- động đổi backend).
function SM:reset_fail()
    self.fail_streak = 0
    self.tripped = false
end

--- Gửi job trang kế cho backend (A3 — hết delay GIỮA 2 trang): system speak
-- sẵn vào queue (khi advance utterance đã có), Piper bỏ qua (đã synth+prewarm).
function SM:_notify_prefetch_queue(page)
    if not self.backend.prefetch_queue then return end
    local ids = {}
    for ci = 1, self.prefetch do
        local e = self.submitted[pkey(page, ci)]
        if e and e.gen == self.gen then ids[#ids + 1] = e.job end
    end
    if #ids > 0 then
        pcall(self.backend.prefetch_queue, self.backend, ids)
    end
end

--- ADAPTIVE (gap-fix): nới biên prefetch mỗi lần backend "wait" — máy synth
-- chậm hơn playback tự tăng biên (5→…→PREFETCH_MAX); máy nhanh giữ nguyên.
function SM:_grow_prefetch()
    if self.prefetch < self.prefetch_max then
        self.prefetch = self.prefetch + 1
        log_info("tts_sm: prefetch → " .. self.prefetch
            .. " (synth wait — nới biên hấp thụ)")
    end
end

function SM:_submit_at(page, chunk)
    local k = pkey(page, chunk)
    if self.submitted[k] then return end
    local txt = self.text_of(page, chunk)
    if not txt then return end
    local job = self.backend:submit(txt)
    if job then self.submitted[k] = { job = job, gen = self.gen } end
end

function SM:_submit_range(first, last)
    local limit = math.min(last, first + self.prefetch - 1)
    for c = first, limit do
        self:_submit_at(self.page, c)
    end
end

function SM:start()
    if self.state == "reading" then return end
    if self.state == "stopped" then
        self.chunk = 1
        self.submitted = {}
        self.playing = nil
    end
    self:reset_fail()
    self.state = "reading"
    -- Gap-fix 2026-11-19: submit CẢ cửa sổ prefetch ngay từ đầu (trước chỉ 1
    -- câu → engine system phải synth lại từ đầu trang = gap đầu tiên).
    self:_submit_range(self.chunk, self.chunk + self.prefetch - 1)
end

function SM:pause()
    if self.state ~= "reading" then return end
    self.state = "paused"
    -- true pause (backend có supports_pause — Piper): giữ player + vị trí phát
    -- → resume TIẾP TẠI ĐÚNG VỊ TRÍ (không phát lại chunk).
    if self.backend.supports_pause and self.backend.pause_current then
        local ok, ret = pcall(self.backend.pause_current, self.backend)
        if ok and ret then return end
    end
    self:_invalidate()          -- fallback (system): giữ page/chunk (I3)
end

function SM:resume()
    if self.state ~= "paused" then return end
    self.state = "reading"
    self:reset_fail()
    if self.backend.supports_pause and self.backend.resume_current then
        local ok, ret = pcall(self.backend.resume_current, self.backend)
        if ok and ret then return end
        -- resume thất bại (player đã bị giải phóng?) → cơ chế cũ: phát lại chunk
        self:_invalidate()
    end
    -- fallback không có supports_pause: tick sẽ resubmit chunk hiện tại (I3)
end

function SM:stop()
    self.state = "stopped"
    self:_invalidate()
    self:reset_fail()
    self.page = 1
    self.chunk = 1
end

function SM:user_goto(page)
    self.page = page
    self.chunk = 1
    self:_invalidate()
    self:reset_fail()
    if self.state == "reading" then
        self:_submit_range(self.chunk, self.chunk + self.prefetch - 1)
    end
end

-- Trả event: nil | "page+N" | "end"
function SM:tick()
    if self.state ~= "reading" then return nil end
    -- Đã trip (H1): KHÔNG resubmit vô hạn — chờ main chuyển Piper/dừng.
    if self.tripped then return "trip" end

    -- backend có pump (Piper): prewarm player cho job đã synth xong →
    -- hết gap create+prepare ~0.5-1s mỗi câu (Phase 2.5 — chống gap 1-2s)
    if self.backend.pump then
        pcall(self.backend.pump, self.backend)
    end

    -- (A) NỚI SỚM prefetch trang kế (2026-12-04): text_of(page, c) trả nil
    -- = hết trang → `text_of(page, chunk+2) == nil` nghĩa là trang này còn
    -- đúng 2 câu cuối (chunk = last-1). Khi đó ĐÃ submit sẵn cửa sổ
    -- np, 1..prefetch — không chờ tới lúc kick câu CUỐI như trước. Lý do:
    -- máy nguội synth 4-7s/synth wait (đo Tab8C) → nếu submit lúc kick câu
    -- cuối thì câu kế chưa xong khi lật trang → "chậm 1-2 chữ đầu".
    -- Điều kiện đặt text_of TRƯỚC has_next: text_of đã cache (load_page),
    -- còn has_next với doc không biết total sẽ thử page_text — chỉ chạy ở
    -- 2 câu cuối (hiếm) chứ không phải mỗi tick.
    -- _submit_at tự chống lặp qua submitted[pkey] → chạy mỗi tick cũng không
    -- submit trùng. KHÔNG notify ở đây: prefetch_queue (system) speak ngay
    -- → có thể xếp trang kế vào queue TRƯỚC câu cuối còn chờ prequeue →
    -- sai thứ tự; notify giữ nguyên ở nhánh kick câu cuối (đã đúng thứ tự).
    if self.text_of(self.page, self.chunk + 2) == nil
        and self.has_next and self.has_next(self.page) then
        local np = self.page + 1
        -- (B) Warm cache text trang kế: gọi text_of(np, 1) MỘT LẦN →
        -- load_page(np) chạy im lặng từ lúc này (main.lua đọc text lazily
        -- lần đầu — chậm nếu cre/SAF) → KHÔNG để tới lúc lật trang (page+)
        -- mới đọc → không chặn câu đầu trang kế.
        if not self.warmed[np] then
            self.warmed[np] = true
            pcall(self.text_of, np, 1)
        end
        for ci = 1, self.prefetch do
            self:_submit_at(np, ci)
        end
    end

    local ev_out = nil
    if self.playing then
        if self.playing.gen ~= self.gen then
            self.playing = nil
        else
            local st = self.backend:status(self.playing.job)
            if st == "done" then
                self.playing = nil
                self.chunk = self.chunk + 1
                -- hết trang = text_of trả nil (số chunk/trang KHÔNG đều)
                local next_txt = self.text_of(self.page, self.chunk)
                if next_txt == nil then
                    if self.has_next and self.has_next(self.page) then
                        local np = self.page + 1
                        -- GIỮ job đã prefetch sẵn cho trang kế (không synth lại)
                        local keep = {}
                        for ci = 1, self.prefetch do
                            local e2 = self.submitted[pkey(np, ci)]
                            if e2 and e2.gen == self.gen then
                                keep[pkey(np, ci)] = e2
                            end
                        end
                        self.page = np
                        self.chunk = 1
                        self.stats.pages_turned = self.stats.pages_turned + 1
                        self.submitted = keep
                        if next(keep) == nil then
                            -- Audit N5: submit + BÁO speak sẵn cả cửa sổ trang
                            -- mới (trước chỉ submit 1 câu, không notify).
                            self:_submit_range(1, self.prefetch)
                            self:_notify_prefetch_queue(np)
                        end
                        ev_out = "page+" .. self.page
                        -- KHÔNG return: rơi xuống kick chunk 1 trang MỚI ngay
                        -- tick này (hết gap 0.3s chờ tick sau — Phase 2.5)
                    else
                        self.state = "stopped"
                        self:_invalidate()
                        return "end"
                    end
                else
                    self:_submit_range(self.chunk, self.chunk + self.prefetch - 1)
                end
                -- done trong trang: rơi xuống dưới kick chunk kế NGAY tick này
            elseif st == "failed" or st == "skipped" then
                -- Lỗi THẬT (không phải stale): dọn cả queue — các câu đã
                -- pre-queue phía sau sẽ phát lệch thứ tự nếu chỉ drop 1 câu
                -- (mô phỏng 2026-11-19: p1-c8 rồi p1-c5 rồi p1-c9).
                self.playing = nil
                self:_invalidate()
                if self:_note_fail() then return "trip" end
                return nil
            else
                return nil            -- đang phát
            end
        end
    end

    local k = pkey(self.page, self.chunk)
    local e = self.submitted[k]
    if not e then
        self:_submit_range(self.chunk, self.chunk + self.prefetch - 1)
        e = self.submitted[k]
        if not e then return ev_out end
    end
    if e.gen ~= self.gen then
        self.submitted[k] = nil
        self.stats.stale_dropped = self.stats.stale_dropped + 1
        return ev_out
    end
    local ok = self.backend:play(e.job, e.gen, self.gen)
    if ok == true then
        self.fail_streak = 0          -- engine hồi phục → xoá streak (H2)
        self.played[k] = (self.played[k] or 0) + 1
        self.playing = { key = k, job = e.job, gen = e.gen }
        -- prefetch chunk kế (nếu còn trong trang)
        if self.text_of(self.page, self.chunk + 1) ~= nil then
            self:_submit_range(self.chunk + 1, self.chunk + self.prefetch)
        elseif self.has_next and self.has_next(self.page) then
            -- câu CUỐI trang → prefetch câu đầu trang KẾ: synth sẵn,
            -- hết gap chờ synth sau khi chuyển trang (Phase 1b)
            local np = self.page + 1
            for ci = 1, self.prefetch do
                self:_submit_at(np, ci)
            end
            -- A3: báo backend speak sẵn (system) → hết delay GIỮA 2 trang
            self:_notify_prefetch_queue(np)
        end
    elseif ok == "wait" then
        -- backend chưa sẵn sàng (piper còn synth) → GIỮ submitted, chờ tick sau
        -- ADAPTIVE (gap-fix): synth chậm hơn playback → nới biên hấp thụ
        self:_grow_prefetch()
        return ev_out
    elseif ok == "error" then
        -- Lỗi THẬT (speak bị từ chối / utterance error / player fail):
        -- invalidate để resubmit ĐÚNG câu này trước các câu đã pre-queue.
        self:_invalidate()
        if self:_note_fail() then return "trip" end
        return ev_out
    else
        -- stale (sai gen / job biến mất) → drop, resubmit nếu còn lượt
        self.submitted[k] = nil
        self.stats.stale_blocked = self.stats.stale_blocked + 1
    end
    return ev_out
end

return SM
